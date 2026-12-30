const express = require('express');
const router = express.Router();
const metaController = require('../controllers/metaController');

// Status, Diagnostics, and Active Configuration
router.get('/status', metaController.getStatus);
router.get('/billing', metaController.getBilling);
router.get('/diagnostics', metaController.getDiagnostics);
router.get('/config', metaController.getConfig);
router.post('/config', metaController.saveConfig);

// Token Discovery & Connection
router.post('/discover', metaController.discover);
router.post('/test-connection', metaController.testConnection);
router.post('/extend-token', metaController.extendToken);
router.get('/lead-forms', metaController.getLeadForms);
router.get('/leadgen-forms', metaController.getLeadForms);
router.post('/lead-forms', metaController.createLeadForm);
router.post('/upload-image', metaController.uploadImage);

// Meta Marketing API Assets (Ad Accounts, Campaigns, Ad Sets, Ads)
router.get('/accounts', metaController.getAccounts);
router.get('/campaigns', metaController.getCampaigns);
router.get('/adsets', metaController.getAdSets);
router.patch('/adsets/:id', metaController.updateAdSet);
router.get('/ads', metaController.getAds);
router.patch('/ads/:id', metaController.updateAd);

// Performance Insights & Reporting
router.get('/insights', metaController.getInsights);
router.get('/sync-status', metaController.getSyncStatus);
router.get('/live-sync', metaController.getLiveSync);
router.post('/clear-cache', metaController.clearCache);

module.exports = router;
