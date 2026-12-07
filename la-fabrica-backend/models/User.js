const mongoose = require('mongoose');

const userSchema = new mongoose.Schema({
    name: { type: String, required: true },
    email: { type: String, required: true, unique: true, lowercase: true, trim: true },
    passwordHash: { type: String, required: true },
    role: { type: String, enum: ['designer', 'inventory'], required: true, default: 'designer' },
    // Contact details an inventory manager shares with the designers they work for (optional).
    phone: { type: String, trim: true, maxlength: 30, default: '' },
    // Legacy: the first designer an inventory manager joined. Access is now decided by the Membership collection.
    assignedDesignerId: { type: mongoose.Schema.Types.ObjectId, ref: 'User' },
    // Designers: when they last opened the manager-activity feed (drives the unread badge).
    activitySeenAt: { type: Date }
}, { timestamps: true });

userSchema.methods.matchPassword = async function(enteredPassword) {
    const bcrypt = require('bcryptjs');
    return await bcrypt.compare(enteredPassword, this.passwordHash);
};

module.exports = mongoose.model('User', userSchema, 'users');