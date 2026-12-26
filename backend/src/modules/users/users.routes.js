import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate } from '../../lib/infra.js';
import { USERNAME, containsWord, escapeRegex, foldText, nameKey, parseDisplayName } from '../../lib/names.js';
import { dropPresenceWatchers } from '../../lib/bus.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { getSettings } from '../settings/settings.js';
import { Media, claimMedia, releaseMedia } from '../media/media.service.js';
import { assertUsername, revokeAllSessions } from '../auth/auth.service.js';
import { Device } from '../auth/auth.models.js';
import { ownsKind } from '../economy/store.js';
import { once, pushWallet, spend } from '../economy/wallet.js';
import { Block, Follow, Friendship, allows, blockedIds, relationTo } from '../social/relations.js';
import { ProfileVisit, User } from './user.model.js';
import { claimNames, releaseNames } from './nameClaims.js';
import { Me, NotificationPrefs, Privacy, UserCard, cardsByIds, toMe } from './users.dto.js';
import { appearances, validMark } from '../engagement/appearance.js';
import { RankView, rankOf } from '../growth/ranks.js';

const api = createApi('Users', '/api/v1/users');
export default api;

const reload = async (userId) => toMe(await User.findById(userId).lean());

api.route({ method: 'get', path: '/me', summary: 'My account', response: Me, handler: ({ user }) => toMe(user) });

const MONTH = 30 * 86_400_000;
const recent = (u, now = Date.now()) => (u.nameChanges ?? []).filter((d) => now - new Date(d).getTime() < MONTH);
async function renameState(u) {
  const { registration } = await getSettings();
  const used = recent(u);
  const oldest = used.map((d) => new Date(d).getTime()).sort((a, b) => a - b)[0];
  return { max: registration.renamesPerMonth, used: used.length, left: Math.max(0, registration.renamesPerMonth - used.length), price: registration.renamePrice, nextAt: used.length >= registration.renamesPerMonth && oldest ? new Date(oldest + MONTH).toISOString() : null };
}

/**
 * The display name (the name shown in rooms and chats) changes a few times a month, for coins.
 * The username, the name one signs in with, never changes.
 */
async function rename(user, wanted) {
  const { registration } = await getSettings();
  const { name, key } = parseDisplayName(wanted, registration);
  if (name === user.displayName) return;
  const state = await renameState(user);
  if (state.left <= 0) throw new AppError('RENAME_LIMIT', { nextAt: state.nextAt });
  // Nobody else's username or name, not even written another way.
  if (key !== user.nameKey) await claimNames(user._id, [[name, 'NAME_TAKEN']]);
  try {
    const n = user.renameCount ?? 0;
    await once(`rename:${user._id}:${n + 1}`, () => null, async (session) => {
      if (state.price > 0) await spend(session, { user: user._id, amount: state.price, type: 'rename', key: `rename:${user._id}:${n + 1}`, to: 'platform:renames', note: name });
      const done = await User.updateOne({ _id: user._id, renameCount: n }, { $set: { displayName: name, nameKey: key }, $push: { nameChanges: { $each: [new Date()], $slice: -30 } }, $inc: { renameCount: 1 } }, { session });
      if (!done.modifiedCount) throw new AppError('CONFLICT');
    });
  } finally {
    await releaseNames(user._id);
  }
  if (state.price > 0) await pushWallet(user._id);
}

