import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { USERNAME, escapeRegex, foldText, nameKey, parseDisplayName } from '../../lib/names.js';
import { disconnectUser, emitToUser } from '../../lib/bus.js';
import { countOnline, onlineSet } from '../../realtime/presence.js';
import { ADMIN_ROLES, Admin, AdminSession, Device, Session, can } from '../auth/auth.models.js';
import { assertUsername, resetPassword, revokeAllSessions, revokeDevice } from '../auth/auth.service.js';
import { NetworkBan } from '../auth/bans.js';
import { FEATURES, activeLimits } from '../auth/limits.js';
import { Limit } from '../users/users.dto.js';
import { User } from '../users/user.model.js';
import { Friendship } from '../social/relations.js';
import { Conversation, Message } from '../chats/chat.models.js';
import { REASONS, Report } from '../reports/reports.js';
import { getSettings, settingsPatch, settingsSchema, updateSettings } from '../settings/settings.js';
import { claimNames, releaseNames } from '../users/nameClaims.js';
import { AuditLog, adminLogin, audit, createAdmin } from './admin.service.js';

const api = createApi('Administration', '/api/v1/admin');
export default api;
const byId = z.object({ id });
const reason = z.string().trim().min(3).max(500);

// ---------- Session ----------
const AdminDto = z.object({ id: z.string(), email: z.string(), name: z.string(), role: z.string(), active: z.boolean(), permissions: z.array(z.string()), lastLoginAt: z.string().nullable() });
const toAdmin = (a) => ({ id: a._id, email: a.email, name: a.name, role: a.role, active: a.active, permissions: ADMIN_ROLES[a.role], lastLoginAt: a.lastLoginAt ?? null });

api.route({
  method: 'post', path: '/login', auth: 'public', summary: 'Admin sign in (8 hour session)',
  body: z.object({ email: z.string().trim().toLowerCase().max(200), password: z.string().max(200) }),
  response: z.object({ token: z.string(), expiresIn: z.number(), admin: AdminDto }),
  handler: async ({ body, ip }) => {
    const { admin, ...rest } = await adminLogin(body, ip);
    return { ...rest, admin: toAdmin(admin) };
  },
});
api.route({ method: 'get', path: '/me', auth: 'admin', summary: 'Current admin', response: AdminDto, handler: ({ admin }) => toAdmin(admin) });
api.route({
  method: 'post', path: '/logout', auth: 'admin', summary: 'End this admin session', response: ok,
  handler: async ({ adminSession }) => {
    await AdminSession.deleteOne({ _id: adminSession._id });
    return OK;
  },
});

// ---------- Overview ----------
const Series = z.array(z.object({ date: z.string(), users: z.number(), messages: z.number() }));
api.route({
  method: 'get', path: '/stats', auth: 'admin', permission: 'stats.read', summary: 'Platform totals and daily series',
  query: z.object({ days: z.coerce.number().int().min(7).max(90).default(30) }),
  response: z.object({
    totals: z.object({ users: z.number(), online: z.number(), activeToday: z.number(), activeMonth: z.number(), privateMessages: z.number(), conversations: z.number(), friendships: z.number(), openReports: z.number(), banned: z.number() }),
    series: Series,
  }),
  handler: async ({ query }) => {
    const ago = (days) => new Date(Date.now() - days * 864e5);
    const tz = 'Africa/Cairo';
    const perDay = (Model, extra = {}) => Model.aggregate([
      { $match: { createdAt: { $gte: ago(query.days) }, ...extra } },
      { $group: { _id: { $dateToString: { date: '$createdAt', format: '%Y-%m-%d', timezone: tz } }, n: { $sum: 1 } } },
    ]);
    const [users, online, activeToday, activeMonth, privateMessages, conversations, friendships, openReports, banned, u, m] = await Promise.all([
      User.countDocuments({ status: { $ne: 'deleted' } }), countOnline(),
      User.countDocuments({ lastSeenAt: { $gte: ago(1) }, status: 'active' }), User.countDocuments({ lastSeenAt: { $gte: ago(30) }, status: 'active' }),
      Message.countDocuments({ type: { $ne: 'system' } }), Conversation.countDocuments({ lastSeq: { $gt: 0 } }),
      Friendship.countDocuments({ status: 'accepted' }), Report.countDocuments({ status: 'open' }), User.countDocuments({ status: 'banned' }),
      perDay(User), perDay(Message, { type: { $ne: 'system' } }),
    ]);
    const day = new Intl.DateTimeFormat('en-CA', { timeZone: tz });
    const find = (rows, d) => rows.find((r) => r._id === d)?.n ?? 0;
    const series = Array.from({ length: query.days }, (_, i) => {
      const date = day.format(ago(query.days - 1 - i));
      return { date, users: find(u, date), messages: find(m, date) };
    });
    return { totals: { users, online, activeToday, activeMonth, privateMessages, conversations, friendships, openReports, banned }, series };
  },
});

