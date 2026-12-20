import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate } from '../../lib/infra.js';
import { containsWord, escapeRegex, nameKey } from '../../lib/names.js';
import { getSettings } from '../settings/settings.js';
import { audit } from '../admin/admin.service.js';
import { EMBLEMS } from '../catalog/catalog.js';
import { Family, FamilyMember } from '../engagement/appearance.js';
import { onProgress } from '../engagement/engagement.js';
import { ensureWallet, idempotencyKey, once, pushWallet, spend } from '../economy/wallet.js';
import { notify } from '../notifications/notifications.service.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { Claim, reward, weekStart } from './growth.js';

const RANK = { owner: 3, admin: 2, member: 1 };
const emblem = z.enum(EMBLEMS.filter(Boolean));
const colors = z.array(z.string().regex(/^#[0-9a-fA-F]{6}$/)).length(2);
const Input = { name: z.string().trim().min(2).max(30), tag: z.string().trim().regex(/^[\p{L}\p{N}]{2,5}$/u, 'two to five letters or digits'), about: z.string().trim().max(300), emblem, colors, joinMode: z.enum(['open', 'approval']) };
export const FamilyDto = z.object({ id: z.string(), name: z.string(), tag: z.string(), about: z.string(), emblem: z.string(), colors: z.array(z.string()), joinMode: z.string(), members: z.number(), maxMembers: z.number(), level: z.number(), points: z.number(), week: z.number(), ownerId: z.string() });
/** A family grows more slowly than a person: many people feed it. */
const levelOf = (points) => Math.floor(Math.sqrt(points / 1000)) + 1;
const weekOf = (row) => (row.weekKey === weekStart() ? row.week : 0);
const toFamily = (f) => ({ id: f._id, name: f.name, tag: f.tag, about: f.about, emblem: f.emblem, colors: f.colors, joinMode: f.joinMode, members: f.members, maxMembers: f.maxMembers, level: levelOf(f.points), points: f.points, week: weekOf(f), ownerId: f.owner });
const load = async (familyId) => { const f = await Family.findById(familyId).lean(); if (!f) throw new AppError('NOT_FOUND'); return f; };
const open = async () => { const { families, registration } = await getSettings(); if (!families.enabled) throw new AppError('NOT_AVAILABLE'); return { families, registration }; };
async function clean(body) {
  const { registration } = await open();
  for (const f of ['name', 'tag', 'about']) if (body[f] && containsWord(body[f], registration.bannedWords)) throw new AppError('NAME_NOT_ALLOWED');
  if (body.name && containsWord(body.name, registration.reservedWords)) throw new AppError('NAME_RESERVED');
  return { ...body, ...(body.name && { nameKey: nameKey(body.name) }) };
}
const lead = async (user, familyId, rank = 2) => { const m = await FamilyMember.findOne({ user: user._id, family: familyId, state: 'active' }).lean(); if (!m || RANK[m.role] < rank) throw new AppError('FORBIDDEN'); return m; };

/** Adds to a counter of this week, or starts a new week. */
const weekly = (n, now) => [{ $set: { points: { $add: ['$points', n] }, week: { $cond: [{ $eq: ['$weekKey', now] }, { $add: ['$week', n] }, n] }, weekKey: now } }];
onProgress.push(async ({ user, gained }) => {
  if (gained <= 0) return;
  const now = weekStart();
  const m = await FamilyMember.findOneAndUpdate({ user, state: 'active' }, weekly(gained, now), { updatePipeline: true }).lean();
  if (m) await Family.updateOne({ _id: m.family }, weekly(gained, now), { updatePipeline: true });
});

const api = createApi('Families', '/api/v1/families');
export default api;
const byId = z.object({ id });
const byUser = z.object({ id, userId: id });
const Mine = z.object({ enabled: z.boolean(), price: z.number(), family: FamilyDto.nullable(), role: z.string().nullable(), state: z.string().nullable(), week: z.number(), goal: z.number(), goalCoins: z.number(), goalReady: z.boolean(), goalClaimed: z.boolean() });
async function mineOf(user) {
  const { families: s } = await getSettings();
  const m = await FamilyMember.findOne({ user: user._id }).lean();
  const f = m && await Family.findById(m.family).lean();
  const claimed = Boolean(f && await Claim.exists({ user: user._id, key: `family:${weekStart()}` }));
  const week = m ? weekOf(m) : 0;
  return { enabled: s.enabled, price: s.price, family: f ? toFamily(f) : null, role: f && m.state === 'active' ? m.role : null, state: f ? m.state : null, week, goal: s.weeklyGoal, goalCoins: s.weeklyCoins, goalReady: Boolean(f && m.state === 'active' && !claimed && s.weeklyCoins && week > 0 && weekOf(f) >= s.weeklyGoal), goalClaimed: claimed };
}
api.route({ method: 'get', path: '/mine', summary: 'My family and its goal this week', response: Mine, handler: ({ user }) => mineOf(user) });
api.route({
  method: 'get', path: '/', summary: 'Families, best first', query: z.object({ by: z.enum(['week', 'all']).default('week'), q: z.string().trim().max(40).optional() }), response: z.array(FamilyDto),
  handler: async ({ query }) => {
    const filter = query.q ? { nameKey: { $regex: escapeRegex(nameKey(query.q)) } } : {};
    if (query.by === 'all' || query.q) return (await Family.find(filter).sort({ points: -1 }).limit(50).lean()).map(toFamily);
    const now = weekStart();
    const active = await Family.find({ weekKey: now }).sort({ week: -1 }).limit(50).lean();
    const rest = active.length < 50 ? await Family.find({ weekKey: { $ne: now } }).sort({ points: -1 }).limit(50 - active.length).lean() : [];
    return [...active, ...rest].map(toFamily);
  },
});
api.route({
  method: 'post', path: '/', summary: 'Create a family with coins', status: 201, limit: [10, 3600], body: z.object({ ...Input, about: Input.about.default(''), joinMode: Input.joinMode.default('approval'), idempotencyKey }), response: Mine,
  handler: async ({ user, body }) => {
    const { families } = await open();
    const { idempotencyKey: k, ...input } = body;
    const value = await clean(input);
    const key = `family:${user._id}:${k}`;
    if (await FamilyMember.exists({ user: user._id, state: 'active' })) { const mine = await mineOf(user); if (mine.role === 'owner') return mine; throw new AppError('ALREADY_IN_FAMILY'); }
    await ensureWallet(user._id);
    const run = async (session) => {
      const [f] = await Family.create([{ ...value, owner: user._id, members: 1, maxMembers: families.maxMembers }], { session });
      await FamilyMember.deleteOne({ user: user._id, state: 'pending' }, { session });
      await FamilyMember.create([{ family: f._id, user: user._id, role: 'owner' }], { session });
      if (families.price) await spend(session, { user: user._id, amount: families.price, type: 'family', key, to: 'platform:families', ref: { kind: 'family', id: f._id } });
    };
    try { await (families.price ? once(key, () => null, run) : inTransaction(run)); } catch (err) { if (isDuplicate(err)) throw new AppError(err.keyPattern?.nameKey ? 'NAME_TAKEN' : 'ALREADY_IN_FAMILY'); throw err; }
    await pushWallet(user._id);
    return mineOf(user);
  },
});
const MemberDto = z.object({ user: UserCard, role: z.string(), state: z.string(), points: z.number(), week: z.number() });
api.route({
  method: 'get', path: '/:id', summary: 'A family and its members', params: byId, response: z.object({ family: FamilyDto, members: z.array(MemberDto), requests: z.array(MemberDto) }),
  handler: async ({ user, params }) => {
    const f = await load(params.id);
    const rows = await FamilyMember.find({ family: f._id }).limit(1000).lean();
    const me = rows.find((m) => m.user.equals(user._id));
    const cards = await cardMap(user._id, rows.map((m) => m.user));
    const dto = (m) => ({ user: cards.get(String(m.user)), role: m.role, state: m.state, points: m.points, week: weekOf(m) });
    const list = rows.filter((m) => cards.has(String(m.user)));
    return { family: toFamily(f), members: list.filter((m) => m.state === 'active').map(dto).sort((a, b) => RANK[b.role] - RANK[a.role] || b.week - a.week), requests: me?.state === 'active' && RANK[me.role] >= 2 ? list.filter((m) => m.state === 'pending').map(dto) : [] };
  },
});
api.route({
  method: 'patch', path: '/:id', summary: 'Change the family (owner)', params: byId, body: z.strictObject(Input).partial(), response: Mine,
  handler: async ({ user, params, body }) => {
    await lead(user, params.id, 3);
    try { await Family.updateOne({ _id: params.id }, { $set: await clean(body) }); } catch (err) { if (isDuplicate(err)) throw new AppError('NAME_TAKEN'); throw err; }
    return mineOf(user);
  },
});
/** Takes a place in one step with counting it, so a family never has more people than its limit. */
const admit = (familyId, userId) => inTransaction(async (session) => {
  const f = await Family.findOneAndUpdate({ _id: familyId, $expr: { $lt: ['$members', '$maxMembers'] } }, { $inc: { members: 1 } }, { session }).lean();
  if (!f) throw new AppError('SPACE_FULL');
  const m = await FamilyMember.findOneAndUpdate({ user: userId, family: familyId, state: 'pending' }, { state: 'active', role: 'member', points: 0, week: 0 }, { session }).lean();
  if (!m) throw new AppError('NOT_FOUND');
});
api.route({
  method: 'post', path: '/:id/join', summary: 'Join, or ask to join', limit: [20, 3600], params: byId, response: Mine,
  handler: async ({ user, params }) => {
    await open();
    const f = await load(params.id);
    const m = await FamilyMember.findOne({ user: user._id }).lean();
    if (m?.state === 'active') throw new AppError('ALREADY_IN_FAMILY');
    if (m) await FamilyMember.deleteOne({ _id: m._id, state: 'pending' });
    try { await FamilyMember.create({ family: f._id, user: user._id, state: 'pending' }); } catch (err) { if (isDuplicate(err)) throw new AppError('CONFLICT'); throw err; }
    if (f.joinMode === 'open') await admit(f._id, user._id);
    else for (const u of await FamilyMember.find({ family: f._id, state: 'active', role: { $ne: 'member' } }).limit(20).distinct('user')) await notify({ user: u, kind: 'family', actor: user._id, data: { event: 'family_request', name: f.name, route: `/families/${f._id}` } });
    return mineOf(user);
  },
});
api.route({
  method: 'post', path: '/:id/members/:userId/accept', summary: 'Accept a request', params: byUser, response: ok,
  handler: async ({ user, params }) => { await lead(user, params.id); await admit(params.id, params.userId); const f = await load(params.id); await notify({ user: params.userId, kind: 'family', data: { event: 'family_accepted', name: f.name, route: `/families/${f._id}` } }); return OK; },
});
async function remove(familyId, userId) {
  await inTransaction(async (session) => {
    const m = await FamilyMember.findOneAndDelete({ family: familyId, user: userId, role: { $ne: 'owner' } }, { session }).lean();
    if (!m) throw new AppError('NOT_FOUND');
    if (m.state === 'active') await Family.updateOne({ _id: familyId }, { $inc: { members: -1 } }, { session });
  });
}
api.route({
  method: 'delete', path: '/:id/members/:userId', summary: 'Leave, take back or refuse a request, or remove a member', params: byUser, response: ok,
  handler: async ({ user, params }) => {
    const self = user._id.equals(params.userId);
    if (!self) {
      const me = await lead(user, params.id);
      const target = await FamilyMember.findOne({ family: params.id, user: params.userId }).lean();
      if (target && RANK[target.role] >= RANK[me.role]) throw new AppError('FORBIDDEN');
    } else if (await FamilyMember.exists({ user: user._id, family: params.id, role: 'owner' })) throw new AppError('OWNER_PROTECTED');
    await remove(params.id, params.userId);
    return OK;
  },
});
api.route({
  method: 'put', path: '/:id/members/:userId/role', summary: 'Give a role, or hand the family over (owner)', params: byUser, body: z.object({ role: z.enum(['owner', 'admin', 'member']) }), response: ok,
  handler: async ({ user, params, body }) => {
    await lead(user, params.id, 3);
    if (user._id.equals(params.userId)) throw new AppError('CANNOT_TARGET_SELF');
    await inTransaction(async (session) => {
      const m = await FamilyMember.findOneAndUpdate({ family: params.id, user: params.userId, state: 'active' }, { role: body.role }, { session }).lean();
      if (!m) throw new AppError('NOT_FOUND');
      if (body.role === 'owner') { await FamilyMember.updateOne({ family: params.id, user: user._id }, { role: 'admin' }, { session }); await Family.updateOne({ _id: params.id }, { owner: params.userId }, { session }); }
    });
    return OK;
  },
});
const disband = (familyId) => inTransaction(async (session) => { await FamilyMember.deleteMany({ family: familyId }, { session }); await Family.deleteOne({ _id: familyId }, { session }); });
api.route({ method: 'delete', path: '/:id', summary: 'End the family (owner)', params: byId, body: z.object({ confirm: z.literal('DELETE') }), response: ok, handler: async ({ user, params }) => { await lead(user, params.id, 3); await disband(params.id); return OK; } });
api.route({
  method: 'post', path: '/goal', summary: 'Take my share when the family reached its weekly goal', limit: [20, 60], response: Mine,
  handler: async ({ user }) => {
    const mine = await mineOf(user);
    if (!mine.goalReady) throw new AppError(mine.goalClaimed ? 'CONFLICT' : 'NOT_AVAILABLE');
    if (!await reward(user._id, `family:${weekStart()}`, { coins: mine.goalCoins, type: 'family', note: mine.family.name })) throw new AppError('CONFLICT');
    return mineOf(user);
  },
});

const admin = createApi('Admin families', '/api/v1/admin/families');
export { admin as adminFamilies };
admin.route({ method: 'get', path: '/', auth: 'admin', permission: 'spaces.read', summary: 'Families', query: z.object({ q: z.string().trim().max(40).optional() }), response: z.array(FamilyDto), handler: async ({ query }) => (await Family.find(query.q ? { nameKey: { $regex: escapeRegex(nameKey(query.q)) } } : {}).sort({ points: -1 }).limit(100).lean()).map(toFamily) });
admin.route({
  method: 'patch', path: '/:id', auth: 'admin', permission: 'spaces.manage', summary: 'Rename a family, or change its size', params: byId, body: z.object({ name: Input.name.optional(), tag: Input.tag.optional(), clearAbout: z.boolean().optional(), maxMembers: z.number().int().min(1).max(10000).optional(), reason: z.string().trim().min(3).max(300) }), response: ok,
  handler: async (ctx) => {
    const f = await load(ctx.params.id);
    const { reason, clearAbout, ...set } = ctx.body;
    try { await Family.updateOne({ _id: f._id }, { $set: { ...set, ...(set.name && { nameKey: nameKey(set.name) }), ...(clearAbout && { about: '' }) } }); } catch (err) { if (isDuplicate(err)) throw new AppError('NAME_TAKEN'); throw err; }
    await audit(ctx, 'family.update', { targetType: 'family', targetId: ctx.params.id, reason, before: { name: f.name, tag: f.tag, maxMembers: f.maxMembers }, after: set });
    return OK;
  },
});
admin.route({ method: 'delete', path: '/:id', auth: 'admin', permission: 'spaces.manage', summary: 'End a family', params: byId, body: z.object({ reason: z.string().trim().min(3).max(300) }), response: ok, handler: async (ctx) => { const f = await load(ctx.params.id); await disband(f._id); await audit(ctx, 'family.remove', { targetType: 'family', targetId: ctx.params.id, reason: ctx.body.reason, before: { name: f.name } }); return OK; } });