api.route({ method: 'get', path: '/me/rename', summary: 'How many times I may still change my display name this month, and its price', response: z.object({ max: z.number(), used: z.number(), left: z.number(), price: z.number(), nextAt: z.string().nullable() }), handler: ({ user }) => renameState(user) });
api.route({
  method: 'put', path: '/me/name-mark', summary: 'Choose the one thing shown beside my name: auto, none, pet, status, family, vip or badge:<id>', limit: [30, 600],
  body: z.object({ mark: z.string().max(40).refine(validMark, 'unknown mark') }), response: z.object({ mark: z.string() }),
  handler: async ({ user, body }) => {
    await User.updateOne({ _id: user._id }, { nameMark: body.mark === 'auto' ? null : body.mark });
    return { mark: body.mark };
  },
});
api.route({
  method: 'get', path: '/me/name-mark', summary: 'What I may show beside my name, and what I chose', response: z.object({ chosen: z.string(), options: z.array(z.object({ key: z.string(), mark: z.any() })) }),
  handler: async ({ user }) => {
    const look = (await appearances([user._id])).get(String(user._id));
    const options = [
      look.items.name_pet && { key: 'pet', mark: { type: 'pet', ...look.items.name_pet } },
      ...look.badges.map((badge) => ({ key: `badge:${badge.id}`, mark: { type: 'badge', badge } })),
      look.items.status_icon?.value && { key: 'status', mark: { type: 'status', value: look.items.status_icon.value } },
      look.family && { key: 'family', mark: { type: 'family', family: look.family } },
      look.vip && { key: 'vip', mark: { type: 'vip', tier: look.vip } },
    ].filter(Boolean);
    const { nameMark } = await User.findById(user._id).select('nameMark').lean();
    return { chosen: nameMark ?? 'auto', options };
  },
});
api.route({
  method: 'put', path: '/me/display-name', summary: 'Change the name shown to others (limited each month, may cost coins)', limit: [10, 3600],
  body: z.object({ displayName: z.string().min(1).max(400) }), response: Me,
  handler: async ({ user, body }) => { await rename(user, body.displayName); return reload(user._id); },
});

api.route({
  method: 'patch', path: '/me', summary: 'Edit my profile', limit: [30, 3600],
  body: z.strictObject({
    displayName: z.string().min(1).max(400), bio: z.string().trim().max(300),
    country: z.string().regex(/^[A-Z]{2}$/).nullable(), city: z.string().trim().max(60).nullable(),
    gender: z.enum(['male', 'female']).nullable(), lang: z.enum(['ar', 'en']), readReceipts: z.boolean(), showTyping: z.boolean(), roomPresence: z.boolean(),
  }).partial(),
  response: Me,
  handler: async ({ user, body }) => {
    const { displayName, ...set } = body;
    const { registration } = await getSettings();
    if (body.bio && containsWord(body.bio, registration.bannedWords)) throw new AppError('NAME_NOT_ALLOWED');
    // The country is chosen right after signing up: it may change, never go back to empty.
    if (body.country === null && user.country) delete set.country;
    if (displayName !== undefined) await rename(user, displayName);
    if (Object.keys(set).length) await User.updateOne({ _id: user._id }, { $set: set });
    return reload(user._id);
  },
});

api.route({
  method: 'put', path: '/me/username', summary: 'The username is chosen once, when signing up, and never changes', limit: [10, 3600],
  body: z.object({ username: z.string() }), response: Me,
  handler: () => { throw new AppError('USERNAME_LOCKED'); },
});

for (const kind of ['avatar', 'cover']) {
  api.route({
    method: 'put', path: `/me/${kind}`, summary: `Set or remove my ${kind} image`,
    body: z.object({ mediaId: id.nullable() }), response: Me,
    handler: async ({ user, body }) => {
      if (kind === 'avatar' && body.mediaId && await Media.exists({ _id: body.mediaId, animated: true }) && !await ownsKind(user._id, 'gif_avatar')) throw new AppError('GIF_REQUIRED');
      const media = body.mediaId && await claimMedia(user._id, body.mediaId, kind);
      const before = await User.findOneAndUpdate({ _id: user._id }, { [`${kind}Url`]: media?.url ?? null, [`${kind}Media`]: media?._id ?? null }).lean();
      if (before[`${kind}Media`]) await releaseMedia([before[`${kind}Media`]]);
      return reload(user._id);
    },
  });
}

api.route({
  method: 'patch', path: '/me/privacy', summary: 'Who can see or do what',
  body: z.strictObject(Privacy.shape).partial(), response: Me,
  handler: async ({ user, body }) => {
    await User.updateOne({ _id: user._id }, { $set: Object.fromEntries(Object.entries(body).map(([k, v]) => [`privacy.${k}`, v])) });
    // Watchers ask again and are checked against the new rule.
    if (body.online || body.lastSeen) dropPresenceWatchers(user._id);
    return reload(user._id);
  },
});

