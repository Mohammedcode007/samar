import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, pairKey, redis, sameId } from '../../lib/infra.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { dropPresenceWatchers, emitToUser } from '../../lib/bus.js';
import { onlineSet } from '../../realtime/presence.js';
import { getSettings } from '../settings/settings.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap, cardsByIds } from '../users/users.dto.js';
import { Block, Follow, Friendship, allows, blockedIds, friendIds, otherOf, relationTo, relationsFor, Hidden, unseenIds } from './relations.js';
import { rooms } from '../spaces/rooms.js';

const api = createApi('Friends', '/api/v1/social');
export default api;
const byId = z.object({ id });

async function target(me, userId) {
  if (sameId(me, userId)) throw new AppError('CANNOT_TARGET_SELF');
  const user = await User.findOne({ _id: userId, status: { $in: ['active', 'suspended'] } }).lean();
  const rel = await relationTo(me, userId);
  if (!user || rel.blockedMe) throw new AppError('USER_NOT_FOUND');
  if (rel.blockedByMe) throw new AppError('PRIVACY_RESTRICTED');
  return { user, rel };
}

const tell = (userId, change) => emitToUser(userId, 'friend:update', change);

async function accept(me, requester) {
  const { social } = await getSettings();
  for (const who of [me, requester]) {
    if (await Friendship.countDocuments({ users: who, status: 'accepted' }) >= social.maxFriends) throw new AppError('FRIEND_LIMIT');
  }
  const done = await Friendship.findOneAndUpdate(
    { pair: pairKey(me, requester), status: 'pending', requester },
    { status: 'accepted', acceptedAt: new Date() },
  );
  if (!done) throw new AppError('NOT_FOUND');
  await notify({ user: requester, kind: 'friend_accept', actor: me });
  tell(requester, { userId: me, state: 'friend' });
  tell(me, { userId: requester, state: 'friend' });
}

api.route({
  method: 'post', path: '/friends/:id', summary: 'Send a friend request',
  description: 'If that person already asked you, this accepts their request.',
  params: byId, response: z.object({ state: z.enum(['sent', 'friend']) }),
  handler: async ({ user, params }) => {
    const { rel } = await target(user._id, params.id);
    if (rel.friend) return { state: 'friend' };
    if (rel.request === 'sent') return { state: 'sent' };
    if (rel.request === 'received') {
      await accept(user._id, params.id);
      return { state: 'friend' };
    }
    const { social } = await getSettings();
    await rateLimit(`friendreq:${user._id}`, social.requestsPerDay, 86400);
    try {
      await Friendship.create({ pair: pairKey(user._id, params.id), users: [user._id, params.id], requester: user._id });
    } catch (err) {
      if (!isDuplicate(err)) throw err;
      // Both pressed "add" at the same moment.
      const now = await relationTo(user._id, params.id);
      if (now.request === 'received') await accept(user._id, params.id);
      return { state: now.request === 'sent' ? 'sent' : 'friend' };
    }
    await notify({ user: params.id, kind: 'friend_request', actor: user._id });
    tell(params.id, { userId: user._id, state: 'received' });
    return { state: 'sent' };
  },
});

api.route({
  method: 'post', path: '/friends/:id/accept', summary: 'Accept a request', params: byId, response: ok,
  handler: async ({ user, params }) => {
    await target(user._id, params.id);
    await accept(user._id, params.id);
    return OK;
  },
});

api.route({
  method: 'delete', path: '/friends/:id', summary: 'Reject, cancel, or unfriend',
  description: 'Removes whatever exists between you: an incoming request, an outgoing one, or the friendship.',
  params: byId, response: ok,
  handler: async ({ user, params }) => {
    const gone = await Friendship.findOneAndDelete({ pair: pairKey(user._id, params.id) });
    if (!gone) throw new AppError('NOT_FOUND');
    tell(params.id, { userId: user._id, state: 'none' });
    // Friends-only presence must stop right away for the former friend.
    dropPresenceWatchers(user._id);
    dropPresenceWatchers(params.id);
    return OK;
  },
});

