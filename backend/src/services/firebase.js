const admin = require('firebase-admin');
const fs = require('fs');
const path = require('path');
const config = require('../config/config');
const dummyData = require('../data/dummyData');

let rtdb = null;
let isLiveFirebase = false;
let resolvedDatabaseURL = '';

// Local in-memory / file fallback store for local development and offline guarantee
const localDbPath = path.resolve(__dirname, '../../data/local_db.json');
let localStore = {
  leads: [...dummyData.leads],
  leads_bin: [],
  campaigns: [...dummyData.campaigns],
  tasks: [...dummyData.tasks],
  team: [...dummyData.team],
  webhook_logs: [],
  data_deletions: {},
  settings: {},
  notifications: [],
  notification_logs: [],
  fcm_tokens: { ...dummyData.fcm_tokens },
};

let isLocalDbLoaded = false;

function ensureLocalDb() {
  if (isLocalDbLoaded) return;
  const dir = path.dirname(localDbPath);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  if (fs.existsSync(localDbPath)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(localDbPath, 'utf8'));
      localStore = {
        leads: parsed.leads || [...dummyData.leads],
        leads_bin: parsed.leads_bin || [],
        campaigns: parsed.campaigns || [...dummyData.campaigns],
        tasks: parsed.tasks || [...dummyData.tasks],
        team: parsed.team || [...dummyData.team],
        webhook_logs: parsed.webhook_logs || [],
        data_deletions: parsed.data_deletions || {},
        settings: parsed.settings || {},
        notifications: parsed.notifications || [],
        notification_logs: parsed.notification_logs || [],
        fcm_tokens: {
          ...dummyData.fcm_tokens,
          ...(parsed.fcm_tokens || {}),
        },
      };
    } catch (e) {
      console.warn('⚠️  Could not parse local_db.json, re-seeding dummy dataset.');
      persistLocalDb();
    }
  } else {
    persistLocalDb();
  }
  isLocalDbLoaded = true;
}

function persistLocalDb() {
  try {
    fs.writeFileSync(localDbPath, JSON.stringify(localStore, null, 2), 'utf8');
  } catch (err) {
    console.error('Error persisting local database:', err.message);
  }
}

function initializeFirebase() {
  try {
    let credential = null;
    let projectId = config.firebase.projectId;

    const candidatePaths = [
      config.firebase.serviceAccountPath,
      path.resolve(__dirname, '../../serviceAccount.json'),
      path.resolve(__dirname, '../../serviceAccountKey.json'),
    ].filter(Boolean);

    const foundPath = candidatePaths.find((p) => fs.existsSync(p));

    if (foundPath) {
      console.log(`🔑 Loading Firebase credentials from: ${foundPath}`);
      const serviceAccount = JSON.parse(fs.readFileSync(foundPath, 'utf8'));
      credential = admin.credential.cert(serviceAccount);
      projectId = serviceAccount.project_id || projectId;
    } else if (process.env.FIREBASE_SERVICE_ACCOUNT_JSON) {
      console.log('🔑 Loading Firebase credentials from FIREBASE_SERVICE_ACCOUNT_JSON environment variable...');
      let rawJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON.trim();
      if ((rawJson.startsWith("'") && rawJson.endsWith("'")) || (rawJson.startsWith('"') && rawJson.endsWith('"'))) {
        rawJson = rawJson.slice(1, -1);
      }
      const serviceAccount = JSON.parse(rawJson);
      credential = admin.credential.cert(serviceAccount);
      projectId = serviceAccount.project_id || projectId;
    } else if (process.env.FIREBASE_SERVICE_ACCOUNT_BASE64) {
      console.log('🔑 Loading Firebase credentials from FIREBASE_SERVICE_ACCOUNT_BASE64...');
      const rawJson = Buffer.from(process.env.FIREBASE_SERVICE_ACCOUNT_BASE64, 'base64').toString('utf8');
      const serviceAccount = JSON.parse(rawJson);
      credential = admin.credential.cert(serviceAccount);
      projectId = serviceAccount.project_id || projectId;
    } else if (config.firebase.projectId && config.firebase.clientEmail && config.firebase.privateKey) {
      console.log('🔑 Loading Firebase credentials from environment variables...');
      credential = admin.credential.cert({
        projectId: config.firebase.projectId,
        clientEmail: config.firebase.clientEmail,
        privateKey: config.firebase.privateKey,
      });
    }

    if (credential) {
      resolvedDatabaseURL =
        config.firebase.databaseURL || `https://${projectId}-default-rtdb.firebaseio.com`;

      admin.initializeApp({
        credential,
        databaseURL: resolvedDatabaseURL,
      });

      rtdb = admin.database();
      isLiveFirebase = true;
      console.log('✅ Firebase Admin SDK initialized successfully with Realtime Database.');
      console.log(`📡 Realtime Database URL: ${resolvedDatabaseURL}`);
    } else {
      console.log('ℹ️  Operating in Local/Dev Storage mode.');
    }
  } catch (error) {
    console.error('⚠️  Failed to initialize Firebase Admin SDK:', error.message);
    isLiveFirebase = false;
  }
  ensureLocalDb();
}

// Initial bootstrap
initializeFirebase();

