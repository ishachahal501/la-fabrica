const express = require('express');
const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const mongoose = require('mongoose');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const User = require('../models/User');
const Session = require('../models/Session');
const Invitation = require('../models/Invitation');
const Membership = require('../models/Membership');
const ActivityLog = require('../models/ActivityLog');
const Design = require('../models/Design');
const Inventory = require('../models/Inventory');
const { getAccessibleDesignerIds } = require('../utils/access');
const { protect, authorize } = require('../middleware/authMiddleware');

const router = express.Router();

// Separate rate limiters per auth flow (disabled in test suite)
const mkLimiter = (windowMs, limit, extra = {}) => rateLimit({
    windowMs,
    limit,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    skip: () => process.env.NODE_ENV === 'test',
    message: { message: 'Too many requests. Please try again later.' },
    ...extra
});

const loginLimiter = mkLimiter(15 * 60 * 1000, 10, {
    skipSuccessfulRequests: true,
    keyGenerator: (req) => `${ipKeyGenerator(req.ip)}|${String(req.body?.email || '').toLowerCase().slice(0, 254)}`
});
const registerLimiter = mkLimiter(60 * 60 * 1000, 10);
const inviteCreateLimiter = mkLimiter(15 * 60 * 1000, 30);
const inviteValidateLimiter = mkLimiter(15 * 60 * 1000, 30);
// Per-IP cap on failed logins: stops one address from trying a password against many accounts.
const loginIpLimiter = mkLimiter(15 * 60 * 1000, 100, { skipSuccessfulRequests: true });
// Sensitive account actions (change password, delete, export), keyed per signed-in user.
const accountLimiter = mkLimiter(15 * 60 * 1000, 5, {
    keyGenerator: (req) => (req.user && req.user._id ? String(req.user._id) : ipKeyGenerator(req.ip))
});
const profileLimiter = mkLimiter(15 * 60 * 1000, 30, {
    keyGenerator: (req) => (req.user && req.user._id ? String(req.user._id) : ipKeyGenerator(req.ip))
});

// A real bcrypt hash, so unknown-email logins take as long as known-email logins.
const DUMMY_HASH = bcrypt.hashSync('timing-equaliser-not-a-real-password', 12);

// Returns '' (no phone), a cleaned string, or null when the value is not a plausible phone number.
function normalizePhone(value) {
    if (value === undefined || value === null) return '';
    if (typeof value !== 'string') return null;
    const v = value.trim();
    if (v === '') return '';
    if (!/^[+()\-\s.0-9]{6,25}$/.test(v)) return null;
    if ((v.match(/\d/g) || []).length < 6) return null;
    return v;
}

async function listLinkedDesigners(user) {
    const ids = await getAccessibleDesignerIds(user);
    if (!ids.length) return [];
    const rows = await User.find({ _id: { $in: ids } }).select('name').lean();
    return rows.map((r) => ({ id: r._id, name: r.name }));
}

// The user object returned by login, register, /me and profile updates.
async function buildUserPayload(user) {
    const payload = {
        id: user._id,
        name: user.name,
        email: user.email,
        phone: user.phone || '',
        role: user.role,
        assignedDesignerId: user.assignedDesignerId
    };
    if (user.role === 'inventory') payload.designers = await listLinkedDesigners(user);
    return payload;
}

// Helper to generate random raw session token and SHA-256 hash
function generateSessionToken() {
    const rawToken = crypto.randomBytes(32).toString('hex');
    const tokenHash = crypto.createHash('sha256').update(rawToken).digest('hex');
    return { rawToken, tokenHash };
}

// POST /api/auth/invitations - Designer creates an invitation code for an inventory user
router.post('/invitations', inviteCreateLimiter, protect, authorize('designer'), async (req, res) => {
    try {
        const { invitedEmail } = req.body;
        const normalizedInvitedEmail = invitedEmail ? invitedEmail.toLowerCase().trim() : null;

        // Generate high-entropy invite code (8 bytes = 16 hex chars e.g. INV-A1B2C3D4E5F60718)
        const code = `INV-${crypto.randomBytes(8).toString('hex').toUpperCase()}`;
        const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000); // 7 days

        const invitation = await Invitation.create({
            code,
            designerId: req.user._id,
            invitedEmail: normalizedInvitedEmail,
            expiresAt
        });

        res.status(201).json({
            message: 'Invitation code created successfully',
            code: invitation.code,
            invitedEmail: invitation.invitedEmail,
            expiresAt: invitation.expiresAt
        });
    } catch (error) {
        console.error("CREATE INVITATION ERROR:", error.message || error);
        res.status(500).json({ message: 'Failed to create invitation code' });
    }
});

