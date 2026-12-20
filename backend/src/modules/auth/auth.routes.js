import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { ADMIN_ROLES, Admin, Device, Session } from './auth.models.js';
import * as auth from './auth.service.js';
import { USERNAME } from '../../lib/names.js';
import { findLink, joinedWith } from '../growth/referral.js';
import { Me, toMe } from '../users/users.dto.js';

const api = createApi('Authentication', '/api/v1/auth');
export default api;

const publicKey = z.string().regex(/^[A-Za-z0-9_-]{43}$/, 'raw Ed25519 public key, base64url');
const device = z.object({
  publicKey,
  platform: z.enum(['android', 'ios']),
  name: z.string().trim().max(80).default(''),
});
const Tokens = z.object({ accessToken: z.string(), refreshToken: z.string(), expiresIn: z.number() });
const AuthResult = z.object({ user: Me, tokens: Tokens });
const username = z.string().trim().toLowerCase().regex(USERNAME, '3 to 20 English letters, digits, dots or underscores');
const password = z.string().min(8).max(128);
const result = ({ user, tokens }) => ({ user: toMe(user), tokens });

api.route({
  method: 'post', path: '/register', auth: 'public', status: 201, limit: [30, 3600],
  summary: 'Create an account with a username and a password',
  description: 'The display name is optional and starts as the username. The app creates the Ed25519 device key by itself.',
  body: z.object({ username, password, displayName: z.string().min(1).max(400).optional(), lang: z.enum(['ar', 'en']).default('ar'), device, inviteCode: z.string().trim().max(20).optional().describe('from the invitation link of a friend') }),
  response: AuthResult,
  handler: async ({ body: { inviteCode, ...body }, ip }) => {
    const link = inviteCode ? await findLink(inviteCode) : null;
    const made = await auth.register(body, ip);
    if (link) await joinedWith(link, made.user, ip);
    return result(made);
  },
});

api.route({
  method: 'post', path: '/login', auth: 'public',
  summary: 'Sign in with a username and a password',
  body: z.object({ username: z.string().trim().toLowerCase().max(60), password: z.string().max(128), device }),
  response: AuthResult,
  handler: async ({ body, ip }) => result(await auth.passwordLogin(body, ip)),
});

api.route({
  method: 'put', path: '/password', limit: [10, 3600],
  summary: 'Change my password; signs every other phone out',
  description: '`current` is needed unless the account has no password yet.',
  body: z.object({ current: z.string().max(128).optional(), password }),
  response: Me,
  handler: async ({ user, session, body }) => toMe(await auth.changePassword(user, session, body)),
});

api.route({
  method: 'post', path: '/device/challenge', auth: 'public', limit: [30, 60],
  summary: 'Get a one-time challenge for a device key',
  body: z.object({ publicKey }),
  response: z.object({ challenge: z.string(), message: z.string() }),
  handler: ({ body }) => auth.createChallenge(body.publicKey),
});

api.route({
  method: 'post', path: '/device/login', auth: 'public', limit: [30, 60],
  summary: 'Sign in by signing the challenge message with the device key',
  body: z.object({ publicKey, signature: z.string().max(200) }),
  response: AuthResult,
  handler: async ({ body, ip }) => result(await auth.deviceLogin(body, ip)),
});

api.route({
  method: 'post', path: '/refresh', auth: 'public', limit: [60, 60],
  summary: 'Rotate the refresh token',
  description: 'Replaying an older refresh token ends the whole session.',
  body: z.object({ refreshToken: z.string().max(2000) }),
  response: Tokens,
  handler: ({ body }) => auth.refresh(body.refreshToken),
});

api.route({
  method: 'post', path: '/recover', auth: 'public',
  summary: 'Set a new password with the recovery code',
  description: '`account` is the username or the 9 digit account number. Signs every other phone out.',
  body: z.object({ account: z.string().trim().toLowerCase().regex(/^[a-z0-9._]{3,20}$/), password, recoveryCode: z.string().min(20).max(40), device }),
  response: AuthResult,
  handler: async ({ body, ip }) => result(await auth.recover(body, ip)),
});

