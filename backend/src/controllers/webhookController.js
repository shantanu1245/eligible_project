const crypto = require('crypto');
const config = require('../config/config');
const metaService = require('../services/metaService');
const firebaseService = require('../services/firebase');

/**
 * Normalizes Meta's field_data array into key-value pairs
 */
function parseMetaFieldData(fieldData = []) {
  const fields = {};
  for (const item of fieldData) {
    const val = Array.isArray(item.values) && item.values.length > 0 ? item.values[0] : '';
    fields[item.name] = val;
  }

  // Attempt to resolve name, email, phone from standard or customized field keys
  const name =
    fields.full_name ||
    fields.first_name ||
    (fields.first_name && fields.last_name ? `${fields.first_name} ${fields.last_name}` : '') ||
    'Meta Lead';

  const email = fields.email || '';
  const phone = fields.phone_number || fields.phone || '';

  // Consolidate extra fields into notes
  const extraNotes = Object.entries(fields)
    .filter(([k]) => !['full_name', 'first_name', 'last_name', 'email', 'phone_number', 'phone'].includes(k))
    .map(([k, v]) => `${k}: ${v}`)
    .join(', ');

  return { name, email, phone, fields, extraNotes };
}

const WebhookController = {
  /**
   * GET /api/webhooks/meta
   * Meta Webhook Subscription Verification (Handshake)
   */
  verifyWebhook(req, res) {
    const mode = req.query['hub.mode'];
    const token = req.query['hub.verify_token'];
    const challenge = req.query['hub.challenge'];

    console.log('📡 [Webhook] Meta verification request received:');
    console.log(`   mode: ${mode}, token: ${token}`);

    const verifiedChallenge = metaService.verifyWebhookChallenge(mode, token, challenge);

    if (verifiedChallenge) {
      console.log('✅ [Webhook] Meta webhook verified successfully! Responding with challenge.');
      return res.status(200).send(challenge);
    } else {
      console.warn('❌ [Webhook] Webhook verification failed. Tokens did not match.');
      return res.status(403).json({ error: 'Verification token mismatch' });
    }
  },

  /**
   * POST /api/webhooks/meta
   * Meta Real-time Lead Event Receiver
   */
  async handleWebhook(req, res) {
    try {
      const payload = req.body;
      const signature = req.headers['x-hub-signature-256'];

      // Verify HMAC-SHA256 signature when App Secret is configured
      if (config.meta.appSecret && req.rawBody) {
        const isValid = metaService.verifyWebhookSignature(req.rawBody, signature);
        if (!isValid) {
          console.warn('❌ [Webhook] Invalid X-Hub-Signature-256 header. Rejecting webhook request.');
          return res.status(403).json({ error: 'Invalid webhook signature' });
        }
      }

      console.log('📥 [Webhook] Incoming verified Meta webhook event received');

      // Always acknowledge receipt to Meta immediately (must respond within 20s)
      res.status(200).send('EVENT_RECEIVED');

      // Async logging to Firebase/Local store
      await firebaseService.logWebhook(payload);

      if (payload.object !== 'page' && payload.object !== 'whatsapp_business_account') {
        console.log(`ℹ️ [Webhook] Unhandled object received: ${payload.object}, skipping.`);
        return;
      }

      // Process entries
      if (Array.isArray(payload.entry)) {
        for (const entry of payload.entry) {
          const changes = entry.changes || [];
          for (const change of changes) {
            // 1. WhatsApp Business incoming messages
            if (change.field === 'messages') {
              const value = change.value || {};
              const contacts = value.contacts || [];
              const messages = value.messages || [];

              for (const msg of messages) {
                const fromNumber = msg.from || '';
                const contact = contacts.find((c) => c.wa_id === fromNumber) || {};
                const contactName = (contact.profile && contact.profile.name) ? contact.profile.name : 'WhatsApp User';
                const messageText = (msg.text && msg.text.body)
                  ? msg.text.body
                  : (msg.type ? `[${msg.type.toUpperCase()} received]` : 'Inquiry message');
                const createdTime = msg.timestamp
                  ? new Date(parseInt(msg.timestamp) * 1000).toISOString()
                  : new Date().toISOString();

                const waLead = {
                  id: `wa_${msg.id || Date.now()}`,
                  name: contactName,
                  phone: fromNumber.startsWith('+') ? fromNumber : `+${fromNumber}`,
                  email: '',
                  source: 'WhatsApp Campaign',
                  campaign: 'WhatsApp Direct Inquiry',
                  message: messageText,
                  note: messageText,
                  status: 'newLead',
                  assignedTo: '',
                  createdAt: createdTime,
                  activities: [
                    {
                      id: `act_${Date.now()}`,
                      title: 'Incoming WhatsApp Message',
                      description: messageText,
                      timestamp: createdTime,
                    },
                  ],
                  followUps: [],
                };

                await firebaseService.saveLead(waLead);
                console.log(`✅ [Webhook] WhatsApp lead saved: "${contactName}" (${fromNumber}): "${messageText}"`);
              }
            }

            // 2. Meta Leadgen forms
            if (change.field === 'leadgen') {
              const leadgenValue = change.value || {};
              const leadgenId = leadgenValue.leadgen_id;
              const formId = leadgenValue.form_id;
              const adId = leadgenValue.ad_id;
              const createdTime = leadgenValue.created_time
                ? new Date(leadgenValue.created_time * 1000).toISOString()
                : new Date().toISOString();

              console.log(`🎯 [Webhook] Leadgen event detected: Lead ID ${leadgenId} from Form ${formId}`);

              // Fetch detailed lead information from Meta Graph API
              try {
                const leadDetails = await metaService.fetchLeadById(leadgenId);
                const { name, email, phone, extraNotes } = parseMetaFieldData(leadDetails.field_data);

                const newLeadRecord = {
                  id: `meta_${leadgenId}`,
                  meta_leadgen_id: leadgenId,
                  meta_form_id: formId,
                  meta_ad_id: adId || leadDetails.ad_id || null,
                  meta_ad_name: leadDetails.ad_name || null,
                  campaign: leadDetails.campaign_name || 'Meta Ad Campaign',
                  name,
                  email,
                  phone,
                  source: 'Meta Ads',
                  status: 'newLead',
                  assignedTo: '', // Initially unassigned for allotment
                  createdAt: createdTime,
                  note: extraNotes ? `Form details: ${extraNotes}` : 'Captured via Meta Lead Ad',
                  activities: [
                    {
                      id: `act_${Date.now()}`,
                      title: 'Lead Captured via Meta Ads',
                      description: `Captured from Meta Form #${formId}`,
                      timestamp: createdTime,
                    },
                  ],
                  followUps: [],
                };

                // Persist into Firebase Firestore
                await firebaseService.saveLead(newLeadRecord);
                console.log(`✅ [Webhook] Lead saved to Firebase: "${name}" (${email || phone})`);
              } catch (fetchErr) {
                console.error(`⚠️ [Webhook] Could not fetch/save lead ${leadgenId}:`, fetchErr.message);
              }
            }
          }
        }
      }
    } catch (err) {
      console.error('❌ [Webhook Error]:', err.message);
    }
  },

  /**
   * GET /api/webhooks/logs
   * Inspect recent webhook events
   */
  async getLogs(req, res) {
    try {
      const logs = await firebaseService.getWebhookLogs(50);
      res.json({ success: true, count: logs.length, logs });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * POST /api/webhooks/meta/data-deletion
   * Meta App Dashboard Data Deletion Request Callback
   */
  async handleDataDeletion(req, res) {
    try {
      const signedRequest = req.body?.signed_request || req.query?.signed_request;
      const data = metaService.parseSignedRequest(signedRequest);
      const userId = data.user_id || '';

      if (!userId) {
        return res.status(400).json({ error: 'Missing user_id in signed_request' });
      }

      const confirmationCode = `del_${crypto.randomBytes(8).toString('hex')}`;
      await firebaseService.handleMetaDataDeletion(userId, confirmationCode);

      const statusUrl = `${req.protocol}://${req.get('host')}/api/webhooks/meta/deletion-status?code=${confirmationCode}`;
      console.log(`🗑️ [Meta Data Deletion] Processed deletion for user_id=${userId} | code=${confirmationCode}`);

      return res.status(200).json({
        url: statusUrl,
        confirmation_code: confirmationCode,
      });
    } catch (err) {
      console.error('❌ [Meta Data Deletion Error]:', err.message);
      return res.status(400).json({ error: err.message });
    }
  },

  /**
   * GET /api/webhooks/meta/deletion-status?code=...
   * Human-readable / JSON status endpoint for Meta Data Deletion requests
   */
  async getDeletionStatus(req, res) {
    try {
      const code = (req.query.code || req.query.id || '').toString().trim();
      if (!code) {
        return res.status(400).json({ success: false, error: 'Missing confirmation code' });
      }

      const receipt = await firebaseService.getDataDeletionStatus(code);
      if (!receipt) {
        return res.status(404).json({
          success: false,
          confirmation_code: code,
          status: 'not_found',
          message: 'No data deletion request found for this confirmation code.',
        });
      }

      if (req.accepts('html') && !req.query.format) {
        return res.status(200).send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Eligible CRM — Data Deletion Status</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f8fafc; color: #0f172a; display: flex; justify-content: center; padding: 48px 16px; margin: 0; }
    .card { background: #fff; border: 1px solid #e2e8f0; border-radius: 12px; padding: 24px 28px; max-width: 480px; width: 100%; box-shadow: 0 1px 3px rgba(0,0,0,0.05); }
    .badge { display: inline-block; background: #dcfce7; color: #166534; font-weight: 600; font-size: 12px; padding: 4px 10px; border-radius: 999px; text-transform: uppercase; }
    h1 { font-size: 20px; margin: 12px 0 8px; }
    p { color: #475569; font-size: 14px; line-height: 1.5; }
    .meta { margin-top: 16px; padding-top: 16px; border-top: 1px solid #e2e8f0; font-size: 13px; color: #334155; }
    code { background: #f1f5f9; padding: 2px 6px; border-radius: 4px; }
  </style>
</head>
<body>
  <div class="card">
    <span class="badge">${receipt.status}</span>
    <h1>Data Deletion Request</h1>
    <p>Your Meta app data deletion request for <strong>Eligible CRM</strong> has been processed.</p>
    <div class="meta">
      <div><strong>Confirmation Code:</strong> <code>${receipt.confirmation_code}</code></div>
      <div><strong>Completed At:</strong> ${receipt.completedAt}</div>
    </div>
  </div>
</body>
</html>`);
      }

      return res.json({ success: true, ...receipt });
    } catch (err) {
      return res.status(500).json({ success: false, error: err.message });
    }
  },
};

module.exports = WebhookController;