// ===================== RTDB LEADS MERGE (Loan Calculator Website -> CRM) =====================
// The Loan Calculator website writes leads straight into Firebase RTDB at
// leads/{leadId}. The backend merges those remote leads into every lead query
// so the Flutter app (which only talks to this HTTP API) sees them too.
let rtdbLeadsCache = {
  fetchedAt: 0,
  failedAt: 0,
  leads: [],
};
const RTDB_CACHE_TTL_MS = 30 * 1000;
const RTDB_FAIL_COOLDOWN_MS = 60 * 1000;
const RTDB_FETCH_TIMEOUT_MS = 2500;

const CRM_STATUS_MAP = {
  new: 'newLead',
  newlead: 'newLead',
  contacted: 'contacted',
  qualified: 'qualified',
  converted: 'converted',
  lost: 'lost',
};

function normalizeLeadStatus(status) {
  if (!status) return 'newLead';
  const key = String(status).toLowerCase().replace(/[\s_-]+/g, '');
  return CRM_STATUS_MAP[key] || status;
}

function normalizeRemoteLead(raw, leadId) {
  const record = { ...raw, id: raw.id || leadId };
  record.status = normalizeLeadStatus(record.status);
  if (!record.name || !String(record.name).trim()) record.name = 'Unnamed Lead';
  if (!record.createdAt) record.createdAt = new Date().toISOString();
  if (!record.updatedAt) record.updatedAt = record.createdAt;
  return record;
}

async function fetchRtdbLeads() {
  const now = Date.now();
  const lastAttempt = Math.max(rtdbLeadsCache.fetchedAt, rtdbLeadsCache.failedAt);
  const cooldown =
    rtdbLeadsCache.failedAt > rtdbLeadsCache.fetchedAt
      ? RTDB_FAIL_COOLDOWN_MS
      : RTDB_CACHE_TTL_MS;
  if (now - lastAttempt < cooldown) {
    return rtdbLeadsCache.leads;
  }

  const leadsPath = config.firebase.paths.leads;
  let rawMap = null;

  if (isLiveFirebase && rtdb) {
    try {
      const timeoutPromise = new Promise((_, reject) =>
        setTimeout(() => reject(new Error('RTDB leads fetch timeout')), RTDB_FETCH_TIMEOUT_MS)
      );
      const fetchPromise = rtdb.ref(leadsPath).once('value');
      const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
      const val = snapshot.val();
      if (val) rawMap = val;
    } catch (err) {
      console.warn('⚠️ RTDB leads fetch (admin SDK) note:', err.message);
    }
  }

  if (rawMap === null) {
    // REST fallback: used when the admin SDK is not initialized locally. It
    // works while RTDB rules allow public read; the admin SDK bypasses rules.
    const dbUrl = (config.firebase.databaseURL || '').replace(/\/+$/, '');
    if (dbUrl) {
      try {
        const res = await fetch(`${dbUrl}/${leadsPath}.json`, {
          signal: AbortSignal.timeout(RTDB_FETCH_TIMEOUT_MS),
        });
        if (res.ok) {
          rawMap = await res.json();
        }
      } catch (err) {
        console.warn('⚠️ RTDB leads REST fetch note:', err.message);
      }
    }
  }

  if (rawMap !== null) {
    const leads = Object.entries(rawMap)
      .filter(([, v]) => v && typeof v === 'object')
      .map(([key, value]) => normalizeRemoteLead(value, key))
      .sort((a, b) => new Date(b.createdAt || 0) - new Date(a.createdAt || 0));
    rtdbLeadsCache = { fetchedAt: now, failedAt: 0, leads };
    console.log(`🔗 [RTDB Merge] Fetched ${leads.length} remote lead(s) from Firebase (${leadsPath}).`);
  } else {
    rtdbLeadsCache = { fetchedAt: rtdbLeadsCache.fetchedAt, failedAt: now, leads: rtdbLeadsCache.leads };
  }

  return rtdbLeadsCache.leads;
}

