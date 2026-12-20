import argon2 from 'argon2';
import jwt from 'jsonwebtoken';
import mongoose from 'mongoose';
import { env } from '../../config/env.js';
import { AppError } from '../../config/errors.js';
import { isDuplicate } from '../../lib/infra.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { Admin, AdminSession } from '../auth/auth.models.js';

const { Schema } = mongoose;

const auditSchema = new Schema({
  admin: { type: Schema.Types.ObjectId, ref: 'Admin', required: true },
  adminEmail: { type: String, required: true }, // kept as text: readable even after the admin is removed
  action: { type: String, required: true },
  targetType: String,
  targetId: String,
  before: Schema.Types.Mixed,
  after: Schema.Types.Mixed,
  reason: String,
  ip: String,
}, { timestamps: { createdAt: true, updatedAt: false }, collection: 'audit_logs' });
auditSchema.index({ createdAt: -1 });
auditSchema.index({ targetType: 1, targetId: 1, _id: -1 });
const refuse = () => { throw new Error('audit_logs is append-only'); };
for (const op of ['updateOne', 'updateMany', 'findOneAndUpdate', 'replaceOne', 'deleteOne', 'deleteMany', 'findOneAndDelete']) auditSchema.pre(op, refuse);
export const AuditLog = mongoose.model('AuditLog', auditSchema);

export const audit = ({ admin, ip }, action, details = {}) => AuditLog.create({ admin: admin._id, adminEmail: admin.email, ip, action, ...details });

const HOURS = 8;
const DUMMY_HASH = await argon2.hash('no-such-admin');

export async function adminLogin({ email, password }, ip) {
  await rateLimit(`admin-login:${ip}`, 10, 900);
  await rateLimit(`admin-login:${email}`, 10, 900);
  const admin = await Admin.findOne({ email }).select('+passwordHash').lean();
  const valid = await argon2.verify(admin?.passwordHash ?? DUMMY_HASH, password);
  if (!valid || !admin?.active) throw new AppError('INVALID_CREDENTIALS');
  const session = await AdminSession.create({ admin: admin._id, ip, expiresAt: new Date(Date.now() + HOURS * 3600e3) });
  await Admin.updateOne({ _id: admin._id }, { lastLoginAt: new Date() });
  await audit({ admin, ip }, 'admin.login');
  const token = jwt.sign({ sid: String(session._id) }, env.JWT_ADMIN_SECRET, { subject: String(admin._id), audience: 'admin', expiresIn: `${HOURS}h` });
  return { token, expiresIn: HOURS * 3600, admin };
}

export async function createAdmin({ email, name, password, role }) {
  try {
    return (await Admin.create({ email, name, role, passwordHash: await argon2.hash(password) })).toObject();
  } catch (err) {
    if (isDuplicate(err)) throw new AppError('CONFLICT');
    throw err;
  }
}