// GET /api/auth/invitations - Designer lists their generated invitations
router.get('/invitations', protect, authorize('designer'), async (req, res) => {
    try {
        const invitations = await Invitation.find({ designerId: req.user._id })
            .populate('usedBy', 'name email')
            .sort({ createdAt: -1 });
        res.json(invitations);
    } catch (error) {
        console.error("LIST INVITATIONS ERROR:", error.message || error);
        res.status(500).json({ message: 'Failed to fetch invitations' });
    }
});

// GET /api/auth/invitations/validate - Public validation of an invitation code before registration
router.get('/invitations/validate', inviteValidateLimiter, async (req, res) => {
    try {
        const { code } = req.query;
        if (!code || typeof code !== 'string' || !code.trim()) {
            return res.status(400).json({ message: 'Invitation code is required' });
        }

        const invitation = await Invitation.findOne({ code: code.trim().toUpperCase() })
            .populate('designerId', 'name');

        if (!invitation) {
            return res.status(404).json({ message: 'Invitation code not found' });
        }

        if (invitation.isUsed) {
            return res.status(400).json({ message: 'This invitation code has already been used' });
        }

        if (new Date(invitation.expiresAt).getTime() <= Date.now()) {
            return res.status(400).json({ message: 'This invitation code has expired' });
        }

        res.json({
            valid: true,
            designerName: invitation.designerId?.name || 'Designer',
            invitedEmail: invitation.invitedEmail || null
        });
    } catch (error) {
        console.error("VALIDATE INVITATION ERROR:", error.message || error);
        res.status(500).json({ message: 'Error validating invitation code' });
    }
});