api.route({
  method: 'post', path: '/recovery-code', limit: [5, 3600],
  summary: 'Create (or replace) the recovery code; shown once',
  response: z.object({ publicId: z.string(), recoveryCode: z.string() }),
  handler: ({ user }) => auth.createRecoveryCode(user),
});

api.route({
  method: 'post', path: '/logout',
  summary: 'Sign out of this phone',
  response: ok,
  handler: async ({ user, session }) => {
    await auth.logout(user, session);
    return OK;
  },
});

const DeviceDto = z.object({
  id: z.string(), name: z.string(), platform: z.string(), current: z.boolean(),
  lastUsedAt: z.string(), createdAt: z.string(), activeSessions: z.number(),
});

api.route({
  method: 'get', path: '/devices', summary: 'List trusted devices',
  response: z.array(DeviceDto),
  handler: async ({ user, session }) => {
    const [devices, sessions] = await Promise.all([
      Device.find({ user: user._id, revokedAt: null }).sort({ lastUsedAt: -1 }).lean(),
      Session.find({ user: user._id, revokedAt: null, expiresAt: { $gt: new Date() } }).select('device').lean(),
    ]);
    return devices.map((d) => ({
      id: d._id, name: d.name, platform: d.platform, lastUsedAt: d.lastUsedAt, createdAt: d.createdAt,
      current: d._id.equals(session.device),
      activeSessions: sessions.filter((s) => s.device.equals(d._id)).length,
    }));
  },
});

api.route({
  method: 'delete', path: '/devices/:id', summary: 'Stop trusting a device and end its sessions',
  params: z.object({ id }), response: ok,
  handler: async ({ user, session, params }) => {
    // Removing the only key with no recovery code would lock the owner out for good.
    if (session.device.equals(params.id)) throw new AppError('CANNOT_TARGET_SELF');
    await auth.revokeDevice(user._id, params.id);
    return OK;
  },
});

api.route({
  method: 'post', path: '/sessions/revoke-others', summary: 'End every other session',
  response: z.object({ revoked: z.number() }),
  handler: async ({ user, session }) => ({ revoked: await auth.revokeAllSessions(user._id, 'user', session._id) }),
});

api.route({
  method: 'put', path: '/push-token', summary: 'Save this device FCM token (null to remove)',
  body: z.object({ token: z.string().min(10).max(4096).nullable() }), response: ok,
  handler: async ({ session, body }) => {
    // One phone may switch accounts: the token belongs to the latest one only.
    if (body.token) await Device.updateMany({ pushToken: body.token, _id: { $ne: session.device } }, { pushToken: null });
    await Device.updateOne({ _id: session.device }, { pushToken: body.token });
    return OK;
  },
});

const Team = z.object({ role: z.string(), name: z.string(), can: z.array(z.string()), openUntil: z.string().nullable() });
const teamOf = async (user, session) => {
  const admin = await Admin.findOne({ user: user._id, active: true }).lean();
  return admin && { role: admin.role, name: admin.name, can: ADMIN_ROLES[admin.role], openUntil: session.staffUntil > new Date() ? session.staffUntil : null };
};
api.route({ method: 'get', path: '/staff', summary: 'My place in the team, or null', response: Team.nullable(), handler: ({ user, session }) => teamOf(user, session) });
api.route({
  method: 'post', path: '/staff', summary: 'Open the team tools on this phone for 12 hours', limit: [10, 900], body: z.object({ password: z.string().max(128) }), response: Team,
  description: 'After this, the `/admin` endpoints accept the access token of this phone, with the permissions of the linked team member.',
  handler: async ({ user, session, body }) => {
    const team = await teamOf(user, session);
    if (!team) throw new AppError('FORBIDDEN');
    await auth.checkPassword(user, body.password);
    const staffUntil = new Date(Date.now() + 12 * 36e5);
    await Session.updateOne({ _id: session._id }, { staffUntil });
    return { ...team, openUntil: staffUntil };
  },
});
api.route({ method: 'delete', path: '/staff', summary: 'Close the team tools on this phone', response: ok, handler: async ({ session }) => { await Session.updateOne({ _id: session._id }, { staffUntil: null }); return OK; } });
