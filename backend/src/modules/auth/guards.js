import jwt from 'jsonwebtoken';
import { env } from '../../config/env.js';
import { AppError } from '../../config/errors.js';
import { User } from '../users/user.model.js';
import { Admin, AdminSession, Session, can } from './auth.models.js';
import { getSettings } from '../settings/settings.js';

const verify = (token, secret, audience) => {
  try {
    return jwt.verify(token ?? '', secret, { algorithms: ['HS256'], audience });
  } catch {
    throw new AppError('UNAUTHENTICATED');
  }
};

const bearer = (req) => /^Bearer (.+)$/.exec(req.get('authorization') ?? '')?.[1];

/** Throws when the account may not use the app now. An elapsed suspension passes by itself. */
export function assertUsable(user) {
  if (!user || user.status === 'deleted') throw new AppError('UNAUTHENTICATED');
  if (user.status === 'banned') throw new AppError('ACCOUNT_BANNED', { reason: user.statusReason });
  if (user.status === 'suspended' && (!user.suspendedUntil || user.suspendedUntil > new Date())) {
    throw new AppError('ACCOUNT_SUSPENDED', { reason: user.statusReason, until: user.suspendedUntil });
  }
}

/** Shared by HTTP and Socket.IO. Reads the live session and account, so revoking works at once. */
export async function authenticateUser(token) {
  const claims = verify(token, env.JWT_ACCESS_SECRET, 'user');
  const [user, session] = await Promise.all([User.findById(claims.sub).lean(), Session.findById(claims.sid).lean()]);
  if (!session || session.revokedAt) throw new AppError('SESSION_REVOKED');
  assertUsable(user);
  return { user, session, expiresAt: claims.exp * 1000 };
}

export async function requireUser(req) {
  if ((await getSettings()).app.maintenance) throw new AppError('MAINTENANCE');
  return authenticateUser(bearer(req));
}

/**
 * The team inside the app. The account must be linked to an active team member, and the password must have
 * been typed again on this phone in the last hours: an unlocked phone alone opens nothing.
 */
export async function staffOf(user, session, permission) {
  const admin = await Admin.findOne({ user: user._id, active: true }).lean();
  if (!admin) throw new AppError('FORBIDDEN');
  if (!(session.staffUntil > new Date())) throw new AppError('STAFF_LOCKED');
  if (permission && !can(admin, permission)) throw new AppError('FORBIDDEN');
  return { admin, adminSession: session };
}

/** Team members who manage every public room. Read often, so it is kept for a few seconds. */
let roomStaff = { ids: new Set(), at: 0 };
export const forgetRoomStaff = () => { roomStaff.at = 0; };
export async function managesRooms(userId) {
  if (Date.now() - roomStaff.at > 10_000) {
    const rows = await Admin.find({ active: true, user: { $ne: null } }).select('user role').lean();
    roomStaff = { ids: new Set(rows.filter((a) => can(a, 'spaces.manage')).map((a) => String(a.user))), at: Date.now() };
  }
  return roomStaff.ids.has(String(userId));
}

export async function requireAdmin(req, permission) {
  const token = bearer(req);
  let claims;
  try {
    claims = verify(token, env.JWT_ADMIN_SECRET, 'admin');
  } catch {
    // Not a dashboard token: it may be the app of a team member.
    const { user, session } = await authenticateUser(token);
    return staffOf(user, session, permission);
  }
  const [admin, session] = await Promise.all([Admin.findById(claims.sub).lean(), AdminSession.findById(claims.sid).lean()]);
  if (!admin?.active || !session || session.expiresAt < new Date()) throw new AppError('UNAUTHENTICATED');
  if (permission && !can(admin, permission)) throw new AppError('FORBIDDEN');
  return { admin, adminSession: session };
}
