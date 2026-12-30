const firebaseService = require('../services/firebase');
const metaService = require('../services/metaService');

const CampaignController = {
  /**
   * GET /api/campaigns
   * List all campaigns from Firebase (and reconciles with Meta API insights if live)
   */
  async getCampaigns(req, res) {
    try {
      const dbCampaigns = await firebaseService.getCampaigns();

      // If Meta credentials are live, optionally fetch latest insights and sync
      if (metaService.isConfigured()) {
        try {
          const metaCampaigns = await metaService.getCampaigns();
          if (metaCampaigns && metaCampaigns.length > 0) {
            for (const mc of metaCampaigns) {
              const existing = dbCampaigns.find((c) => c.meta_campaign_id === mc.id || c.id === mc.id);
              if (existing) {
                const spend = mc.insights?.data?.[0]?.spend ? parseFloat(mc.insights.data[0].spend) : existing.spend;
                await firebaseService.updateCampaign(existing.id, {
                  status: mc.status,
                  spend,
                });
              }
            }
          }
        } catch (syncErr) {
          console.warn('Could not sync live Meta campaign insights:', syncErr.message);
        }
      }

      const refreshed = await firebaseService.getCampaigns();
      res.json({
        success: true,
        count: refreshed.length,
        data: refreshed,
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * POST /api/campaigns
   * Creates a brand new Meta Ads Campaign from Eligible CRM
   * Orchestrates Campaign -> Ad Set -> Ad Creative -> Ad on Meta Marketing API,
   * then records in Firebase Firestore.
   */
  async createCampaign(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Creating Meta campaigns is restricted to system administrators.',
        });
      }
      const {
        name,
        dailyBudget,
        platform = 'Facebook & Instagram',
        targetLocations = ['IN'],
        pageId,
        formId,
        headline,
        bodyText,
        imageUrl,
        imageHash,
        minAge,
        maxAge,
        gender,
        interests,
        specialAdCategory,
        status = 'ACTIVE',
      } = req.body;

      if (!name) {
        return res.status(400).json({ success: false, message: 'Campaign name is required' });
      }

      console.log(`✨ [CampaignController] Creating new Meta Ads Campaign: "${name}" (Form: ${formId || 'none'})`);

      // Execute Meta Marketing API creation pipeline
      const metaResult = await metaService.createFullLeadCampaign({
        name,
        dailyBudget: Number(dailyBudget) || 1000,
        platform,
        targetLocations: Array.isArray(targetLocations) ? targetLocations : ['IN'],
        pageId,
        formId,
        headline: headline || `${name} - Instant Loan Approval`,
        bodyText: bodyText || 'Check your loan eligibility in 2 minutes. Quick paperless sanction guaranteed.',
        imageUrl: imageUrl || 'https://images.unsplash.com/photo-1554224155-8d04cb21cd6c?w=1080',
        imageHash: imageHash || null,
        minAge: minAge || null,
        maxAge: maxAge || null,
        gender: gender || null,
        interests: interests || null,
        specialAdCategory: specialAdCategory || 'FINANCIAL_PRODUCTS_SERVICES',
        status: status || 'ACTIVE',
      });

      // Save directly to Firebase Firestore
      const savedToFirebase = await firebaseService.saveCampaign(metaResult);

      res.status(201).json({
        success: true,
        message: 'Campaign created successfully on Meta Ads and recorded in Firebase',
        data: savedToFirebase,
      });
    } catch (err) {
      console.error('❌ [Campaign Creation Error]:', err.message);
      res.status(err.statusCode || 500).json({
        success: false,
        message: err.message,
        error: err.message,
        details: err.metaError || null,
      });
    }
  },

  /**
   * PATCH /api/campaigns/:id/status
   * Pause or Activate campaign on Meta Ads & Firebase
   */
  async toggleCampaignStatus(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Modifying campaign status is restricted to system administrators.',
        });
      }
      const { id } = req.params;
      const { status } = req.body; // 'ACTIVE' or 'PAUSED'

      if (!['ACTIVE', 'PAUSED'].includes(status)) {
        return res.status(400).json({ success: false, message: "Status must be 'ACTIVE' or 'PAUSED'" });
      }

      const campaign = await firebaseService.getCampaigns().then((list) => list.find((c) => c.id === id || c.meta_campaign_id === id));
      const metaCampaignId = campaign?.meta_campaign_id || id;

      // Update on Meta Ads
      if (metaCampaignId) {
        try {
          await metaService.updateCampaignStatus(metaCampaignId, status);
        } catch (mErr) {
          console.warn(`Could not update Meta campaign ${metaCampaignId} status:`, mErr.message);
        }
      }

      // Update in Firebase if stored locally
      const updated = campaign
        ? await firebaseService.updateCampaign(campaign.id, { status })
        : { id, meta_campaign_id: metaCampaignId, status };

      res.json({
        success: true,
        message: `Campaign status updated to ${status}`,
        data: updated,
      });
    } catch (err) {
      res.status(500).json({ success: false, error: err.message });
    }
  },

  /**
   * PATCH /api/campaigns/:id
   * Edit campaign name, daily budget, and/or status on Meta Ads & Firebase
   */
  async updateCampaign(req, res) {
    try {
      const userRole = (req.headers['x-user-role'] || req.body?.userRole || '').toLowerCase();
      if (userRole.includes('executive') || userRole.includes('agent') || userRole.includes('sales')) {
        return res.status(403).json({
          success: false,
          code: 'FORBIDDEN',
          message: 'Access Denied: Editing campaigns is restricted to system administrators.',
        });
      }

      const { id } = req.params;
      const { name, dailyBudget, status, adSetId, bidStrategy, spendCap } = req.body || {};

      if (name !== undefined && (!name || !String(name).trim())) {
        return res.status(400).json({ success: false, message: 'Campaign name cannot be empty' });
      }
      if (dailyBudget !== undefined && (isNaN(Number(dailyBudget)) || Number(dailyBudget) <= 0)) {
        return res.status(400).json({ success: false, message: 'Daily budget must be greater than 0' });
      }
      if (status !== undefined && !['ACTIVE', 'PAUSED'].includes(String(status).toUpperCase())) {
        return res.status(400).json({ success: false, message: "Status must be 'ACTIVE' or 'PAUSED'" });
      }

      const cleanName = name !== undefined ? String(name).trim() : undefined;
      const cleanBudget = dailyBudget !== undefined ? Number(dailyBudget) : undefined;
      const cleanStatus = status !== undefined ? String(status).toUpperCase() : undefined;
      const cleanSpendCap = spendCap !== undefined && Number(spendCap) > 0 ? Number(spendCap) : undefined;

      const campaign = await firebaseService.getCampaigns().then((list) =>
        list.find((c) => c.id === id || c.meta_campaign_id === id)
      );
      const metaCampaignId = campaign?.meta_campaign_id || id;
      const resolvedAdSetId = adSetId || campaign?.meta_adset_id || null;

      await metaService.updateCampaignDetails(metaCampaignId, {
        name: cleanName,
        dailyBudget: cleanBudget,
        status: cleanStatus,
        adSetId: resolvedAdSetId,
        bidStrategy,
        spendCap: cleanSpendCap,
      });

      const dbUpdates = {};
      if (cleanName !== undefined) dbUpdates.name = cleanName;
      if (cleanBudget !== undefined) {
        dbUpdates.dailyBudget = cleanBudget;
        dbUpdates.daily_budget = cleanBudget;
      }
      if (cleanStatus !== undefined) {
        dbUpdates.status = cleanStatus;
        dbUpdates.effectiveStatus = cleanStatus;
      }

      const updated = campaign
        ? await firebaseService.updateCampaign(campaign.id, dbUpdates)
        : { id, meta_campaign_id: metaCampaignId, ...dbUpdates };

      res.json({
        success: true,
        message: 'Campaign updated successfully',
        data: updated,
      });
    } catch (err) {
      res.status(err.statusCode || 500).json({
        success: false,
        message: err.message || 'Failed to update campaign',
        error: err.message,
      });
    }
  },
};

module.exports = CampaignController;
