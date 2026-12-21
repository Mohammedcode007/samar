import mongoose from 'mongoose';

const { Schema } = mongoose;
const ref = (name) => ({ type: Schema.Types.ObjectId, ref: name, required: true });

const deviceSchema = new Schema({
  user: { ...ref('User'), index: true },
  publicKey: { type: String, required: true }, // Ed25519; the private key never leaves the phone
  name: { type: String, default: '' },
  platform: { type: String, enum: ['android', 'ios'], required: true },
  pushToken: { type: String, default: null },
  revokedAt: { type: Date, default: null },
  lastUsedAt: { type: Date, default: Date.now },
}, { timestamps: true, collection: 'user_devices' });
deviceSchema.index({ publicKey: 1 }, { unique: true });
deviceSchema.index({ pushToken: 1 }, { unique: true, partialFilterExpression: { pushToken: { $type: 'string' } } });
export const Device = mongoose.model('Device', deviceSchema);

const sessionSchema = new Schema({
  user: { ...ref('User'), index: true },
  device: { ...ref('Device'), index: true },
  version: { type: Number, default: 1 }, // grows on every refresh; an older number means reuse
  rotatedAt: { type: Date, default: Date.now },
  ip: String,
  revokedAt: { type: Date, default: null },
  revokedReason: { type: String, default: null },
  staffUntil: { type: Date, default: null }, // team tools are open on this phone until then
  expiresAt: { type: Date, required: true },
}, { timestamps: true, collection: 'user_sessions' });
sessionSchema.index({ expiresAt: 1 }, { expireAfterSeconds: 0 });
export const Session = mongoose.model('Session', sessionSchema);

export const ADMIN_ROLES = {
  superadmin: ['*'],
  admin: ['broadcast.send', 'catalog.read', 'catalog.write', 'spaces.read', 'spaces.manage', 'content.moderate', 'badges.assign', 'subscriptions.manage', 'wallet.read', 'support.read', 'support.manage', 'stats.read', 'users.read', 'users.moderate', 'users.verify', 'users.password', 'reports.read', 'reports.resolve', 'settings.read', 'settings.write', 'audit.read'],
  moderator: ['spaces.read', 'spaces.manage', 'content.moderate', 'stats.read', 'users.read', 'users.moderate', 'reports.read', 'reports.resolve'],
  support: ['support.read', 'users.read', 'reports.read'],
  finance: ['wallet.read', 'wallet.adjust', 'catalog.read', 'subscriptions.manage', 'stats.read', 'users.read'],
};
export const can = (admin, permission) => {
  const granted = ADMIN_ROLES[admin.role] ?? [];
  return granted.includes('*') || granted.includes(permission);
};

const adminSchema = new Schema({
  email: { type: String, required: true, unique: true, lowercase: true, trim: true },
  name: { type: String, required: true },
  passwordHash: { type: String, required: true, select: false },
  role: { type: String, enum: Object.keys(ADMIN_ROLES), required: true },
  active: { type: Boolean, default: true },
  user: { type: Schema.Types.ObjectId, ref: 'User', default: null }, // the same person's account in the app
  lastLoginAt: Date,
}, { timestamps: true, collection: 'admins' });
adminSchema.index({ user: 1 }, { unique: true, partialFilterExpression: { user: { $type: 'objectId' } } });
export const Admin = mongoose.model('Admin', adminSchema);

const adminSessionSchema = new Schema({
  admin: { ...ref('Admin'), index: true },
  ip: String,
  expiresAt: { type: Date, required: true },
}, { timestamps: true, collection: 'admin_sessions' });
adminSessionSchema.index({ expiresAt: 1 }, { expireAfterSeconds: 0 });
export const AdminSession = mongoose.model('AdminSession', adminSessionSchema);