api.route({
  method: 'patch', path: '/me/notifications', summary: 'Notification preferences and quiet hours',
  body: z.strictObject({
    ...NotificationPrefs.shape,
    timeZone: z.string().max(60).refine((v) => { try { return Boolean(new Intl.DateTimeFormat('en', { timeZone: v })); } catch { return false; } }, 'unknown time zone'),
  }).partial(),
  response: Me,
  handler: async ({ user, body }) => {
    await User.updateOne({ _id: user._id }, { $set: Object.fromEntries(Object.entries(body).map(([k, v]) => [`notifications.${k}`, v])) });
    return reload(user._id);
  },
});

// ---------- People whose invitations I never want ----------
api.route({
  method: 'get', path: '/me/invite-blocks', summary: 'People who may not invite me into rooms and groups', response: z.array(UserCard),
  handler: async ({ user }) => cardsByIds(user._id, (await User.findById(user._id).select('inviteBlocks').lean())?.inviteBlocks ?? []),
});
for (const add of [true, false]) {
  api.route({
    method: add ? 'put' : 'delete', path: '/me/invite-blocks/:userId', summary: add ? 'Never get invitations from this person' : 'Get their invitations again', params: z.object({ userId: id }), response: ok,
    handler: async ({ user, params }) => {
      if (add && !await User.exists({ _id: params.userId })) throw new AppError('USER_NOT_FOUND');
      if (add && String(params.userId) === String(user._id)) throw new AppError('CANNOT_TARGET_SELF');
      const me = await User.findById(user._id).select('inviteBlocks').lean();
      if (add && (me.inviteBlocks?.length ?? 0) >= 500) throw new AppError('LIMIT_REACHED', { max: 500 });
      await User.updateOne({ _id: user._id }, add ? { $addToSet: { inviteBlocks: params.userId } } : { $pull: { inviteBlocks: params.userId } });
      return OK;
    },
  });
}

api.route({
  method: 'delete', path: '/me', summary: 'Delete my account for good', limit: [5, 3600],
  description: 'Required by the app stores. Personal data is erased at once; sent messages stay under a "deleted account" card.',
  body: z.object({ confirm: z.literal('DELETE') }), response: ok,
  handler: async ({ user }) => {
    await revokeAllSessions(user._id, 'account_deleted');
    await inTransaction(async (session) => {
      await User.updateOne({ _id: user._id }, {
        $set: {
          status: 'deleted', displayName: 'حساب محذوف', nameKey: `deleted${user.publicId}`, username: `deleted_${user.publicId}`,
          avatarUrl: null, avatarMedia: null, coverUrl: null, coverMedia: null, bio: '', country: null, city: null, gender: null,
          verified: false, passwordHash: null, passwordSetAt: null, recoveryHash: null, recoverySetAt: null,
        },
      }, { session });
      await Friendship.deleteMany({ users: user._id }, { session });
      await Follow.deleteMany({ $or: [{ follower: user._id }, { followee: user._id }] }, { session });
      await Block.deleteMany({ blocker: user._id }, { session });
      await ProfileVisit.deleteMany({ $or: [{ owner: user._id }, { visitor: user._id }] }, { session });
      await Device.deleteMany({ user: user._id }, { session });
    });
    await releaseNames(user._id);
    await releaseMedia([user.avatarMedia, user.coverMedia].filter(Boolean));
    await (await import('../chats/e2e.js')).forgetE2e(user._id);
    return OK;
  },
});