// POST /api/auth/register
router.post('/register', registerLimiter, async (req, res) => {
    const { name, email, password, role = 'designer', inviteCode, phone } = req.body;
    try {
        if (!name || typeof name !== 'string' || !name.trim()) {
            return res.status(400).json({ message: 'Name is required' });
        }
        if (name.trim().length > 70) {
            return res.status(400).json({ message: 'Name cannot exceed 70 characters' });
        }

        const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
        if (!email || typeof email !== 'string' || !emailRegex.test(email.trim())) {
            return res.status(400).json({ message: 'A valid email address is required' });
        }

        const cleanPhone = normalizePhone(phone);
        if (cleanPhone === null) {
            return res.status(400).json({ message: 'Phone number looks invalid. Use digits, spaces, + ( ) - only.' });
        }

        if (!password || typeof password !== 'string' || password.length < 8) {
            return res.status(400).json({ message: 'Password must be at least 8 characters long' });
        }
        if (Buffer.byteLength(password, 'utf8') > 72) {
            return res.status(400).json({ message: 'Password must be 72 bytes or fewer' });
        }

        const passwordHash = await bcrypt.hash(password, 12);

        const normalizedEmail = email.toLowerCase().trim();
        const validRoles = ['designer', 'inventory'];
        if (!validRoles.includes(role)) {
            return res.status(400).json({ message: 'Invalid user role' });
        }

        const userExists = await User.findOne({ email: normalizedEmail });
        if (userExists) {
            return res.status(409).json({ message: 'User with this email already exists' });
        }

        let assignedDesigner = null;
        let assignedDesignerName = '';
        let claimedInvitation = null;

        if (role === 'inventory') {
            if (!inviteCode || typeof inviteCode !== 'string' || !inviteCode.trim()) {
                return res.status(400).json({ 
                    message: 'An invitation code from an authorized designer is required to register an inventory account' 
                });
            }

            const cleanCode = inviteCode.trim().toUpperCase();
            const existingInvite = await Invitation.findOne({ code: cleanCode });

            if (!existingInvite) {
                return res.status(400).json({ message: 'Invalid invitation code' });
            }

            if (existingInvite.isUsed) {
                return res.status(400).json({ message: 'This invitation code has already been used' });
            }

            if (new Date(existingInvite.expiresAt).getTime() <= Date.now()) {
                return res.status(400).json({ message: 'This invitation code has expired' });
            }

            if (existingInvite.invitedEmail && existingInvite.invitedEmail !== normalizedEmail) {
                return res.status(400).json({ 
                    message: 'This invitation code was issued for a different email address' 
                });
            }

            // Verify designer account still exists
            const designerUser = await User.findOne({ _id: existingInvite.designerId, role: 'designer' });
            if (!designerUser) {
                return res.status(400).json({ message: 'Inviting designer account is no longer active' });
            }

            assignedDesigner = designerUser._id;
            assignedDesignerName = designerUser.name;

            // Atomically claim the invitation to guarantee single-use under concurrent requests
            claimedInvitation = await Invitation.findOneAndUpdate(
                {
                    _id: existingInvite._id,
                    isUsed: false,
                    expiresAt: { $gt: new Date() }
                },
                {
                    $set: {
                        isUsed: true,
                        usedAt: new Date()
                    }
                },
                { returnDocument: 'after' }
            );

            if (!claimedInvitation) {
                return res.status(400).json({ message: 'This invitation code has already been used or redeemed by another request' });
            }
        }

        // Coordinate registration and invitation finalization with MongoDB transaction where supported,
        // and deliberate compensating rollback where transactions are unsupported or on failure
        let session = null;
        let useTransaction = false;

        try {
            const topology = mongoose.connection?.client?.topology;
            const topType = topology?.description?.type;
            if (topType === 'ReplicaSetWithPrimary' || topType === 'Sharded') {
                session = await mongoose.startSession();
                session.startTransaction();
                useTransaction = true;
            }
        } catch (_) {
            session = null;
            useTransaction = false;
        }

        let user = null;
        try {
            const sessionOpt = useTransaction ? { session } : {};
            const createdUsers = await User.create([{
                name: name.trim(),
                email: normalizedEmail,
                passwordHash,
                role,
                phone: cleanPhone,
                assignedDesignerId: assignedDesigner
            }], sessionOpt);
            user = createdUsers[0];

            if (claimedInvitation) {
                await Invitation.updateOne(
                    { _id: claimedInvitation._id },
                    { $set: { usedBy: user._id } },
                    sessionOpt
                );
                await Membership.create([{
                    designerId: assignedDesigner,
                    managerId: user._id,
                    invitationId: claimedInvitation._id,
                    status: 'active'
                }], sessionOpt);
            }

            if (useTransaction && session) {
                await session.commitTransaction();
            }
        } catch (createErr) {
            if (useTransaction && session && session.inTransaction()) {
                try {
                    await session.abortTransaction();
                } catch (_) {}
            }
            // Compensating rollback: delete user if created, restore claimed invitation
            if (user && user._id) {
                await Membership.deleteMany({ managerId: user._id }).catch(() => {});
                await User.deleteOne({ _id: user._id }).catch(() => {});
            }
            if (claimedInvitation && claimedInvitation._id) {
                await Invitation.updateOne(
                    { _id: claimedInvitation._id },
                    { $set: { isUsed: false, usedBy: null, usedAt: null } }
                ).catch(() => {});
            }
            throw createErr;
        } finally {
            if (session) {
                session.endSession();
            }
        }

        // Generate session token and store tokenHash in sessions collection
        const { rawToken, tokenHash } = generateSessionToken();
        const expiresAt = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000); // 30 days TTL

        await Session.create({
            userId: user._id,
            tokenHash,
            expiresAt,
            userAgent: req.headers['user-agent'] || '',
            ipAddress: req.ip || ''
        });

        const registeredUser = await buildUserPayload(user);
        res.status(201).json({
            token: rawToken,
            user: registeredUser
        });
    } catch (error) {
        console.error("REGISTER ERROR:", error.message || error);
        if (error.code === 11000 || (error.name === 'MongoServerError' && error.code === 11000)) {
            return res.status(409).json({ message: 'User with this email already exists' });
        }
        res.status(500).json({ message: 'Registration failed due to a server error' });
    }
});