const FirebaseService = {
  isConfigured: () => isLiveFirebase,
  getRtdb: () => rtdb,

  getStatus: () => ({
    connected: isLiveFirebase,
    mode: isLiveFirebase ? 'realtime_database' : 'local_storage',
    databaseURL: resolvedDatabaseURL || 'local',
    counts: {
      leads: localStore.leads.length,
      campaigns: localStore.campaigns.length,
      tasks: localStore.tasks.length,
      team: localStore.team.length,
    },
    serviceAccountFound: Boolean(
      (config.firebase.serviceAccountPath && fs.existsSync(config.firebase.serviceAccountPath)) ||
        fs.existsSync(path.resolve(__dirname, '../../serviceAccount.json')) ||
        fs.existsSync(path.resolve(__dirname, '../../serviceAccountKey.json'))
    ),
  }),

  // ===================== SEED ALL DUMMY DATA =====================
  async seedAllDummyData() {
    console.log('🌱 [Seed] Seeding all application dummy data...');
    ensureLocalDb();

    // 1. Always update local store
    localStore.leads = [...dummyData.leads];
    localStore.campaigns = [...dummyData.campaigns];
    localStore.tasks = [...dummyData.tasks];
    localStore.team = [...dummyData.team];
    localStore.fcm_tokens = {
      ...dummyData.fcm_tokens,
      ...(localStore.fcm_tokens || {}),
    };
    persistLocalDb();

    let rtdbSuccess = false;
    let rtdbError = null;

    // 2. Push to live Firebase Realtime Database with timeout protection
    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('Realtime Database timeout (Database not created yet in console)')), 4000)
        );

        const pushPromise = Promise.all([
          // Leads
          Promise.all(
            dummyData.leads.map((l) => rtdb.ref(`${config.firebase.paths.leads}/${l.id}`).set(l))
          ),
          // Campaigns
          Promise.all(
            dummyData.campaigns.map((c) => rtdb.ref(`${config.firebase.paths.campaigns}/${c.id}`).set(c))
          ),
          // Tasks
          Promise.all(
            dummyData.tasks.map((t) => rtdb.ref(`tasks/${t.id}`).set(t))
          ),
          // Team
          Promise.all(
            dummyData.team.map((m) => rtdb.ref(`team/${m.id}`).set(m))
          ),
          // FCM Tokens
          Promise.all(
            Object.entries(dummyData.fcm_tokens).map(([userId, data]) =>
              rtdb.ref(`fcm_tokens/${userId}`).set(data)
            )
          ),
        ]);

        await Promise.race([pushPromise, timeoutPromise]);
        rtdbSuccess = true;
        console.log('✅ [Seed] Successfully pushed all dummy data to Firebase Realtime Database in cloud!');
      } catch (err) {
        rtdbError = err.message;
        console.warn('⚠️ [Seed] Cloud RTDB sync note:', err.message);
        console.log('ℹ️ Local storage has been fully seeded with all 10 leads, 4 campaigns, 4 tasks, 4 team members, and FCM device tokens.');
      }
    }

    return {
      success: true,
      rtdbSynced: rtdbSuccess,
      rtdbNote: rtdbError,
      seeded: {
        leads: dummyData.leads.length,
        campaigns: dummyData.campaigns.length,
        tasks: dummyData.tasks.length,
        team: dummyData.team.length,
      },
    };
  },

  // ===================== LEADS =====================
  async saveLead(leadData, options = {}) {
    const timestamp = new Date().toISOString();
    const id = leadData.id || `lead_${Date.now()}_${Math.random().toString(36).substr(2, 6)}`;
    const record = {
      id,
      ...leadData,
      createdAt: leadData.createdAt || timestamp,
      updatedAt: timestamp,
      source: leadData.source || 'Meta Ads',
      status: leadData.status || 'newLead',
      assignedTo: leadData.assignedTo || '',
    };

    // Always update local store
    ensureLocalDb();
    const existingIdx = localStore.leads.findIndex(
      (l) => l.id === id || (l.meta_leadgen_id && l.meta_leadgen_id === leadData.meta_leadgen_id)
    );
    if (existingIdx >= 0) {
      localStore.leads[existingIdx] = { ...localStore.leads[existingIdx], ...record };
    } else {
      localStore.leads.unshift(record);
      // Trigger instant notifications to Admin & Sales Agents
      if (options.autoNotify !== false) {
        try {
          const notificationService = require('./notificationService');
          notificationService.notifyNewLead(record).catch((err) => {
            console.warn('⚠️ [Notification] Auto-alert dispatch note:', err.message);
          });
        } catch (err) {
          console.warn('⚠️ [Notification] Could not load notificationService:', err.message);
        }
      }
    }
    persistLocalDb();

    // Async push to RTDB if active
    if (isLiveFirebase && rtdb) {
      rtdb.ref(`${config.firebase.paths.leads}/${id}`).set(record).catch(() => {});
    }

    return record;
  },

  async getLeads(filters = {}) {
    ensureLocalDb();
    this.purgeExpiredBinLeads();
    if (!localStore.leads_bin) localStore.leads_bin = [];
    const binIdSet = new Set(localStore.leads_bin.map((l) => l.id));

    // Merge remote RTDB leads (Loan Calculator website submissions) with the
    // local store. Local wins on id collision so CRM edits are never lost.
    const remoteLeads = await fetchRtdbLeads();
    const merged = new Map();
    remoteLeads.forEach((l) => {
      if (!binIdSet.has(l.id) && !l.isDeleted) {
        merged.set(l.id, l);
      }
    });
    localStore.leads.forEach((l) => {
      if (!binIdSet.has(l.id) && !l.isDeleted) {
        merged.set(l.id, l);
      }
    });

    let list = [...merged.values()].sort(
      (a, b) => new Date(b.createdAt || 0).getTime() - new Date(a.createdAt || 0).getTime()
    );

    if (filters.status) list = list.filter((l) => l.status === filters.status);
    if (filters.assignedTo) list = list.filter((l) => l.assignedTo === filters.assignedTo);
    return list;
  },

  async getLeadById(id) {
    ensureLocalDb();
    const local = localStore.leads.find((l) => l.id === id);
    if (local) return local;
    const remoteLeads = await fetchRtdbLeads();
    return remoteLeads.find((l) => l.id === id) || null;
  },

  async updateLead(id, updates) {
    const updatedAt = new Date().toISOString();
    ensureLocalDb();
    let idx = localStore.leads.findIndex((l) => l.id === id);
    if (idx < 0) {
      // Lead may exist only in RTDB (created by the Loan Calculator website).
      // Materialize it into the local store so the CRM can manage it.
      const remoteLeads = await fetchRtdbLeads();
      const remote = remoteLeads.find((l) => l.id === id);
      if (remote) {
        localStore.leads.unshift(remote);
        idx = 0;
      }
    }
    if (idx >= 0) {
      localStore.leads[idx] = { ...localStore.leads[idx], ...updates, updatedAt };
      persistLocalDb();

      if (isLiveFirebase && rtdb) {
        rtdb.ref(`${config.firebase.paths.leads}/${id}`).update({ ...updates, updatedAt }).catch(() => {});
      }
      return localStore.leads[idx];
    }
    return null;
  },

  // ── RECYCLE BIN (30 DAYS RETENTION) ──

  purgeExpiredBinLeads() {
    ensureLocalDb();
    if (!localStore.leads_bin) localStore.leads_bin = [];
    const now = Date.now();
    const THIRTY_DAYS_MS = 30 * 24 * 60 * 60 * 1000;
    const expiredIds = [];

    localStore.leads_bin = localStore.leads_bin.filter((item) => {
      const deletedTime = new Date(item.deletedAt || item.createdAt || 0).getTime();
      const isExpired = now - deletedTime >= THIRTY_DAYS_MS;
      if (isExpired) expiredIds.push(item.id);
      return !isExpired;
    });

    if (expiredIds.length > 0) {
      persistLocalDb();
      if (isLiveFirebase && rtdb) {
        const binPath = config.firebase.paths.bin || 'leads_bin';
        const updates = {};
        expiredIds.forEach((id) => {
          updates[`${binPath}/${id}`] = null;
        });
        rtdb.ref().update(updates).catch(() => {});
      }
    }
  },

  async deleteLead(id, deletedBy = 'Admin') {
    ensureLocalDb();
    this.purgeExpiredBinLeads();
    if (!localStore.leads_bin) localStore.leads_bin = [];

    const now = new Date();
    const deletedAt = now.toISOString();
    const purgeAt = new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000).toISOString();

    let leadData = null;
    const idx = localStore.leads.findIndex((l) => l.id === id);
    if (idx >= 0) {
      leadData = localStore.leads.splice(idx, 1)[0];
    } else {
      const remoteLeads = await fetchRtdbLeads();
      leadData = remoteLeads.find((l) => l.id === id) || { id };
    }

    const binRecord = {
      ...leadData,
      id,
      deletedAt,
      purgeAt,
      deletedBy,
      isDeleted: true,
    };

    localStore.leads_bin = localStore.leads_bin.filter((l) => l.id !== id);
    localStore.leads_bin.unshift(binRecord);
    persistLocalDb();

    // Invalidate RTDB leads cache
    rtdbLeadsCache.leads = rtdbLeadsCache.leads.filter((l) => l.id !== id);

    if (isLiveFirebase && rtdb) {
      const leadsPath = config.firebase.paths.leads;
      const binPath = config.firebase.paths.bin || 'leads_bin';
      const updates = {};
      updates[`${leadsPath}/${id}`] = null;
      updates[`${binPath}/${id}`] = binRecord;
      await rtdb.ref().update(updates).catch(() => {});
    }

    return binRecord;
  },

  async deleteLeadsBulk(ids = [], deletedBy = 'Admin') {
    ensureLocalDb();
    this.purgeExpiredBinLeads();
    if (!localStore.leads_bin) localStore.leads_bin = [];

    const idSet = new Set(ids);
    const now = new Date();
    const deletedAt = now.toISOString();
    const purgeAt = new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000).toISOString();

    const remoteLeads = await fetchRtdbLeads();
    const remoteMap = new Map(remoteLeads.map((l) => [l.id, l]));

    const binRecords = [];
    ids.forEach((id) => {
      const local = localStore.leads.find((l) => l.id === id);
      const remote = remoteMap.get(id);
      const leadData = local || remote || { id };
      binRecords.push({
        ...leadData,
        id,
        deletedAt,
        purgeAt,
        deletedBy,
        isDeleted: true,
      });
    });

    localStore.leads = localStore.leads.filter((l) => !idSet.has(l.id));

    const binSet = new Set(ids);
    localStore.leads_bin = [
      ...binRecords,
      ...localStore.leads_bin.filter((l) => !binSet.has(l.id)),
    ];
    persistLocalDb();

    rtdbLeadsCache.leads = rtdbLeadsCache.leads.filter((l) => !idSet.has(l.id));

    if (isLiveFirebase && rtdb) {
      const leadsPath = config.firebase.paths.leads;
      const binPath = config.firebase.paths.bin || 'leads_bin';
      const updates = {};
      binRecords.forEach((rec) => {
        updates[`${leadsPath}/${rec.id}`] = null;
        updates[`${binPath}/${rec.id}`] = rec;
      });
      await rtdb.ref().update(updates).catch(() => {});
    }

    return { deletedCount: binRecords.length, records: binRecords };
  },

  async deleteLeadsByCategory(category, deletedBy = 'Admin') {
    ensureLocalDb();
    const cat = String(category).toLowerCase();
    const remoteLeads = await fetchRtdbLeads();
    const allLeadsMap = new Map();
    remoteLeads.forEach((l) => allLeadsMap.set(l.id, l));
    localStore.leads.forEach((l) => allLeadsMap.set(l.id, l));

    const toDelete = [...allLeadsMap.values()].filter((l) => {
      const type = (l.loanType || l.category || l.applicantType || l.categoryKey || l.propertyInterest || '').toLowerCase();
      if (cat === 'salary' || cat === 'salaried') return type.includes('salary') || type.includes('salaried');
      if (cat === 'home' || cat === 'homeloan') return type.includes('home');
      if (cat === 'business' || cat === 'businessloan') return type.includes('business');
      return type.includes(cat);
    });

    const ids = toDelete.map((l) => l.id);
    return await this.deleteLeadsBulk(ids, deletedBy);
  },

  async getBinLeads() {
    ensureLocalDb();
    this.purgeExpiredBinLeads();
    if (!localStore.leads_bin) localStore.leads_bin = [];

    const binMap = new Map();
    if (isLiveFirebase && rtdb) {
      try {
        const binPath = config.firebase.paths.bin || 'leads_bin';
        const snapshot = await rtdb.ref(binPath).once('value');
        const val = snapshot.val();
        if (val && typeof val === 'object') {
          Object.entries(val).forEach(([k, v]) => {
            if (v && typeof v === 'object') binMap.set(k, { ...v, id: v.id || k });
          });
        }
      } catch (_) {}
    }

    localStore.leads_bin.forEach((l) => binMap.set(l.id, l));

    const list = [...binMap.values()].sort(
      (a, b) => new Date(b.deletedAt || 0).getTime() - new Date(a.deletedAt || 0).getTime()
    );
    return list;
  },

  async restoreLeadFromBin(id) {
    ensureLocalDb();
    if (!localStore.leads_bin) localStore.leads_bin = [];

    const idx = localStore.leads_bin.findIndex((l) => l.id === id);
    let record = null;
    if (idx >= 0) {
      record = localStore.leads_bin.splice(idx, 1)[0];
    } else {
      const binList = await this.getBinLeads();
      record = binList.find((l) => l.id === id);
    }

    if (!record) return null;

    delete record.deletedAt;
    delete record.purgeAt;
    delete record.deletedBy;
    record.isDeleted = false;
    record.updatedAt = new Date().toISOString();

    localStore.leads.unshift(record);
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      const leadsPath = config.firebase.paths.leads;
      const binPath = config.firebase.paths.bin || 'leads_bin';
      const updates = {};
      updates[`${binPath}/${id}`] = null;
      updates[`${leadsPath}/${id}`] = record;
      await rtdb.ref().update(updates).catch(() => {});
    }

    return record;
  },

  async permanentDeleteLead(id) {
    ensureLocalDb();
    if (!localStore.leads_bin) localStore.leads_bin = [];
    localStore.leads_bin = localStore.leads_bin.filter((l) => l.id !== id);
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      const binPath = config.firebase.paths.bin || 'leads_bin';
      await rtdb.ref(`${binPath}/${id}`).remove().catch(() => {});
    }
    return { success: true, id };
  },

  async emptyBin() {
    ensureLocalDb();
    localStore.leads_bin = [];
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      const binPath = config.firebase.paths.bin || 'leads_bin';
      await rtdb.ref(binPath).remove().catch(() => {});
    }
    return { success: true };
  },

  // ===================== CAMPAIGNS =====================
  async saveCampaign(campaignData) {
    const timestamp = new Date().toISOString();
    const id = campaignData.id || `camp_${Date.now()}_${Math.random().toString(36).substr(2, 6)}`;
    const record = {
      id,
      ...campaignData,
      created_time: campaignData.created_time || timestamp,
      updated_time: timestamp,
    };

    ensureLocalDb();
    const existingIdx = localStore.campaigns.findIndex(
      (c) => c.id === id || (c.meta_campaign_id && c.meta_campaign_id === campaignData.meta_campaign_id)
    );
    if (existingIdx >= 0) {
      localStore.campaigns[existingIdx] = { ...localStore.campaigns[existingIdx], ...record };
    } else {
      localStore.campaigns.unshift(record);
    }
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(`${config.firebase.paths.campaigns}/${id}`).set(record).catch(() => {});
    }

    return record;
  },

  async getCampaigns() {
    ensureLocalDb();
    return localStore.campaigns;
  },

  async updateCampaign(id, updates) {
    const updated_time = new Date().toISOString();
    ensureLocalDb();
    const idx = localStore.campaigns.findIndex((c) => c.id === id || c.meta_campaign_id === id);
    if (idx >= 0) {
      localStore.campaigns[idx] = { ...localStore.campaigns[idx], ...updates, updated_time };
      persistLocalDb();

      if (isLiveFirebase && rtdb) {
        rtdb.ref(`${config.firebase.paths.campaigns}/${localStore.campaigns[idx].id}`).update({ ...updates, updated_time }).catch(() => {});
      }
      return localStore.campaigns[idx];
    }
    return null;
  },

  // ===================== TASKS =====================
  async getTasks(filter = 'All') {
    ensureLocalDb();
    if (filter === 'Pending') return localStore.tasks.filter((t) => t.status === 'Pending');
    if (filter === 'Completed') return localStore.tasks.filter((t) => t.status === 'Completed');
    return localStore.tasks;
  },

  async saveTask(taskData) {
    ensureLocalDb();
    const id = taskData.id || `task_${Date.now()}`;
    const record = {
      id,
      ...taskData,
      status: taskData.status || 'Pending',
      createdAt: new Date().toISOString(),
    };
    localStore.tasks.unshift(record);
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(`tasks/${id}`).set(record).catch(() => {});
    }
    return record;
  },

  async updateTask(id, updates) {
    ensureLocalDb();
    const idx = localStore.tasks.findIndex((t) => t.id === id);
    if (idx >= 0) {
      localStore.tasks[idx] = { ...localStore.tasks[idx], ...updates };
      persistLocalDb();

      if (isLiveFirebase && rtdb) {
        rtdb.ref(`tasks/${id}`).update(updates).catch(() => {});
      }
      return localStore.tasks[idx];
    }
    return null;
  },

  // ===================== TEAM =====================
  async getTeam() {
    ensureLocalDb();
    return localStore.team;
  },

  async saveTeamMember(memberData) {
    ensureLocalDb();
    const id = memberData.id || `user_${Date.now()}`;
    const record = {
      id,
      name: memberData.name,
      email: memberData.email,
      password: memberData.password || '',
      role: memberData.role || 'Sales Executive',
      initial: memberData.name ? memberData.name[0].toUpperCase() : 'U',
      allottedLeadsCount: 0,
      status: 'Active',
    };
    localStore.team.push(record);
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(`team/${id}`).set(record).catch(() => {});
    }
    return record;
  },

  async updateTeamMember(id, updates) {
    ensureLocalDb();
    const idx = localStore.team.findIndex((m) => m.id === id || m.name === id);
    if (idx < 0) return null;
    const merged = {
      ...localStore.team[idx],
      name: updates.name ?? localStore.team[idx].name,
      email: updates.email ?? localStore.team[idx].email,
      password: updates.password !== undefined && updates.password !== ''
        ? updates.password
        : (localStore.team[idx].password || ''),
      role: updates.role ?? localStore.team[idx].role,
      initial:
        updates.name != null && updates.name.length > 0
          ? updates.name[0].toUpperCase()
          : localStore.team[idx].initial,
    };
    localStore.team[idx] = merged;
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(`team/${merged.id}`).update(merged).catch(() => {});
    }
    return merged;
  },

  async deleteTeamMember(id) {
    ensureLocalDb();
    const idx = localStore.team.findIndex((m) => m.id === id || m.name === id);
    if (idx >= 0) {
      const removed = localStore.team.splice(idx, 1)[0];
      persistLocalDb();

      if (isLiveFirebase && rtdb) {
        rtdb.ref(`team/${removed.id}`).remove().catch(() => {});
      }
      return true;
    }
    return false;
  },

  // ===================== LOGS =====================
  async logWebhook(payload) {
    const record = {
      id: `log_${Date.now()}_${Math.random().toString(36).substr(2, 6)}`,
      receivedAt: new Date().toISOString(),
      payload,
    };
    ensureLocalDb();
    localStore.webhook_logs.unshift(record);
    if (localStore.webhook_logs.length > 50) localStore.webhook_logs.pop();
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(config.firebase.paths.logs).push(record).catch(() => {});
    }
    return record;
  },

  async getWebhookLogs(limit = 20) {
    ensureLocalDb();
    return localStore.webhook_logs.slice(0, limit);
  },

  // ===================== META DATA DELETION CALLBACK =====================
  async handleMetaDataDeletion(userId, confirmationCode) {
    ensureLocalDb();
    const now = new Date().toISOString();
    let deletedCount = 0;

    const matchesUser = (item) => {
      if (!item || !userId) return false;
      return (
        item.meta_user_id === userId ||
        item.user_id === userId ||
        item.fb_user_id === userId ||
        item.id === `meta_${userId}`
      );
    };

    const deletedLeadIds = [];
    localStore.leads = localStore.leads.filter((lead) => {
      if (matchesUser(lead)) {
        deletedLeadIds.push(lead.id);
        deletedCount++;
        return false;
      }
      return true;
    });

    const deletedBinIds = [];
    localStore.leads_bin = localStore.leads_bin.filter((lead) => {
      if (matchesUser(lead)) {
        deletedBinIds.push(lead.id);
        deletedCount++;
        return false;
      }
      return true;
    });

    const receipt = {
      confirmation_code: confirmationCode,
      user_id: String(userId || ''),
      status: 'completed',
      deletedRecordsCount: deletedCount,
      requestedAt: now,
      completedAt: now,
    };

    localStore.data_deletions = localStore.data_deletions || {};
    localStore.data_deletions[confirmationCode] = receipt;
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      for (const id of deletedLeadIds) {
        rtdb.ref(`${config.firebase.paths.leads}/${id}`).remove().catch(() => {});
      }
      for (const id of deletedBinIds) {
        rtdb.ref(`${config.firebase.paths.bin}/${id}`).remove().catch(() => {});
      }
      rtdb.ref(`data_deletions/${confirmationCode}`).set(receipt).catch(() => {});
    }

    return receipt;
  },

  async getDataDeletionStatus(confirmationCode) {
    ensureLocalDb();
    if (!confirmationCode) return null;

    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB timeout')), 800)
        );
        const fetchPromise = rtdb.ref(`data_deletions/${confirmationCode}`).once('value');
        const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
        const val = snapshot.val();
        if (val) return val;
      } catch (_) {}
    }

    return (localStore.data_deletions && localStore.data_deletions[confirmationCode]) || null;
  },

  // ===================== SETTINGS & DYNAMIC META CONFIG =====================
  async getMetaConfig() {
    ensureLocalDb();
    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB timeout')), 800)
        );
        const fetchPromise = rtdb.ref('settings/meta_config').once('value');
        const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
        const val = snapshot.val();
        if (val) return val;
      } catch (_) {}
    }
    return localStore.settings?.meta_config || null;
  },

  async saveMetaConfig(metaConfig) {
    ensureLocalDb();
    const updated = {
      ...metaConfig,
      updated_time: new Date().toISOString(),
    };
    localStore.settings.meta_config = updated;
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref('settings/meta_config').set(updated).catch(() => {});
    }
    return updated;
  },

  // ===================== NOTIFICATIONS (ADMIN & SALES AGENTS) =====================
  async saveNotification(notification) {
    ensureLocalDb();
    localStore.notifications.unshift(notification);
    if (localStore.notifications.length > 100) localStore.notifications.pop();
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(`notifications/${notification.id}`).set(notification).catch((err) => {
        console.warn('⚠️ RTDB saveNotification note:', err.message);
      });
    }
    return notification;
  },

  async getNotifications({ limit = 50, role, leadId, userName, userId } = {}) {
    ensureLocalDb();
    let list = [];
    let fetchedFromRtdb = false;

    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB query timeout')), 1500)
        );
        const fetchPromise = rtdb.ref('notifications').limitToLast(limit * 3).once('value');
        const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
        const val = snapshot.val();
        fetchedFromRtdb = true;
        if (val) {
          list = Object.values(val).sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
        } else {
          // RTDB node is empty (e.g., cleared by admin) — keep localStore in sync
          localStore.notifications = [];
          persistLocalDb();
        }
      } catch (err) {
        console.warn('⚠️ RTDB getNotifications fallback to local:', err.message);
      }
    }

    if (!fetchedFromRtdb && list.length === 0) {
      list = [...localStore.notifications];
    }

    const cleanRole = (role || '').toLowerCase();
    if (cleanRole.includes('agent') || cleanRole.includes('executive') || cleanRole.includes('sales')) {
      // STRICT: Sales agents MUST NEVER receive admin notifications
      list = list.filter((n) => {
        const tRole = (n.targetRole || '').toLowerCase();
        if (tRole === 'admin') return false;
        if (tRole === 'sales_agent' || tRole === 'all') {
          if (userName) {
            const assigned = (n.assignedTo || n.targetUserName || n.targetUserId || '').toLowerCase().trim();
            const uName = userName.toLowerCase().trim();
            if (assigned && assigned !== 'available for claim' && assigned !== 'unassigned') {
              if (assigned !== uName && !assigned.includes(uName) && !uName.includes(assigned)) {
                return false;
              }
            }
          }
          return true;
        }
        return false;
      });
    } else if (cleanRole === 'admin') {
      list = list.filter((n) => !n.targetRole || n.targetRole === 'admin' || n.targetRole === 'all');
    }

    if (leadId) {
      list = list.filter((n) => n.leadId === leadId);
    }

    return list.slice(0, limit);
  },

  async markNotificationRead(id) {
    ensureLocalDb();
    const item = localStore.notifications.find((n) => n.id === id);
    if (item) item.read = true;
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref(`notifications/${id}/read`).set(true).catch(() => {});
    }
    return true;
  },

  async markAllNotificationsRead(role, userName) {
    ensureLocalDb();
    const cleanRole = (role || '').toLowerCase();
    localStore.notifications.forEach((n) => {
      const tRole = (n.targetRole || '').toLowerCase();
      if (cleanRole.includes('agent') || cleanRole.includes('executive') || cleanRole.includes('sales')) {
        if (tRole === 'sales_agent' || tRole === 'all') {
          if (userName) {
            const assigned = (n.assignedTo || n.targetUserName || n.targetUserId || '').toLowerCase().trim();
            const uName = userName.toLowerCase().trim();
            if (assigned && assigned !== 'available for claim' && assigned !== 'unassigned') {
              if (assigned !== uName && !assigned.includes(uName) && !uName.includes(assigned)) {
                return;
              }
            }
          }
          n.read = true;
        }
      } else if (cleanRole === 'admin') {
        if (tRole === 'admin' || tRole === 'all') {
          n.read = true;
        }
      } else {
        n.read = true;
      }
    });
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB timeout')), 800)
        );
        const fetchPromise = rtdb.ref('notifications').once('value');
        const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
        const val = snapshot.val();
        if (val) {
          const updates = {};
          Object.keys(val).forEach((k) => {
            if (!role || val[k].targetRole === role || val[k].targetRole === 'all') {
              updates[`notifications/${k}/read`] = true;
            }
          });
          await rtdb.ref().update(updates);
        }
      } catch (_) {}
    }
    return true;
  },

  async deleteNotification(id) {
    ensureLocalDb();
    localStore.notifications = localStore.notifications.filter((n) => n.id !== id);
    persistLocalDb();

    if (isLiveFirebase && rtdb && id) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB timeout')), 2500)
        );
        await Promise.race([rtdb.ref(`notifications/${id}`).remove(), timeoutPromise]);
      } catch (err) {
        console.warn('⚠️ RTDB deleteNotification note:', err.message);
      }
    }
    return true;
  },

  async clearAllNotifications() {
    ensureLocalDb();
    localStore.notifications = [];
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB timeout')), 2500)
        );
        await Promise.race([rtdb.ref('notifications').remove(), timeoutPromise]);
      } catch (err) {
        console.warn('⚠️ RTDB clearAllNotifications note:', err.message);
      }
    }
    return true;
  },

  // ===================== MULTI-DEVICE FCM TOKENS =====================
  async saveDeviceToken({ userId, token, role, name, deviceName = 'Mobile Device', platform = 'android', updatedAt }) {
    ensureLocalDb();
    const tokenKey = Buffer.from(token).toString('base64').replace(/[^a-zA-Z0-9]/g, '_').slice(-32);

    if (!localStore.fcm_tokens[userId]) {
      localStore.fcm_tokens[userId] = {
        userId,
        name: name || 'App User',
        role: role || 'sales_agent',
        devices: {},
      };
    }
    localStore.fcm_tokens[userId].name = name || localStore.fcm_tokens[userId].name;
    localStore.fcm_tokens[userId].role = role || localStore.fcm_tokens[userId].role;
    if (!localStore.fcm_tokens[userId].devices) {
      localStore.fcm_tokens[userId].devices = {};
    }
    localStore.fcm_tokens[userId].devices[tokenKey] = {
      token,
      deviceName,
      platform,
      updatedAt: updatedAt || new Date().toISOString(),
    };
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      const deviceRecord = {
        token,
        deviceName,
        platform,
        updatedAt: updatedAt || new Date().toISOString(),
      };
      rtdb.ref(`fcm_tokens/${userId}/devices/${tokenKey}`).set(deviceRecord).catch(() => {});
      rtdb.ref(`fcm_tokens/${userId}/name`).set(name || 'App User').catch(() => {});
      rtdb.ref(`fcm_tokens/${userId}/role`).set(role || 'sales_agent').catch(() => {});
    }
    return true;
  },

  async getUserDeviceTokens(userIdentifier) {
    if (!userIdentifier) return [];
    ensureLocalDb();
    const cleanId = String(userIdentifier).toLowerCase().trim();
    let tokens = [];

    // Check RTDB first with timeout
    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB token query timeout')), 1000)
        );
        const fetchPromise = rtdb.ref('fcm_tokens').once('value');
        const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
        const val = snapshot.val();
        if (val) {
          Object.entries(val).forEach(([uid, uData]) => {
            const matchesId = uid.toLowerCase() === cleanId;
            const matchesName = uData.name && uData.name.toLowerCase().includes(cleanId);
            if (matchesId || matchesName) {
              if (uData.devices) {
                Object.values(uData.devices).forEach((d) => {
                  if (d && d.token) tokens.push(d.token);
                });
              } else if (uData.token) {
                tokens.push(uData.token);
              }
            }
          });
        }
      } catch (_) {}
    }

    // Fallback to localStore
    if (tokens.length === 0) {
      Object.entries(localStore.fcm_tokens).forEach(([uid, uData]) => {
        const matchesId = uid.toLowerCase() === cleanId;
        const matchesName = uData.name && uData.name.toLowerCase().includes(cleanId);
        if (matchesId || matchesName) {
          if (uData.devices) {
            Object.values(uData.devices).forEach((d) => {
              if (d && d.token) tokens.push(d.token);
            });
          } else if (uData.token) {
            tokens.push(uData.token);
          }
        }
      });
    }

    return Array.from(new Set(tokens));
  },

  async getDeviceTokens(role) {
    ensureLocalDb();
    let tokens = [];

    if (isLiveFirebase && rtdb) {
      try {
        const timeoutPromise = new Promise((_, reject) =>
          setTimeout(() => reject(new Error('RTDB token query timeout')), 1000)
        );
        const fetchPromise = rtdb.ref('fcm_tokens').once('value');
        const snapshot = await Promise.race([fetchPromise, timeoutPromise]);
        const val = snapshot.val();
        if (val) {
          Object.values(val).forEach((item) => {
            if (item) {
              if (!role || item.role === role) {
                if (item.devices) {
                  Object.values(item.devices).forEach((d) => {
                    if (d && d.token) tokens.push(d.token);
                  });
                } else if (item.token) {
                  tokens.push(item.token);
                }
              }
            }
          });
        }
      } catch (_) {}
    }

    if (tokens.length === 0) {
      Object.values(localStore.fcm_tokens).forEach((item) => {
        if (item) {
          if (!role || item.role === role) {
            if (item.devices) {
              Object.values(item.devices).forEach((d) => {
                if (d && d.token) tokens.push(d.token);
              });
            } else if (item.token) {
              tokens.push(item.token);
            }
          }
        }
      });
    }

    return Array.from(new Set(tokens));
  },

  // ===================== NOTIFICATION LOGS & AUDIT =====================
  logNotificationEvent(event) {
    ensureLocalDb();
    if (!localStore.notification_logs) {
      localStore.notification_logs = [];
    }
    const logRecord = {
      id: `notiflog_${Date.now()}_${Math.random().toString(36).substr(2, 6)}`,
      timestamp: new Date().toISOString(),
      ...event,
    };
    localStore.notification_logs.unshift(logRecord);
    if (localStore.notification_logs.length > 100) {
      localStore.notification_logs.pop();
    }
    persistLocalDb();

    if (isLiveFirebase && rtdb) {
      rtdb.ref('notification_logs').push(logRecord).catch(() => {});
    }
    return logRecord;
  },

  getNotificationLogs(limit = 50) {
    ensureLocalDb();
    return (localStore.notification_logs || []).slice(0, limit);
  },

  async getAllRegisteredDevices() {
    ensureLocalDb();
    const result = [];
    const tokensObj = localStore.fcm_tokens || {};
    Object.entries(tokensObj).forEach(([userId, userData]) => {
      const devices = userData.devices || {};
      Object.entries(devices).forEach(([deviceKey, dev]) => {
        result.push({
          userId,
          userName: userData.name,
          role: userData.role,
          token: dev.token,
          deviceName: dev.deviceName,
          platform: dev.platform,
          updatedAt: dev.updatedAt,
        });
      });
      if (Object.keys(devices).length === 0 && userData.token) {
        result.push({
          userId,
          userName: userData.name,
          role: userData.role,
          token: userData.token,
          deviceName: 'Primary Device',
          platform: 'mobile',
          updatedAt: userData.updatedAt || new Date().toISOString(),
        });
      }
    });
    return result;
  },
};

const notificationService = require('./notificationService');
notificationService.setFirebaseService(FirebaseService);

module.exports = FirebaseService;
