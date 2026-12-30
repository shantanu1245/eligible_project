const express = require('express');
const router = express.Router();
const webhookController = require('../controllers/webhookController');

// Meta Webhook Verification (Handshake)
router.get('/meta', webhookController.verifyWebhook);

// Meta Real-time Event Receiver
router.post('/meta', webhookController.handleWebhook);

// Meta Data Deletion Request Callback & Status
router.post('/meta/data-deletion', webhookController.handleDataDeletion);
router.get('/meta/deletion-status', webhookController.getDeletionStatus);

// Webhook Audit Logs
router.get('/logs', webhookController.getLogs);

module.exports = router;
