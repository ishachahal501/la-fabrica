const express = require('express');
const mongoose = require('mongoose');
const ActivityLog = require('../models/ActivityLog');
const User = require('../models/User');
const { protect, authorize } = require('../middleware/authMiddleware');

const router = express.Router();

router.use(protect);
router.use(authorize('designer'));

const ACTIONS = ['stock_add', 'stock_reduce', 'stock_set', 'price_change', 'threshold_change'];

// The point in time the designer last opened the feed. New accounts start from their creation date.
function seenAtFor(user) {
    return user.activitySeenAt || user.createdAt || new Date(0);
}

// GET /api/activity?limit=30&before=<id>&managerId=<id>&action=stock_add
router.get('/', async (req, res) => {
    try {
        const limit = Math.min(Math.max(parseInt(req.query.limit, 10) || 30, 1), 100);
        const filter = { designerId: req.user._id };

        if (req.query.before !== undefined) {
            if (typeof req.query.before !== 'string' || !mongoose.isValidObjectId(req.query.before)) {
                return res.status(400).json({ message: 'Invalid cursor' });
            }
            filter._id = { $lt: new mongoose.Types.ObjectId(req.query.before) };
        }
        if (req.query.managerId !== undefined && req.query.managerId !== '') {
            if (typeof req.query.managerId !== 'string' || !mongoose.isValidObjectId(req.query.managerId)) {
                return res.status(400).json({ message: 'Invalid managerId' });
            }
            filter.actorId = new mongoose.Types.ObjectId(req.query.managerId);
        }
        if (req.query.action !== undefined && req.query.action !== '') {
            if (!ACTIONS.includes(req.query.action)) {
                return res.status(400).json({ message: 'Invalid action filter' });
            }
            filter.action = req.query.action;
        }

        const rows = await ActivityLog.find(filter).sort({ _id: -1 }).limit(limit + 1).lean();
        const hasMore = rows.length > limit;
        const page = hasMore ? rows.slice(0, limit) : rows;
        const seenAt = seenAtFor(req.user);

        res.json({
            items: page.map((r) => ({ ...r, isNew: new Date(r.createdAt) > new Date(seenAt) })),
            nextCursor: hasMore ? String(page[page.length - 1]._id) : null,
            seenAt
        });
    } catch (error) {
        console.error('ACTIVITY LIST ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to load activity' });
    }
});

// GET /api/activity/unread-count  (capped at 100 so the query stays cheap)
router.get('/unread-count', async (req, res) => {
    try {
        const count = await ActivityLog.countDocuments(
            { designerId: req.user._id, createdAt: { $gt: seenAtFor(req.user) } },
            { limit: 100 }
        );
        res.json({ count });
    } catch (error) {
        console.error('ACTIVITY COUNT ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to load notification count' });
    }
});

// POST /api/activity/mark-seen
router.post('/mark-seen', async (req, res) => {
    try {
        const seenAt = new Date();
        await User.updateOne({ _id: req.user._id }, { $set: { activitySeenAt: seenAt } });
        res.json({ seenAt });
    } catch (error) {
        console.error('ACTIVITY SEEN ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to update notification state' });
    }
});

module.exports = router;
