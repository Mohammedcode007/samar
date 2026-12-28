import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, pairKey, sameId } from '../../lib/infra.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { dropPresenceWatchers, emitToUser } from '../../lib/bus.js';
import { onlineSet } from '../../realtime/presence.js';
import { getSettings } from '../settings/settings.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap, cardsByIds } from '../users/users.dto.js';
import { Block, Follow, Friendship, allows, blockedIds, friendIds, otherOf, relationTo, Hidden, unseenIds } from './relations.js';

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

api.route({
  method: 'get', path: '/suggestions', summary: 'People you may know', limit: [30, 60],
  description: 'Friends of friends first, then recently active people from the same country.',
  response: z.array(z.object({ user: UserCard, mutual: z.number() })),
  handler: async ({ user }) => {
    const friends = await friendIds(user._id);
    const pending = await Friendship.find({ users: user._id, status: 'pending' }).lean();
    const skip = [user._id, ...friends, ...pending.map((f) => otherOf(f.users, user._id)), ...await blockedIds(user._id)];
    const near = friends.length ? await Friendship.aggregate([
      { $match: { users: { $in: friends.slice(0, 500) }, status: 'accepted' } },
      { $unwind: '$users' },
      { $match: { users: { $nin: skip } } },
      { $group: { _id: '$users', mutual: { $sum: 1 } } },
      { $sort: { mutual: -1 } },
      { $limit: 20 },
    ]) : [];
    const found = near.map((n) => n._id);
    const filler = found.length < 20 ? await User.find({
      _id: { $nin: [...skip, ...found] }, status: 'active', ...(user.country && { country: user.country }),
      'privacy.profile': 'everyone',
    }).sort({ lastSeenAt: -1 }).limit(20 - found.length).select('_id').lean() : [];
    const mutual = new Map(near.map((n) => [String(n._id), n.mutual]));
    const ids = [...found, ...filler.map((u) => u._id)];
    const active = new Set((await User.distinct('_id', { _id: { $in: ids }, status: 'active' })).map(String));
    return (await cardsByIds(user._id, ids)).filter((c) => active.has(c.id)).map((c) => ({ user: c, mutual: mutual.get(c.id) ?? 0 }));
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