api.route({
  method: 'get', path: '/me/visitors', summary: 'Who visited my profile',
  query: pageQuery(), response: page(z.object({ user: UserCard, count: z.number(), lastAt: z.string() })),
  handler: async ({ user, query }) => {
    const rows = await ProfileVisit.find({ owner: user._id, ...cursorFilter(query.cursor, 'lastAt') }).sort({ lastAt: -1, _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, 'lastAt');
    const cards = new Map((await cardsByIds(user._id, items.map((v) => v.visitor))).map((c) => [c.id, c]));
    return { items: items.filter((v) => cards.has(String(v.visitor))).map((v) => ({ user: cards.get(String(v.visitor)), count: v.count, lastAt: v.lastAt })), nextCursor };
  },
});

api.route({
  method: 'get', path: '/by-username/:username', summary: 'Who an @username in a post points to', params: z.object({ username: z.string().trim().min(1).max(40) }), response: z.object({ id: z.string() }),
  handler: async ({ user, params }) => {
    const found = await User.findOne({ username: foldText(params.username).replace(/^@/, ''), status: { $in: ['active', 'suspended'] }, _id: { $nin: await blockedIds(user._id) } }).select('_id').lean();
    if (!found) throw new AppError('USER_NOT_FOUND');
    return { id: String(found._id) };
  },
});
api.route({
  method: 'get', path: '/search', summary: 'Find people by name, username or ID', limit: [60, 60],
  description: 'Styled and accented names match plain letters: searching "mohammed" finds 𝓜𝓸𝓱𝓪𝓶𝓶𝓮𝓭.',
  query: pageQuery(30).extend({ q: z.string().trim().min(1).max(60) }), response: page(UserCard),
  handler: async ({ user, query }) => {
    const key = nameKey(query.q);
    const raw = foldText(query.q).replace(/^@/, '');
    const or = [{ username: { $regex: `^${escapeRegex(raw)}` } }];
    if (key) or.push({ nameKey: { $regex: `^${escapeRegex(key)}` } });
    if (/^\d{9}$/.test(query.q)) or.push({ publicId: query.q });
    const filter = { $and: [{ $or: or }, cursorFilter(query.cursor, '_id')], status: { $in: ['active', 'suspended'] }, _id: { $nin: [user._id, ...await blockedIds(user._id)] } };
    const rows = await User.find(filter).sort({ _id: -1 }).limit(query.limit + 1).select('_id').lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await cardsByIds(user._id, items.map((u) => u._id)), nextCursor };
  },
});

const Relation = z.object({
  self: z.boolean(), friend: z.boolean(), blockedByMe: z.boolean(), request: z.enum(['sent', 'received']).nullable(),
  following: z.boolean(), followsMe: z.boolean(), canMessage: z.boolean(),
});
const Profile = UserCard.extend({
  limited: z.boolean().describe('true when privacy hides the details'),
  relation: Relation, coverUrl: z.string().nullable(), bio: z.string(), country: z.string().nullable(), city: z.string().nullable(),
  gender: z.string().nullable(), joinedAt: z.string().nullable(),
  rank: RankView.nullable().describe('given by the team; shown with its moving symbol'),
  stats: z.object({ friends: z.number().nullable(), followers: z.number(), following: z.number(), visits: z.number() }).nullable(),
});

api.route({
  method: 'get', path: '/:id', summary: 'A profile, as far as its privacy allows',
  params: z.object({ id }), response: Profile,
  handler: async ({ user, params }) => {
    const target = await User.findById(params.id).lean();
    if (!target || target.status === 'deleted' || target.status === 'banned') throw new AppError('USER_NOT_FOUND');
    const rel = await relationTo(user._id, params.id);
    // Someone who blocked you looks exactly like someone who does not exist.
    if (rel.blockedMe) throw new AppError('USER_NOT_FOUND');
    const [card] = await cardsByIds(user._id, [params.id]);
    const rank = await rankOf(target._id);
    const { blockedMe, ...relation } = rel;
    relation.canMessage = !rel.self && allows(target, 'messages', rel);
    if (!allows(target, 'profile', rel)) {
      return { ...card, limited: true, relation, rank, coverUrl: null, bio: '', country: null, city: null, gender: null, joinedAt: null, stats: null };
    }
    if (!rel.self) {
      // Re-opening a profile within ten minutes is one visit.
      const fresh = await rateLimit(`visit:${user._id}:${params.id}`, 1, 600).then(() => true, () => false);
      if (fresh) await ProfileVisit.updateOne({ owner: params.id, visitor: user._id }, { $inc: { count: 1 }, $set: { lastAt: new Date() } }, { upsert: true });
    }
    const [friends, followers, following, visits] = await Promise.all([
      allows(target, 'friendList', rel) ? Friendship.countDocuments({ users: target._id, status: 'accepted' }) : null,
      Follow.countDocuments({ followee: target._id }),
      Follow.countDocuments({ follower: target._id }),
      ProfileVisit.aggregate([{ $match: { owner: target._id } }, { $group: { _id: null, n: { $sum: '$count' } } }]),
    ]);
    return {
      ...card, limited: false, relation, rank, coverUrl: target.coverUrl, bio: target.bio, country: target.country, city: target.city,
      gender: allows(target, 'gender', rel) ? target.gender : null, joinedAt: target.createdAt,
      stats: { friends, followers, following, visits: visits[0]?.n ?? 0 },
    };
  },
});
