const config = require('../config/config');
const metaService = require('../services/metaService');
const firebaseService = require('../services/firebase');

const MetaController = {
  /**
   * GET /api/meta/status
   * Comprehensive status of Firebase & Meta Ads integrations
   */
    /**
   * GET /api/meta/billing
   * Live prepaid balance, billing status, and funding details
   */
  async getBilling(req, res) {
    try {
      const { adAccountId } = req.query;
      const billing = await metaService.getAdAccountBilling(adAccountId);
      res.json({
        success: true,
        data: billing,
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

async getStatus(req, res) {
    const metaStatus = metaService.getStatus();
    const firebaseStatus = firebaseService.getStatus();

    res.json({
      success: true,
      data: {
        server: {
          port: config.port,
          environment: config.env,
          uptime: process.uptime(),
        },
        firebase: firebaseStatus,
        meta: {
          ...metaStatus,
          webhookEndpoint: `${req.protocol}://${req.get('host') || 'localhost:5000'}/api/webhooks/meta`,
          verifyToken: config.meta.webhookVerifyToken,
        },
      },
    });
  },

  /**
   * GET /api/meta/diagnostics
   * Validates token and reports granted permissions, expiration, and required permission checks
   */
  async getDiagnostics(req, res) {
    try {
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const diag = await metaService.getDiagnostics({ forceRefresh });
      res.json({
        success: diag.tokenValid,
        data: diag,
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * GET /api/meta/accounts
   * Phase 3.A: Retrieve accessible Ad Accounts with status, currency, timezone, and spend
   */
  async getAccounts(req, res) {
    try {
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const accounts = await metaService.getAdAccounts({ forceRefresh });
      res.json({
        success: true,
        count: accounts.length,
        data: accounts,
        selectedAccountId: metaService.adAccountId || (accounts[0] ? accounts[0].id : null),
      });
    } catch (err) {
      console.error('❌ [MetaController:getAccounts] Error:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        error: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * GET /api/meta/campaigns
   * Phase 3.B: Retrieve Campaigns from Meta with live metrics
   */
  async getCampaigns(req, res) {
    try {
      const { adAccountId, datePreset, status } = req.query;
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const targetAccount = adAccountId || metaService.adAccountId;

      // 1. Fetch campaigns from local/Firebase database (ensures all created campaigns exist)
      const dbCampaigns = await firebaseService.getCampaigns();

      // 2. Fetch live campaigns & adsets from Meta Marketing API (if connected)
      let liveCampaigns = null;
      let liveAdSets = [];
      try {
        [liveCampaigns, liveAdSets] = await Promise.all([
          metaService.getCampaigns(targetAccount, { datePreset, status, forceRefresh }),
          metaService.getAdSets(targetAccount, { datePreset, forceRefresh }).catch(() => []),
        ]);
      } catch (liveErr) {
        console.warn('⚠️ [MetaController] Live Meta campaigns note:', liveErr.message);
      }

      const adSetBudgetByCampaign = new Map();
      for (const as of (liveAdSets || [])) {
        if (as.campaignId && as.dailyBudget != null && as.dailyBudget > 0) {
          const prev = adSetBudgetByCampaign.get(as.campaignId) || 0;
          adSetBudgetByCampaign.set(as.campaignId, prev + Number(as.dailyBudget));
        }
      }

      // 3. Normalizer to ensure both camelCase and snake_case are present for Flutter UI
      const formatCampaign = (c) => {
        const id = c.id || c.meta_campaign_id;
        const rawBudget = c.dailyBudget != null ? c.dailyBudget : (c.daily_budget != null ? c.daily_budget : null);
        const dailyBudget = rawBudget != null ? Number(rawBudget) : (adSetBudgetByCampaign.get(id) ?? null);
        const leadsCount = c.leadsCount != null ? c.leadsCount : (c.leads_count != null ? c.leads_count : (c.leads || 0));
        const spend = c.spend != null ? parseFloat(c.spend) : 0;
        const effectiveStatus = (c.effective_status || c.effectiveStatus || c.status || 'ACTIVE').toUpperCase();
        return {
          ...c,
          id,
          meta_campaign_id: c.meta_campaign_id || id,
          name: c.name || 'Untitled Campaign',
          dailyBudget,
          daily_budget: dailyBudget,
          leadsCount,
          leads_count: leadsCount,
          spend,
          status: effectiveStatus,
          effectiveStatus,
          platform: c.platform || 'Facebook & Instagram',
          startTime: c.startTime || c.start_time || c.created_time || null,
          stopTime: c.stopTime || c.stop_time || null,
          createdTime: c.createdTime || c.created_time || c.startTime || null,
          created_time: c.created_time || c.createdTime || c.startTime || new Date().toISOString(),
        };
      };

      const mergedMap = new Map();

      // Populate local database campaigns
      for (const dbc of (dbCampaigns || [])) {
        if (dbc.id && dbc.id.startsWith('camp_meta_')) continue;
        const item = formatCampaign(dbc);
        const key = item.id;
        if (key) mergedMap.set(key, item);
      }

      // Overlay live Meta campaigns (updates live status, spend, impressions from Meta without clobbering real DB budget with null)
      if (Array.isArray(liveCampaigns)) {
        for (const lc of liveCampaigns) {
          const item = formatCampaign(lc);
          const key = item.id;
          const existing = mergedMap.get(key) || {};
          const resolvedBudget = item.dailyBudget != null ? item.dailyBudget : (existing.dailyBudget ?? null);
          mergedMap.set(key, {
            ...existing,
            ...item,
            dailyBudget: resolvedBudget,
            daily_budget: resolvedBudget,
          });
        }
      }

      const finalCampaigns = Array.from(mergedMap.values());
      // Sort newest first
      finalCampaigns.sort((a, b) => {
        const tA = new Date(a.created_time || a.startTime || 0).getTime();
        const tB = new Date(b.created_time || b.startTime || 0).getTime();
        return tB - tA;
      });

      res.json({
        success: true,
        source: liveCampaigns ? 'meta_live_and_db' : 'database_fallback',
        adAccountId: targetAccount || 'local',
        count: finalCampaigns.length,
        data: finalCampaigns,
      });
    } catch (err) {
      console.error('❌ [MetaController:getCampaigns] Error:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        error: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * GET /api/meta/adsets
   * Phase 3.C: Retrieve Ad Sets with budget, schedule, targeting, and metrics
   */
  async getAdSets(req, res) {
    try {
      const { adAccountId, campaignId, datePreset, status } = req.query;
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const targetAccount = adAccountId || metaService.adAccountId;

      const adSets = await metaService.getAdSets(targetAccount, { campaignId, datePreset, status, forceRefresh });
      res.json({
        success: true,
        adAccountId: targetAccount,
        campaignId: campaignId || null,
        count: adSets.length,
        data: adSets,
      });
    } catch (err) {
      console.error('❌ [MetaController:getAdSets] Error:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        error: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * GET /api/meta/ads
   * Phase 3.D: Retrieve Ads with creative metadata, destination, and metrics
   */
  async getAds(req, res) {
    try {
      const { adAccountId, campaignId, adSetId, datePreset, status } = req.query;
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const targetAccount = adAccountId || metaService.adAccountId;

      const ads = await metaService.getAds(targetAccount, { campaignId, adSetId, datePreset, status, forceRefresh });
      res.json({
        success: true,
        adAccountId: targetAccount,
        campaignId: campaignId || null,
        adSetId: adSetId || null,
        count: ads.length,
        data: ads,
      });
    } catch (err) {
      console.error('❌ [MetaController:getAds] Error:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        error: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * GET /api/meta/insights
   * Phase 3.E: Retrieve aggregated or daily performance insights with date presets
   */
  async getInsights(req, res) {
    try {
      const { adAccountId, level, id, datePreset, timeIncrement, since, until } = req.query;
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const targetAccount = adAccountId || metaService.adAccountId;

      const timeRange = since && until ? { since, until } : null;

      const insights = await metaService.getInsights({
        adAccountId: targetAccount,
        level: level || 'account',
        id: id || null,
        datePreset: datePreset || 'last_30d',
        timeRange,
        timeIncrement: timeIncrement || null,
        forceRefresh,
      });

      res.json({
        success: true,
        data: insights,
      });
    } catch (err) {
      console.error('❌ [MetaController:getInsights] Error:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        error: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * GET /api/meta/sync-status
   * Phase 4 / 5: Get status and metrics of last lead sync
   */
  async getSyncStatus(req, res) {
    res.json({
      success: true,
      data: metaService.lastSyncInfo,
    });
  },

  /**
   * POST /api/meta/discover
   * Validates token and auto-discovers User Profile, Ad Accounts, Pages, and Forms
   */
  async discover(req, res) {
    try {
      const { accessToken } = req.body;
      if (!accessToken) {
        return res.status(400).json({ success: false, message: 'Access Token is required.' });
      }

      console.log('🔍 [MetaController] Discovering assets for provided token...');
      const discovered = await metaService.discoverAssets(accessToken);
      res.json(discovered);
    } catch (err) {
      console.error('❌ [Discover Error]:', err.message);
      res.status(err.statusCode || 400).json({
        success: false,
        message: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * POST /api/meta/config
   * Saves dynamic Meta account configuration
   */
  async saveConfig(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Modifying Meta configurations is restricted to system administrators.',
        });
      }
      const { accessToken, adAccountId, pageId, appSecret, pageName, adAccountName, appId } = req.body;

      if (!accessToken) {
        return res.status(400).json({ success: false, message: 'Access Token is required.' });
      }

      // Update runtime service
      metaService.setCredentials({
        accessToken,
        adAccountId,
        pageId,
        appId,
        appSecret,
        pageName,
        adAccountName,
      });

      // Save to Firebase RTDB
      const saved = await firebaseService.saveMetaConfig({
        accessToken,
        adAccountId: adAccountId || metaService.adAccountId,
        pageId: pageId || metaService.pageId,
        appId: appId || metaService.appId,
        appSecret: appSecret || metaService.appSecret,
        pageName: pageName || '',
        adAccountName: adAccountName || '',
      });

      res.json({
        success: true,
        message: 'Meta account configuration successfully connected and saved!',
        data: {
          ...metaService.getStatus(),
          savedAt: saved.updated_time,
        },
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * GET /api/meta/config
   * Retrieves active Meta configuration (with masked token)
   */
  async getConfig(req, res) {
    try {
      const savedConfig = await firebaseService.getMetaConfig();
      const status = metaService.getStatus();

      res.json({
        success: true,
        data: {
          ...status,
          config: savedConfig
            ? {
                adAccountId: savedConfig.adAccountId,
                pageId: savedConfig.pageId,
                pageName: savedConfig.pageName,
                adAccountName: savedConfig.adAccountName,
                updated_time: savedConfig.updated_time,
              }
            : null,
        },
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * POST /api/meta/test-connection
   * Test live Meta access token against Graph API
   */
  async testConnection(req, res) {
    const result = await metaService.testConnection();
    res.json(result);
  },

  /**
   * POST /api/meta/extend-token
   * Exchanges a short-lived User token for a 60-day Long-Lived Token
   */
  async extendToken(req, res) {
    try {
      const { accessToken } = req.body;
      const result = await metaService.exchangeForLongLivedToken(accessToken);
      if (result.success && result.accessToken) {
        metaService.setCredentials({ accessToken: result.accessToken });
      }
      res.json(result);
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * GET /api/meta/lead-forms
   * Get available Lead Generation forms for campaign creation & sync
   */
  async getLeadForms(req, res) {
    try {
      const pageId = req.query.pageId || metaService.pageId;
      const forceRefresh = req.query.refresh === 'true' || req.query.forceRefresh === 'true';
      const forms = await metaService.getLeadForms(pageId, { forceRefresh });
      res.json({
        success: true,
        count: forms.length,
        data: forms,
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * POST /api/meta/lead-forms
   * Create an instant Lead Gen Form on connected Facebook Page
   */
  async createLeadForm(req, res) {
    try {
      const { pageId, name } = req.body;
      const form = await metaService.createLeadGenForm({ pageId, name });
      res.json({
        success: true,
        message: 'Lead form created successfully on Facebook Page',
        data: form,
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * POST /api/meta/clear-cache
   * Invalidate in-memory Meta cache
   */
    /**
   * POST /api/meta/upload-image
   * Uploads an ad banner/image to Meta Marketing API
   * Accepts { imageBase64, filename }
   */
  async uploadImage(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Uploading ad creatives is restricted to system administrators.',
        });
      }
      const { imageBase64, filename } = req.body;
      if (!imageBase64) {
        return res.status(400).json({ success: false, message: 'imageBase64 is required' });
      }

      const result = await metaService.uploadAdImage({
        imageBase64,
        filename: filename || 'ad_creative.jpg',
      });

      res.json({
        success: true,
        message: 'Image uploaded successfully to Meta Ad Account',
        data: result,
      });
    } catch (err) {
      console.error('❌ [Upload Ad Image Error]:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        error: err.message,
        details: err.response?.data?.error || null,
      });
    }
  },

  async clearCache(req, res) {
    metaService.clearCache();
    res.json({ success: true, message: 'Meta cache cleared successfully' });
  },

  /**
   * GET /api/meta/live-sync
   * Unified real-time sync endpoint for campaigns, adsets, ads, billing, and insights
   */
  async getLiveSync(req, res) {
    try {
      const { adAccountId, datePreset = 'maximum', forceRefresh = 'false' } = req.query;
      const isForce = forceRefresh === 'true' || forceRefresh === true;
      const targetAccountId = (adAccountId || config.meta.adAccountId || 'act_1593227015623724').trim();
      const dedupeKey = `${targetAccountId}::${datePreset}`;

      MetaController._inFlightLiveSync = MetaController._inFlightLiveSync || new Map();

      let payloadPromise = !isForce ? MetaController._inFlightLiveSync.get(dedupeKey) : null;
      if (!payloadPromise) {
        payloadPromise = (async () => {
          const [campaignsRes, adSetsRes, adsRes, billingRes, insightsRes, syncStatusRes] = await Promise.allSettled([
            metaService.getCampaigns(targetAccountId, { forceRefresh: isForce, datePreset }),
            metaService.getAdSets(targetAccountId, { forceRefresh: isForce, datePreset }),
            metaService.getAds(targetAccountId, { forceRefresh: isForce, datePreset }),
            metaService.getAdAccountBilling(targetAccountId, { forceRefresh: isForce }),
            metaService.getInsights({ adAccountId: targetAccountId, forceRefresh: isForce, datePreset }),
            Promise.resolve(metaService.lastSyncInfo || {}),
          ]);

          return {
            campaigns: campaignsRes.status === 'fulfilled' ? campaignsRes.value : [],
            adSets: adSetsRes.status === 'fulfilled' ? adSetsRes.value : [],
            ads: adsRes.status === 'fulfilled' ? adsRes.value : [],
            billing: billingRes.status === 'fulfilled' ? billingRes.value : {},
            insights: insightsRes.status === 'fulfilled' ? insightsRes.value : {},
            syncStatus: syncStatusRes.status === 'fulfilled' ? syncStatusRes.value : {},
            timestamp: new Date().toISOString(),
          };
        })().finally(() => {
          MetaController._inFlightLiveSync.delete(dedupeKey);
        });

        if (!isForce) {
          MetaController._inFlightLiveSync.set(dedupeKey, payloadPromise);
        }
      }

      const data = await payloadPromise;
      res.json({ success: true, data });
    } catch (err) {
      console.error('❌ [LiveSync Error]:', err.message);
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * PATCH /api/meta/adsets/:id
   * Edit Ad Set name, status, budget, schedule, optimization goal, and targeting
   */
  async updateAdSet(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Editing ad sets is restricted to administrators.',
        });
      }

      const { id } = req.params;
      const { name, status, dailyBudget, lifetimeBudget, endTime, optimizationGoal, targeting } = req.body || {};

      if (dailyBudget !== undefined && (isNaN(Number(dailyBudget)) || Number(dailyBudget) <= 0)) {
        return res.status(400).json({ success: false, message: 'Daily budget must be greater than 0' });
      }
      if (lifetimeBudget !== undefined && (isNaN(Number(lifetimeBudget)) || Number(lifetimeBudget) <= 0)) {
        return res.status(400).json({ success: false, message: 'Lifetime budget must be greater than 0' });
      }
      if (status !== undefined && !['ACTIVE', 'PAUSED'].includes(String(status).toUpperCase())) {
        return res.status(400).json({ success: false, message: "Status must be 'ACTIVE' or 'PAUSED'" });
      }

      const result = await metaService.updateAdSet(id, {
        name,
        status: status ? String(status).toUpperCase() : undefined,
        dailyBudget: dailyBudget !== undefined ? Number(dailyBudget) : undefined,
        lifetimeBudget: lifetimeBudget !== undefined ? Number(lifetimeBudget) : undefined,
        endTime,
        optimizationGoal,
        targeting,
      });

      res.json({ success: true, message: 'Ad Set updated successfully', data: result });
    } catch (err) {
      res.status(err.statusCode || 500).json({
        success: false,
        message: err.message || 'Failed to update ad set',
        error: err.message,
      });
    }
  },

  /**
   * PATCH /api/meta/ads/:id
   * Edit Ad name, status, and/or swap AdCreative (headline, bodyText, linkUrl, callToAction, image)
   */
  async updateAd(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Editing ads is restricted to administrators.',
        });
      }

      const { id } = req.params;
      const { name, status, adAccountId, pageId, headline, bodyText, linkUrl, callToAction, imageHash, imageUrl } = req.body || {};

      if (status !== undefined && !['ACTIVE', 'PAUSED'].includes(String(status).toUpperCase())) {
        return res.status(400).json({ success: false, message: "Status must be 'ACTIVE' or 'PAUSED'" });
      }

      const result = await metaService.updateAdWithCreative(id, {
        name,
        status: status ? String(status).toUpperCase() : undefined,
        adAccountId,
        pageId,
        headline,
        bodyText,
        linkUrl,
        callToAction,
        imageHash,
        imageUrl,
      });

      res.json({ success: true, message: 'Ad updated successfully', data: result });
    } catch (err) {
      res.status(err.statusCode || 500).json({
        success: false,
        message: err.message || 'Failed to update ad',
        error: err.message,
      });
    }
  },
};

module.exports = MetaController;