// POST /api/auth/login
router.post('/login', loginIpLimiter, loginLimiter, async (req, res) => {
    const { email, password, expectedRole } = req.body;
    try {
        const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
        if (!email || typeof email !== 'string' || !emailRegex.test(email.trim()) || !password || typeof password !== 'string' || password.length < 8) {
            return res.status(400).json({ message: 'Please provide a valid email and password (minimum 8 characters)' });
        }

        const normalizedEmail = email.toLowerCase().trim();
        const user = await User.findOne({ email: normalizedEmail });
        if (!user) {
            await bcrypt.compare(password, DUMMY_HASH);
            return res.status(400).json({ message: 'Invalid credentials' });
        }

        const isMatch = await user.matchPassword(password);
        if (!isMatch) return res.status(400).json({ message: 'Invalid credentials' });

        if (expectedRole && user.role !== expectedRole) {
            return res.status(403).json({
                message: `Access denied. Account role is '${user.role}', not '${expectedRole}'.`
            });
        }

        // Generate new session token & tokenHash in MongoDB
        const { rawToken, tokenHash } = generateSessionToken();
        const expiresAt = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000);

        await Session.create({
            userId: user._id,
            tokenHash,
            expiresAt,
            userAgent: req.headers['user-agent'] || '',
            ipAddress: req.ip || ''
        });

        res.json({
            token: rawToken,
            user: await buildUserPayload(user)
        });
    } catch (error) {
        console.error("LOGIN ERROR:", error.message || error);
        res.status(500).json({ message: 'Server error' });
    }
});

// GET /api/auth/me - Retrieves current user through MongoDB session
router.get('/me', protect, async (req, res) => {
    try {
        res.json(await buildUserPayload(req.user));
    } catch (error) {
        console.error('ME ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to load profile' });
    }
});

// POST /api/auth/logout - Deletes session document from MongoDB sessions collection
router.post('/logout', async (req, res) => {
    try {
        const authorization = req.headers.authorization || '';
        const [scheme, token] = authorization.trim().split(/\s+/);

        if (scheme?.toLowerCase() === 'bearer' && token) {
            const tokenHash = crypto.createHash('sha256').update(token.trim()).digest('hex');
            await Session.deleteOne({ tokenHash });
        }

        res.json({ message: 'Logged out successfully' });
    } catch (error) {
        res.status(500).json({ message: 'Logout error' });
    }
});

// POST /api/auth/change-password - Changes password and revokes other sessions
router.post('/change-password', protect, accountLimiter, async (req, res) => {
    const { currentPassword, newPassword } = req.body;
    try {
        if (!currentPassword || typeof currentPassword !== 'string') {
            return res.status(400).json({ message: 'Current password is required' });
        }
        if (!newPassword || typeof newPassword !== 'string' || newPassword.length < 8) {
            return res.status(400).json({ message: 'New password must be at least 8 characters long' });
        }
        if (Buffer.byteLength(newPassword, 'utf8') > 72) {
            return res.status(400).json({ message: 'Password must be 72 bytes or fewer' });
        }

        const user = await User.findById(req.user._id);
        if (!user || !(await user.matchPassword(currentPassword))) {
            return res.status(400).json({ message: 'Current password is incorrect' });
        }

        user.passwordHash = await bcrypt.hash(newPassword, 12);
        await user.save();

        await Session.deleteMany({
            userId: req.user._id,
            _id: { $ne: req.session._id }
        });

        res.json({ message: 'Password updated and other sessions signed out' });
    } catch (error) {
        console.error('CHANGE PASSWORD ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to change password' });
    }
});

// GET /api/auth/me/export - Export the signed-in user's own data
router.get('/me/export', protect, accountLimiter, async (req, res) => {
    try {
        const out = {
            exportedAt: new Date().toISOString(),
            user: {
                id: req.user._id,
                name: req.user.name,
                email: req.user.email,
                phone: req.user.phone || '',
                role: req.user.role,
                createdAt: req.user.createdAt
            }
        };

        if (req.user.role === 'designer') {
            const [designs, inventory, memberships, activity] = await Promise.all([
                Design.find({ designerId: req.user._id }).lean(),
                Inventory.find({ designerId: req.user._id }).lean(),
                Membership.find({ designerId: req.user._id }).lean(),
                ActivityLog.find({ designerId: req.user._id }).sort({ _id: -1 }).limit(2000).lean()
            ]);
            const managerRows = await User.find({ _id: { $in: memberships.map((m) => m.managerId) } })
                .select('name email phone').lean();
            const byId = new Map(managerRows.map((u) => [String(u._id), u]));
            out.designs = designs;
            out.inventory = inventory;
            out.inventoryManagers = memberships.map((m) => ({
                status: m.status,
                linkedAt: m.linkedAt,
                name: byId.get(String(m.managerId))?.name || null,
                email: byId.get(String(m.managerId))?.email || null,
                phone: byId.get(String(m.managerId))?.phone || null
            }));
            out.managerActivity = activity;
        } else {
            out.designers = await listLinkedDesigners(req.user);
            out.actionsPerformed = await ActivityLog.find({ actorId: req.user._id })
                .sort({ _id: -1 }).limit(2000).lean();
        }

        res.json(out);
    } catch (error) {
        console.error('EXPORT ACCOUNT ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to export account data' });
    }
});