// ---------- Users ----------
const AdminUser = z.object({
  id: z.string(), publicId: z.string(), username: z.string(), displayName: z.string(), avatarUrl: z.string().nullable(), bio: z.string(),
  country: z.string().nullable(), verified: z.boolean(), status: z.string(), suspendedUntil: z.string().nullable(), statusReason: z.string().nullable(),
  messagingRestrictedUntil: z.string().nullable(), limits: z.array(Limit), online: z.boolean(), lastSeenAt: z.string().nullable(), createdAt: z.string(),
});
async function toAdminUsers(rows) {
  const online = await onlineSet(rows.map((u) => u._id));
  return rows.map((u) => ({
    id: u._id, publicId: u.publicId, username: u.username, displayName: u.displayName, avatarUrl: u.avatarUrl, bio: u.bio, country: u.country,
    verified: u.verified, status: u.status === 'suspended' && u.suspendedUntil && u.suspendedUntil <= new Date() ? 'active' : u.status,
    suspendedUntil: u.suspendedUntil, statusReason: u.statusReason, messagingRestrictedUntil: u.messagingRestrictedUntil, limits: activeLimits(u),
    online: online.has(String(u._id)), lastSeenAt: u.lastSeenAt, createdAt: u.createdAt,
  }));
}

api.route({
  method: 'get', path: '/users', auth: 'admin', permission: 'users.read', summary: 'Search users',
  query: pageQuery(100).extend({ q: z.string().trim().max(60).optional(), status: z.enum(['active', 'suspended', 'banned', 'deleted']).optional() }),
  response: page(AdminUser),
  handler: async ({ query }) => {
    const and = [cursorFilter(query.cursor, '_id')];
    if (query.status) and.push({ status: query.status });
    if (query.q) {
      const key = nameKey(query.q);
      and.push({ $or: [{ publicId: query.q }, { username: { $regex: `^${escapeRegex(foldText(query.q).replace(/^@/, ''))}` } }, ...(key ? [{ nameKey: { $regex: escapeRegex(key) } }] : [])] });
    }
    const rows = await User.find({ $and: and }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toAdminUsers(items), nextCursor };
  },
});