async function friendPage(viewer, filter, query, me) {
  const rows = await Friendship.find({ ...filter, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
  const { items, nextCursor } = paginate(rows, query.limit, '_id');
  return { items: await cardsByIds(viewer, items.map((f) => otherOf(f.users, me))), nextCursor };
}

api.route({
  method: 'get', path: '/requests', summary: 'Pending friend requests',
  query: pageQuery().extend({ box: z.enum(['incoming', 'outgoing']).default('incoming') }), response: page(UserCard),
  handler: ({ user, query }) => friendPage(user._id, {
    users: user._id, status: 'pending', requester: query.box === 'outgoing' ? user._id : { $ne: user._id },
  }, query, user._id),
});

api.route({
  method: 'get', path: '/friends/online', summary: 'Friends online now (respects their privacy)', response: z.array(UserCard),
  handler: async ({ user }) => {
    const online = await onlineSet(await friendIds(user._id));
    return (await cardsByIds(user._id, [...online])).filter((c) => c.online);
  },
});

/**
 * People you may know, scored from real signals only: friends in common, the same city, the same country,
 * rooms you both belong to, the same language, and being active lately. Every pick says why it was picked.
 * `seed` turns the order a little (the daily card changes each day) without letting weak picks pass strong ones.
 */
export async function suggestPeople(me, { limit = 20, seed = '' } = {}) {
  const friends = await friendIds(me._id);
  const pending = await Friendship.find({ users: me._id, status: 'pending' }).select('users').lean();
  const skip = [me._id, ...friends, ...pending.map((f) => otherOf(f.users, me._id)), ...await blockedIds(me._id)];
  const skipSet = new Set(skip.map(String));
  const weekAgo = new Date(Date.now() - 7 * 864e5);
  const recent = { status: 'active', botRole: null, lastSeenAt: { $gt: new Date(Date.now() - 30 * 864e5) } };
  const myRooms = await rooms.Member.find({ user: me._id, state: 'active' }).sort({ updatedAt: -1 }).limit(20).distinct('space');
  const [near, sameCity, sameCountry, roommates] = await Promise.all([
    friends.length ? Friendship.aggregate([
      { $match: { users: { $in: friends.slice(0, 500) }, status: 'accepted' } },
      { $unwind: '$users' },
      { $match: { users: { $nin: skip } } },
      { $group: { _id: '$users', mutual: { $sum: 1 } } },
      { $sort: { mutual: -1 } },
      { $limit: 60 },
    ]) : [],
    me.city && me.country ? User.find({ ...recent, _id: { $nin: skip }, country: me.country, city: me.city }).sort({ lastSeenAt: -1 }).limit(40).select('_id').lean() : [],
    me.country ? User.find({ ...recent, _id: { $nin: skip }, country: me.country, lastSeenAt: { $gt: weekAgo } }).sort({ lastSeenAt: -1 }).limit(80).select('_id').lean() : [],
    myRooms.length ? rooms.Member.aggregate([
      { $match: { space: { $in: myRooms }, state: 'active', user: { $nin: skip } } },
      { $group: { _id: '$user', rooms: { $sum: 1 } } },
      { $sort: { rooms: -1 } },
      { $limit: 80 },
    ]) : [],
  ]);
  const mutual = new Map(near.map((n) => [String(n._id), n.mutual]));
  const shared = new Map(roommates.map((r) => [String(r._id), r.rooms]));
  let ids = [...new Set([...near, ...sameCity, ...sameCountry, ...roommates].map((x) => String(x._id)))].filter((x) => !skipSet.has(x));
  if (ids.length < limit) { // a new account with no signals yet: recently active people, speakers of my language first
    const more = await User.find({ ...recent, _id: { $nin: [...skip, ...ids] }, lastSeenAt: { $gt: weekAgo }, 'privacy.profile': 'everyone' }).sort({ lang: me.lang === 'en' ? -1 : 1, lastSeenAt: -1 }).limit(limit * 2).select('_id').lean();
    ids = [...ids, ...more.map((u) => String(u._id))];
  }
  const people = await User.find({ _id: { $in: ids }, status: 'active', botRole: null }).select('country city lang lastSeenAt avatarUrl privacy').lean();
  const jitter = (id) => { let h = 0; for (const ch of `${seed}:${id}`) h = (h * 31 + ch.charCodeAt(0)) | 0; return ((h >>> 0) % 1000) / 1000; };
  const scored = [];
  for (const u of people) {
    const id = String(u._id);
    const m = mutual.get(id) ?? 0;
    // Strangers only when their profile is open to everyone; friends of friends may see a little more.
    if (!m && (u.privacy?.profile ?? 'everyone') !== 'everyone') continue;
    const reasons = [];
    let score = Math.min(m, 10) * 5;
    if (m) reasons.push('mutual');
    if (me.city && u.city && me.country === u.country && u.city.toLowerCase() === me.city.toLowerCase()) { score += 6; reasons.push('city'); }
    else if (me.country && u.country === me.country) { score += 4; reasons.push('country'); }
    const r = shared.get(id) ?? 0;
    if (r) { score += Math.min(r, 3) * 3; reasons.push('rooms'); }
    if (u.lang === me.lang) score += 1;
    if (u.lastSeenAt > new Date(Date.now() - 2 * 864e5)) { score += 2; reasons.push('active'); }
    if (u.avatarUrl) score += 1;
    scored.push({ id, score: score + (seed ? jitter(id) * 3 : 0), mutual: m, rooms: r, reasons });
  }
  scored.sort((a, b) => b.score - a.score);
  const top = scored.slice(0, limit);
  const cards = await cardMap(me._id, top.map((t) => t.id));
  return top.filter((t) => cards.has(t.id)).map((t) => ({ user: cards.get(t.id), mutual: t.mutual, rooms: t.rooms, reasons: t.reasons }));
}

const Suggestion = z.object({ user: UserCard, mutual: z.number(), rooms: z.number().describe('rooms we both belong to'), reasons: z.array(z.enum(['mutual', 'city', 'country', 'rooms', 'active'])) });

api.route({
  method: 'get', path: '/suggestions', summary: 'People you may know', limit: [30, 60],
  description: 'Scored from friends in common, the same city or country, shared rooms, language and recent activity.',
  response: z.array(Suggestion),
  handler: async ({ user }) => suggestPeople(user, { limit: 20 }),
});

/** The day as people in Egypt count it, for the daily card. */
export const dayKey = (at = new Date()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(at);

api.route({
  method: 'get', path: '/daily', summary: 'The daily card: a few people you may like to know, new each day', limit: [30, 60],
  response: z.object({ day: z.string(), people: z.array(Suggestion), waved: z.boolean().describe('"Say hi to all" was used today') }),
  handler: async ({ user }) => {
    const day = dayKey();
    const people = await suggestPeople(user, { limit: (await getSettings()).social.dailyCard, seed: day });
    return { day, people, waved: Boolean(await redis.exists(`wave:day:${user._id}:${day}`)) };
  },
});

api.route({
  method: 'post', path: '/wave', summary: 'Say hi 👋 to one person or to everyone on the daily card',
  description: 'Each person gets a 👋 notice that opens my profile; a wave to the same person goes once a week. With `befriend`, a friend request goes too. Private messages stay end-to-end encrypted, so the server never writes in them.',
  limit: [20, 3600],
  body: z.object({ userIds: z.array(id).min(1).max(12), befriend: z.boolean().default(false) }),
  response: z.object({ waved: z.number(), requested: z.number() }),
  handler: async ({ user, body }) => {
    const { social } = await getSettings();
    if (!social.waves) throw new AppError('NOT_AVAILABLE');
    const day = dayKey();
    const used = await redis.incrby(`wave:count:${user._id}:${day}`, body.userIds.length);
    await redis.expire(`wave:count:${user._id}:${day}`, 2 * 86400);
    if (used > social.wavesPerDay) throw new AppError('RATE_LIMITED', { retryAfter: 3600 });
    const rels = await relationsFor(user._id, body.userIds);
    const owners = new Map((await User.find({ _id: { $in: body.userIds }, status: 'active' }).select('privacy status').lean()).map((u) => [String(u._id), u]));
    let waved = 0; let requested = 0;
    for (const to of new Set(body.userIds.map(String))) {
      const rel = rels.get(to); const owner = owners.get(to);
      if (!rel || !owner || rel.self || rel.blockedByMe || rel.blockedMe) continue;
      let sent = false;
      if (await redis.set(`wave:${user._id}:${to}`, '1', 'EX', 7 * 86400, 'NX')) {
        sent = true;
        await notify({ user: to, kind: 'friend_request', actor: user._id, data: { event: 'wave', route: `/users/${user._id}` } });
        emitToUser(to, 'friend:wave', { userId: String(user._id), name: user.displayName });
        waved++;
      }
      if (body.befriend && !rel.friend && !rel.request) {
        try {
          await rateLimit(`friendreq:${user._id}`, social.requestsPerDay, 86400);
          await Friendship.create({ pair: pairKey(user._id, to), users: [user._id, to], requester: user._id });
          tell(to, { userId: user._id, state: 'received' });
          if (!sent) await notify({ user: to, kind: 'friend_request', actor: user._id });
          requested++;
        } catch (err) { if (err.code === 'RATE_LIMITED') continue; if (!isDuplicate(err)) throw err; }
      }
    }
    if (body.userIds.length > 1) await redis.set(`wave:day:${user._id}:${day}`, '1', 'EX', 2 * 86400);
    return { waved, requested };
  },
});

async function listAccess(viewer, userId) {
  const owner = await User.findById(userId).lean();
  const rel = await relationTo(viewer, userId);
  if (!owner || rel.blockedMe) throw new AppError('USER_NOT_FOUND');
  if (!allows(owner, 'friendList', rel)) throw new AppError('PRIVACY_RESTRICTED');
}

api.route({
  method: 'get', path: '/users/:id/friends', summary: 'Friends of a user (use my id for mine)',
  params: byId, query: pageQuery(), response: page(UserCard),
  handler: async ({ user, params, query }) => {
    await listAccess(user._id, params.id);
    return friendPage(user._id, { users: params.id, status: 'accepted' }, query, params.id);
  },
});

api.route({
  method: 'get', path: '/users/:id/mutual', summary: 'Friends we share', params: byId, response: z.array(UserCard),
  handler: async ({ user, params }) => {
    await listAccess(user._id, params.id);
    const mine = new Set((await friendIds(user._id)).map(String));
    return cardsByIds(user._id, (await friendIds(params.id)).filter((f) => mine.has(String(f))).slice(0, 100));
  },
});

for (const [name, match, pick] of [['followers', 'followee', 'follower'], ['following', 'follower', 'followee']]) {
  api.route({
    method: 'get', path: `/users/:id/${name}`, summary: `List ${name}`,
    params: byId, query: pageQuery(), response: page(UserCard),
    handler: async ({ user, params, query }) => {
      await listAccess(user._id, params.id);
      const rows = await Follow.find({ [match]: params.id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
      const { items, nextCursor } = paginate(rows, query.limit, '_id');
      return { items: await cardsByIds(user._id, items.map((f) => f[pick])), nextCursor };
    },
  });
}

api.route({
  method: 'put', path: '/follow/:id', summary: 'Follow', params: byId, response: ok, limit: [60, 3600],
  handler: async ({ user, params }) => {
    await target(user._id, params.id);
    const { upsertedCount } = await Follow.updateOne({ follower: user._id, followee: params.id }, {}, { upsert: true });
    if (upsertedCount) await notify({ user: params.id, kind: 'follow', actor: user._id });
    return OK;
  },
});

api.route({
  method: 'delete', path: '/follow/:id', summary: 'Unfollow', params: byId, response: ok,
  handler: async ({ user, params }) => {
    await Follow.deleteOne({ follower: user._id, followee: params.id });
    return OK;
  },
});

api.route({
  method: 'get', path: '/unseen', summary: 'Ids of people I blocked or whose messages I hid', response: z.object({ blocked: z.array(z.string()), hidden: z.array(z.string()) }),
  handler: async ({ user }) => { const { blocked, hidden } = await unseenIds(user._id); return { blocked, hidden }; },
});
api.route({
  method: 'get', path: '/hidden', summary: 'People whose messages I hid', query: pageQuery(), response: page(UserCard),
  handler: async ({ user, query }) => {
    const rows = await Hidden.find({ owner: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: [...(await cardMap(user._id, items.map((h) => h.target))).values()], nextCursor };
  },
});
api.route({
  method: 'put', path: '/hidden/:id', summary: 'Hide the messages of a person in rooms and groups, for me only', params: byId, response: ok,
  handler: async ({ user, params }) => {
    if (sameId(user._id, params.id)) throw new AppError('CANNOT_TARGET_SELF');
    if (!await User.exists({ _id: params.id })) throw new AppError('USER_NOT_FOUND');
    await Hidden.updateOne({ owner: user._id, target: params.id }, {}, { upsert: true });
    return OK;
  },
});
api.route({ method: 'delete', path: '/hidden/:id', summary: 'Show the messages of a person again', params: byId, response: ok, handler: async ({ user, params }) => { await Hidden.deleteOne({ owner: user._id, target: params.id }); return OK; } });

api.route({
  method: 'get', path: '/blocks', summary: 'People I blocked', query: pageQuery(), response: page(UserCard),
  handler: async ({ user, query }) => {
    const rows = await Block.find({ blocker: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    const cards = await cardMap(user._id, items.map((b) => b.blocked));
    return { items: [...cards.values()], nextCursor };
  },
});

api.route({
  method: 'put', path: '/blocks/:id', summary: 'Block: ends friendship and follows both ways', params: byId, response: ok,
  handler: async ({ user, params }) => {
    if (sameId(user._id, params.id)) throw new AppError('CANNOT_TARGET_SELF');
    if (!await User.exists({ _id: params.id })) throw new AppError('USER_NOT_FOUND');
    await inTransaction(async (session) => {
      await Block.updateOne({ blocker: user._id, blocked: params.id }, {}, { upsert: true, session });
      await Friendship.deleteOne({ pair: pairKey(user._id, params.id) }, { session });
      await Follow.deleteMany({ $or: [{ follower: user._id, followee: params.id }, { follower: params.id, followee: user._id }] }, { session });
    });
    dropPresenceWatchers(user._id);
    dropPresenceWatchers(params.id);
    tell(params.id, { userId: user._id, state: 'none' });
    return OK;
  },
});

api.route({
  method: 'delete', path: '/blocks/:id', summary: 'Unblock', params: byId, response: ok,
  handler: async ({ user, params }) => {
    await Block.deleteOne({ blocker: user._id, blocked: params.id });
    return OK;
  },
});