// DELETE /api/auth/me - Permanently delete the account (password required)
router.delete('/me', protect, accountLimiter, async (req, res) => {
    try {
        const { currentPassword } = req.body || {};
        const fresh = await User.findById(req.user._id);
        if (typeof currentPassword !== 'string' || !fresh || !(await fresh.matchPassword(currentPassword))) {
            return res.status(400).json({ message: 'Password confirmation is required to delete your account' });
        }

        if (req.user.role === 'designer') {
            // Managers keep their own accounts (they may work for other designers); only the links go.
            await Promise.all([
                Design.deleteMany({ designerId: req.user._id }),
                Inventory.deleteMany({ designerId: req.user._id }),
                Invitation.deleteMany({ designerId: req.user._id }),
                Membership.deleteMany({ designerId: req.user._id }),
                ActivityLog.deleteMany({ designerId: req.user._id })
            ]);
        } else {
            await Promise.all([
                Membership.deleteMany({ managerId: req.user._id }),
                // Designers keep their history, without the deleted person's identity.
                ActivityLog.updateMany({ actorId: req.user._id }, { $set: { actorId: null, actorName: 'Deleted account' } }),
                Invitation.updateMany({ usedBy: req.user._id }, { $unset: { usedBy: 1 } })
            ]);
        }

        await Session.deleteMany({ userId: req.user._id });
        await User.deleteOne({ _id: req.user._id });

        res.json({ message: 'Account deleted successfully' });
    } catch (error) {
        console.error('DELETE ACCOUNT ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to delete account' });
    }
});

// PUT /api/auth/profile - Update display name and contact phone
router.put('/profile', protect, profileLimiter, async (req, res) => {
    try {
        const { name, phone } = req.body || {};
        const update = {};

        if (name !== undefined) {
            if (typeof name !== 'string' || !name.trim()) {
                return res.status(400).json({ message: 'Name cannot be empty' });
            }
            if (name.trim().length > 70) {
                return res.status(400).json({ message: 'Name cannot exceed 70 characters' });
            }
            update.name = name.trim();
        }
        if (phone !== undefined) {
            const cleanPhone = normalizePhone(phone);
            if (cleanPhone === null) {
                return res.status(400).json({ message: 'Phone number looks invalid. Use digits, spaces, + ( ) - only.' });
            }
            update.phone = cleanPhone;
        }
        if (!Object.keys(update).length) {
            return res.status(400).json({ message: 'Nothing to update' });
        }

        const user = await User.findByIdAndUpdate(
            req.user._id,
            { $set: update },
            { returnDocument: 'after' }
        );
        res.json(await buildUserPayload(user));   // the payload never includes the password hash
    } catch (error) {
        console.error('PROFILE UPDATE ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to update profile' });
    }
});