const ReportDto = z.object({
  id: z.string(), targetType: z.string(), targetId: z.string(), reason: z.string(), details: z.string(), snapshot: z.any(), status: z.string(), note: z.string(),
  reporter: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable(),
  reported: z.object({ id: z.string(), displayName: z.string(), publicId: z.string(), status: z.string() }).nullable(),
  createdAt: z.string(), resolvedAt: z.string().nullable(),
});
async function reportPage(filter, query) {
  const rows = await Report.find({ ...filter, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1)
    .populate('reporter', 'displayName publicId').populate('reportedUser', 'displayName publicId status').lean();
  const { items, nextCursor } = paginate(rows, query.limit, '_id');
  const person = (u) => u && { id: u._id, displayName: u.displayName, publicId: u.publicId, status: u.status };
  return {
    items: items.map((r) => ({
      id: r._id, targetType: r.targetType, targetId: r.targetId, reason: r.reason, details: r.details, snapshot: r.snapshot, status: r.status, note: r.note,
      reporter: person(r.reporter), reported: person(r.reportedUser), createdAt: r.createdAt, resolvedAt: r.resolvedAt,
    })),
    nextCursor,
  };
}

const AuditDto = z.object({ id: z.string(), admin: z.string(), action: z.string(), targetType: z.string().nullable(), targetId: z.string().nullable(), before: z.any(), after: z.any(), reason: z.string().nullable(), ip: z.string().nullable(), createdAt: z.string() });
const toAudit = (a) => ({ id: a._id, admin: a.adminEmail, action: a.action, targetType: a.targetType ?? null, targetId: a.targetId ?? null, before: a.before ?? null, after: a.after ?? null, reason: a.reason ?? null, ip: a.ip ?? null, createdAt: a.createdAt });

api.route({
  method: 'get', path: '/users/:id', auth: 'admin', permission: 'users.read', summary: 'User details, devices, reports and admin history',
  description: 'Private message content is never shown here; only a reported message snapshot is visible, under reports.',
  params: byId,
  response: z.object({
    user: AdminUser, activity: z.object({ friends: z.number(), conversations: z.number(), messagesSent: z.number() }),
    devices: z.array(z.object({ id: z.string(), name: z.string(), platform: z.string(), lastUsedAt: z.string(), revoked: z.boolean() })),
    activeSessions: z.number(), reports: z.array(ReportDto), history: z.array(AuditDto),
  }),
  handler: async ({ params }) => {
    const user = await User.findById(params.id).lean();
    if (!user) throw new AppError('USER_NOT_FOUND');
    const [rows, friends, conversations, messagesSent, devices, activeSessions, reports, history] = await Promise.all([
      toAdminUsers([user]), Friendship.countDocuments({ users: user._id, status: 'accepted' }),
      Conversation.countDocuments({ 'members.user': user._id, lastSeq: { $gt: 0 } }), Message.countDocuments({ sender: user._id, type: { $ne: 'system' } }),
      Device.find({ user: user._id }).sort({ lastUsedAt: -1 }).limit(50).lean(),
      Session.countDocuments({ user: user._id, revokedAt: null, expiresAt: { $gt: new Date() } }),
      reportPage({ reportedUser: user._id }, { limit: 20 }),
      AuditLog.find({ targetType: 'user', targetId: String(user._id) }).sort({ _id: -1 }).limit(30).lean(),
    ]);
    return {
      user: rows[0], activity: { friends, conversations, messagesSent },
      devices: devices.map((d) => ({ id: d._id, name: d.name, platform: d.platform, lastUsedAt: d.lastUsedAt, revoked: Boolean(d.revokedAt) })),
      activeSessions, reports: reports.items, history: history.map(toAudit),
    };
  },
});

/** A team member's app account opens the team tools, so only who manages the team may touch it. */
async function assertNotTeam(ctx) {
  if (!can(ctx.admin, 'admins.manage') && await Admin.exists({ user: ctx.params.id, active: true })) throw new AppError('FORBIDDEN');
}

/** Reads, changes and audits a user in one shape. */
async function changeUser(ctx, action, set) {
  await assertNotTeam(ctx);
  const before = await User.findOneAndUpdate({ _id: ctx.params.id, status: { $ne: 'deleted' } }, { $set: set }).lean();
  if (!before) throw new AppError('USER_NOT_FOUND');
  await audit(ctx, action, {
    targetType: 'user', targetId: String(before._id), reason: ctx.body?.reason,
    before: Object.fromEntries(Object.keys(set).map((k) => [k, before[k]])), after: set,
  });
  return (await toAdminUsers([await User.findById(before._id).lean()]))[0];
}

api.route({
  method: 'post', path: '/users/:id/status', auth: 'admin', permission: 'users.moderate', summary: 'Ban, suspend or reactivate',
  params: byId,
  description: '`networkHours` also stops signing in and registering from the last network of this person. Other people may share it, so it is short.',
  body: z.object({ status: z.enum(['active', 'suspended', 'banned']), until: z.iso.datetime().nullable().default(null), networkHours: z.number().int().min(0).max(720).default(0), reason }),
  response: AdminUser,
  handler: async (ctx) => {
    const { status, until, reason: why } = ctx.body;
    const active = status === 'active';
    const result = await changeUser(ctx, `user.${status === 'active' ? 'reactivate' : status === 'banned' ? 'ban' : 'suspend'}`, {
      status, statusReason: active ? null : why, suspendedUntil: status === 'suspended' && until ? new Date(until) : null,
    });
    if (active) await NetworkBan.deleteMany({ user: ctx.params.id });
    else if (ctx.body.networkHours) {
      const last = await Session.findOne({ user: ctx.params.id, ip: { $ne: null } }).sort({ _id: -1 }).lean();
      if (last) await NetworkBan.updateOne({ ip: last.ip }, { until: new Date(Date.now() + ctx.body.networkHours * 36e5), reason: why, user: ctx.params.id, by: ctx.admin._id }, { upsert: true });
    }
    if (!active) disconnectUser(ctx.params.id); // HTTP is refused by the guard; live sockets end here
    return result;
  },
});

api.route({
  method: 'post', path: '/users/:id/password', auth: 'admin', permission: 'users.password', summary: 'Give a user a new temporary password, shown once', limit: [20, 3600],
  description: 'Signs the user out everywhere. Check who is asking before using it. The password itself is never logged.',
  params: byId, body: z.object({ reason }), response: z.object({ username: z.string(), password: z.string() }),
  handler: async (ctx) => {
    await assertNotTeam(ctx);
    const result = await resetPassword(ctx.params.id);
    await audit(ctx, 'user.password', { targetType: 'user', targetId: ctx.params.id, reason: ctx.body.reason });
    return result;
  },
});

api.route({
  method: 'post', path: '/users/:id/restrict', auth: 'admin', permission: 'users.moderate', summary: 'Stop a user from messaging until a date (null lifts it)',
  params: byId, body: z.object({ until: z.iso.datetime().nullable(), reason }), response: AdminUser,
  handler: (ctx) => changeUser(ctx, ctx.body.until ? 'user.restrict' : 'user.unrestrict', { messagingRestrictedUntil: ctx.body.until && new Date(ctx.body.until) }),
});

api.route({
  method: 'post', path: '/users/:id/limits', auth: 'admin', permission: 'users.moderate', summary: 'Switch features off for one person, or back on',
  description: 'The given list replaces the old one. Features that are not in it are open again. `hours` 0 lasts until someone changes it.',
  params: byId, body: z.object({ features: z.array(z.enum(FEATURES)).max(FEATURES.length), hours: z.number().int().min(0).max(87600).default(0), reason }), response: AdminUser,
  handler: async (ctx) => {
    const until = ctx.body.hours ? new Date(Date.now() + ctx.body.hours * 36e5) : null;
    const result = await changeUser(ctx, 'user.limits', { limits: Object.fromEntries(ctx.body.features.map((f) => [f, { until, reason: ctx.body.reason }])) });
    emitToUser(ctx.params.id, 'account:update', {});
    return result;
  },
});
api.route({
  method: 'post', path: '/users/:id/devices/:deviceId/revoke', auth: 'admin', permission: 'users.moderate', summary: 'Sign one phone out',
  params: z.object({ id, deviceId: id }), body: z.object({ reason }), response: ok,
  handler: async (ctx) => {
    await assertNotTeam(ctx);
    await revokeDevice(ctx.params.id, ctx.params.deviceId);
    await audit(ctx, 'user.device', { targetType: 'user', targetId: ctx.params.id, reason: ctx.body.reason, before: { device: ctx.params.deviceId } });
    return OK;
  },
});
api.route({
  method: 'post', path: '/users/:id/verify', auth: 'admin', permission: 'users.verify', summary: 'Give or remove the verification badge',
  params: byId, body: z.object({ verified: z.boolean(), reason }), response: AdminUser,
  handler: (ctx) => changeUser(ctx, ctx.body.verified ? 'user.verify' : 'user.unverify', { verified: ctx.body.verified }),
});

api.route({
  method: 'post', path: '/users/:id/profile', auth: 'admin', permission: 'users.moderate', summary: 'Fix an offending name, bio or photo',
  params: byId,
  body: z.object({ displayName: z.string().min(1).max(400).optional(), username: z.string().trim().toLowerCase().regex(USERNAME).optional(), clearBio: z.boolean().default(false), clearAvatar: z.boolean().default(false), clearCover: z.boolean().default(false), clearEntry: z.boolean().default(false), reason }),
  response: AdminUser,
  handler: async (ctx) => {
    const set = {};
    if (ctx.body.displayName) {
      const { name, key } = parseDisplayName(ctx.body.displayName, (await getSettings()).registration);
      await claimNames(ctx.params.id, [[name, 'NAME_TAKEN']]);
      Object.assign(set, { displayName: name, nameKey: key });
    }
    if (ctx.body.clearBio) set.bio = '';
    if (ctx.body.clearAvatar) set.avatarUrl = null;
    if (ctx.body.clearCover) set.coverUrl = null;
    if (ctx.body.clearEntry) set.entryMessage = { text: '', color: '#F2D79B' };
    if (ctx.body.username) {
      assertUsername(ctx.body.username, (await getSettings()).registration);
      if (await User.exists({ username: ctx.body.username, _id: { $ne: ctx.params.id } })) throw new AppError('USERNAME_TAKEN');
      await claimNames(ctx.params.id, [[ctx.body.username, 'USERNAME_TAKEN']]);
      set.username = ctx.body.username;
    }
    if (!Object.keys(set).length) throw new AppError('VALIDATION_ERROR');
    const done = await changeUser(ctx, 'user.profile', set);
    await releaseNames(ctx.params.id);
    return done;
  },
});

api.route({
  method: 'post', path: '/users/:id/revoke-sessions', auth: 'admin', permission: 'users.moderate', summary: 'Sign the user out everywhere',
  params: byId, body: z.object({ reason }), response: z.object({ revoked: z.number() }),
  handler: async (ctx) => {
    const revoked = await revokeAllSessions(ctx.params.id, 'admin');
    await audit(ctx, 'user.revoke_sessions', { targetType: 'user', targetId: ctx.params.id, reason: ctx.body.reason, after: { revoked } });
    return { revoked };
  },
});

// ---------- Reports ----------
api.route({
  method: 'get', path: '/reports', auth: 'admin', permission: 'reports.read', summary: 'Report queue',
  query: pageQuery(100).extend({ status: z.enum(['open', 'actioned', 'dismissed']).default('open'), reason: z.enum(REASONS).optional() }),
  response: page(ReportDto),
  handler: ({ query }) => reportPage({ status: query.status, ...(query.reason && { reason: query.reason }) }, query),
});

api.route({
  method: 'post', path: '/reports/:id/resolve', auth: 'admin', permission: 'reports.resolve', summary: 'Close a report',
  params: byId, body: z.object({ status: z.enum(['actioned', 'dismissed']), note: z.string().trim().max(1000).default('') }), response: ok,
  handler: async (ctx) => {
    const done = await Report.findOneAndUpdate({ _id: ctx.params.id, status: 'open' }, { ...ctx.body, resolvedBy: ctx.admin._id, resolvedAt: new Date() }).lean();
    if (!done) throw new AppError(await Report.exists({ _id: ctx.params.id }) ? 'CONFLICT' : 'NOT_FOUND');
    await audit(ctx, `report.${ctx.body.status}`, { targetType: 'report', targetId: ctx.params.id, reason: ctx.body.note });
    return OK;
  },
});

// ---------- Settings ----------
api.route({ method: 'get', path: '/settings', auth: 'admin', permission: 'settings.read', summary: 'All system settings', response: settingsSchema, handler: () => getSettings() });
api.route({
  method: 'patch', path: '/settings', auth: 'admin', permission: 'settings.write', summary: 'Change system settings (send only what changes)',
  body: settingsPatch, response: settingsSchema,
  handler: async (ctx) => {
    const before = await getSettings();
    const after = await updateSettings(ctx.body);
    const previous = Object.fromEntries(Object.entries(ctx.body).map(([s, f]) => [s, Object.fromEntries(Object.keys(f ?? {}).map((k) => [k, before[s][k]]))]));
    await audit(ctx, 'settings.update', { targetType: 'settings', targetId: 'global', before: previous, after: ctx.body });
    return after;
  },
});

// ---------- Audit ----------
api.route({
  method: 'get', path: '/audit', auth: 'admin', permission: 'audit.read', summary: 'Append-only log of admin actions',
  query: pageQuery(100).extend({ action: z.string().max(60).optional() }), response: page(AuditDto),
  handler: async ({ query }) => {
    const rows = await AuditLog.find({ ...(query.action && { action: { $regex: `^${escapeRegex(query.action)}` } }), ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: items.map(toAudit), nextCursor };
  },
});

// ---------- Team (superadmin only: no other role has this permission) ----------
api.route({ method: 'get', path: '/team', auth: 'admin', permission: 'admins.manage', summary: 'List admins', response: z.array(AdminDto), handler: async () => (await Admin.find().sort({ createdAt: 1 }).lean()).map(toAdmin) });
api.route({
  method: 'post', path: '/team', auth: 'admin', permission: 'admins.manage', status: 201, summary: 'Add an admin',
  body: z.object({ email: z.email().toLowerCase(), name: z.string().trim().min(2).max(80), password: z.string().min(12).max(200), role: z.enum(Object.keys(ADMIN_ROLES)) }),
  response: AdminDto,
  handler: async (ctx) => {
    const created = await createAdmin(ctx.body);
    await audit(ctx, 'admin.create', { targetType: 'admin', targetId: String(created._id), after: { email: created.email, role: created.role } });
    return toAdmin(created);
  },
});
api.route({
  method: 'patch', path: '/team/:id', auth: 'admin', permission: 'admins.manage', summary: 'Change role or disable an admin',
  params: byId, body: z.strictObject({ role: z.enum(Object.keys(ADMIN_ROLES)), active: z.boolean() }).partial(), response: AdminDto,
  handler: async (ctx) => {
    if (ctx.admin._id.equals(ctx.params.id)) throw new AppError('CANNOT_TARGET_SELF'); // nobody locks themselves out
    const before = await Admin.findOneAndUpdate({ _id: ctx.params.id }, { $set: ctx.body }).lean();
    if (!before) throw new AppError('NOT_FOUND');
    if (ctx.body.active === false) await AdminSession.deleteMany({ admin: ctx.params.id });
    await audit(ctx, 'admin.update', { targetType: 'admin', targetId: ctx.params.id, before: { role: before.role, active: before.active }, after: ctx.body });
    return toAdmin(await Admin.findById(ctx.params.id).lean());
  },
});