// POST /api/auth/invitations/accept - An existing inventory manager joins another designer
router.post('/invitations/accept', inviteValidateLimiter, protect, authorize('inventory'), async (req, res) => {
    try {
        const code = typeof req.body?.code === 'string' ? req.body.code.trim().toUpperCase() : '';
        if (!code) {
            return res.status(400).json({ message: 'Invitation code is required' });
        }

        const invite = await Invitation.findOne({ code });
        if (!invite) return res.status(400).json({ message: 'Invalid invitation code' });
        if (invite.isUsed) return res.status(400).json({ message: 'This invitation code has already been used' });
        if (new Date(invite.expiresAt).getTime() <= Date.now()) {
            return res.status(400).json({ message: 'This invitation code has expired' });
        }
        if (invite.invitedEmail && invite.invitedEmail !== req.user.email) {
            return res.status(400).json({ message: 'This invitation code was issued for a different email address' });
        }

        const designer = await User.findOne({ _id: invite.designerId, role: 'designer' }).select('name');
        if (!designer) return res.status(400).json({ message: 'Inviting designer account is no longer active' });

        const existing = await Membership.findOne({ designerId: designer._id, managerId: req.user._id });
        if (existing && existing.status === 'active') {
            return res.status(409).json({ message: 'You already manage inventory for ' + designer.name });
        }

        const claimed = await Invitation.findOneAndUpdate(
            { _id: invite._id, isUsed: false, expiresAt: { $gt: new Date() } },
            { $set: { isUsed: true, usedAt: new Date(), usedBy: req.user._id } },
            { returnDocument: 'after' }
        );
        if (!claimed) {
            return res.status(400).json({ message: 'This invitation code has already been used or redeemed by another request' });
        }

        try {
            if (existing) {
                existing.status = 'active';
                existing.revokedAt = undefined;
                existing.linkedAt = new Date();
                existing.invitationId = claimed._id;
                await existing.save();
            } else {
                await Membership.create({
                    designerId: designer._id,
                    managerId: req.user._id,
                    invitationId: claimed._id,
                    status: 'active'
                });
            }
        } catch (linkErr) {
            await Invitation.updateOne(
                { _id: claimed._id },
                { $set: { isUsed: false }, $unset: { usedBy: 1, usedAt: 1 } }
            ).catch(() => {});
            throw linkErr;
        }

        res.status(201).json({
            message: 'You can now manage inventory for ' + designer.name,
            designer: { id: designer._id, name: designer.name },
            designers: await listLinkedDesigners(req.user)
        });
    } catch (error) {
        console.error('ACCEPT INVITATION ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to accept invitation' });
    }
});

// GET /api/auth/my-designers - Designers an inventory manager currently works for
router.get('/my-designers', protect, authorize('inventory'), async (req, res) => {
    try {
        res.json(await listLinkedDesigners(req.user));
    } catch (error) {
        console.error('MY DESIGNERS ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to load designers' });
    }
});

// GET /api/auth/managers - A designer's inventory managers with their contact details
router.get('/managers', protect, authorize('designer'), async (req, res) => {
    try {
        const memberships = await Membership.find({ designerId: req.user._id, status: 'active' })
            .sort({ linkedAt: -1 })
            .lean();
        const managerIds = memberships.map((m) => m.managerId);

        const users = await User.find({ _id: { $in: managerIds } }).select('name email phone').lean();
        // A designer has a handful of managers, so two small indexed queries each are cheaper
        // and simpler than a grouped aggregation.
        const statRows = await Promise.all(managerIds.map(async (managerId) => {
            const filter = { designerId: req.user._id, actorId: managerId };
            const [actions, last] = await Promise.all([
                ActivityLog.countDocuments(filter),
                ActivityLog.findOne(filter).sort({ _id: -1 }).select('createdAt').lean()
            ]);
            return [String(managerId), { actions, lastActivityAt: last ? last.createdAt : null }];
        }));
        const statById = new Map(statRows);
        const userById = new Map(users.map((u) => [String(u._id), u]));

        res.json(memberships
            .filter((m) => userById.has(String(m.managerId)))
            .map((m) => {
                const u = userById.get(String(m.managerId));
                const st = statById.get(String(m.managerId));
                return {
                    id: u._id,
                    name: u.name,
                    email: u.email,
                    phone: u.phone || '',
                    linkedAt: m.linkedAt,
                    actionsCount: st ? st.actions : 0,
                    lastActivityAt: st ? st.lastActivityAt : null
                };
            }));
    } catch (error) {
        console.error('LIST MANAGERS ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to load inventory managers' });
    }
});

// DELETE /api/auth/managers/:managerId - Remove a manager's access to this designer's inventory
router.delete('/managers/:managerId', protect, authorize('designer'), async (req, res) => {
    try {
        if (!mongoose.isValidObjectId(req.params.managerId)) {
            return res.status(400).json({ message: 'Invalid manager id' });
        }
        const membership = await Membership.findOneAndUpdate(
            { designerId: req.user._id, managerId: req.params.managerId, status: 'active' },
            { $set: { status: 'revoked', revokedAt: new Date() } },
            { returnDocument: 'after' }
        );
        if (!membership) return res.status(404).json({ message: 'Inventory manager not found' });
        res.json({ message: 'Access removed' });
    } catch (error) {
        console.error('REMOVE MANAGER ERROR:', error.message || error);
        res.status(500).json({ message: 'Failed to remove access' });
    }
});

module.exports = router;
