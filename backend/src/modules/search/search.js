import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, OK, ok, pageQuery } from '../../lib/http.js';
import { redis } from '../../lib/infra.js';
import { containsWord, escapeRegex, foldText, nameKey } from '../../lib/names.js';
import { getSettings } from '../settings/settings.js';
import { Catalog, Item, available, view } from '../catalog/catalog.js';
import { User } from '../users/user.model.js';
import { UserCard, cardsByIds } from '../users/users.dto.js';
import { blockedIds } from '../social/relations.js';
import { rooms } from '../spaces/rooms.js';
import { groups } from '../spaces/groups.js';
import { TweetDto, searchTweets } from '../tweets/tweets.js';

const schema = new mongoose.Schema({ user: mongoose.Schema.Types.ObjectId, q: String, at: Date }, { collection: 'search_history' });
schema.index({ user: 1, q: 1 }, { unique: true });
schema.index({ at: 1 }, { expireAfterSeconds: 90 * 86400 });
const History = mongoose.model('SearchHistory', schema);

/** Each kind searches only what this person may already open; nothing private can appear. */
const kinds = {
  users: async (user, q) => {
    const rows = await User.find({ status: 'active', _id: { $nin: [user._id, ...await blockedIds(user._id)] }, $or: [...(nameKey(q) ? [{ nameKey: { $regex: `^${escapeRegex(nameKey(q))}` } }] : []), { username: { $regex: `^${escapeRegex(foldText(q).replace(/^@/, ''))}` } }, { publicId: q }] }).sort({ lastSeenAt: -1 }).limit(15).distinct('_id');
    return cardsByIds(user._id, rows);
  },
  rooms: async (user, q) => rooms.toSpaces(user._id, await rooms.Space.find({ status: 'active', listed: true, nameKey: { $regex: escapeRegex(nameKey(q) || '\u0000') } }).sort({ memberCount: -1 }).limit(15).lean()),
  groups: async (user, q) => groups.toSpaces(user._id, await groups.Space.find({ status: 'active', _id: { $in: await groups.Member.find({ user: user._id, state: 'active' }).distinct('space') }, nameKey: { $regex: escapeRegex(nameKey(q) || '\u0000') } }).limit(15).lean()),
  tweets: async (user, q) => (await searchTweets(user, q, { limit: 15 })).items,
  products: (_u, q) => named('products', q), badges: (_u, q) => named('badges', q, { active: true, archived: false }), stickers: (_u, q) => named('sticker-packs', q, { active: true, archived: false }),
};
const named = async (key, q, base = available()) => { const re = { $regex: escapeRegex(q), $options: 'i' }; return (await Catalog[key].find({ $and: [base, { $or: [{ nameAr: re }, { nameEn: re }] }] }).limit(15).lean()).map(view); };

const api = createApi('Search', '/api/v1/search');
export default api;
const Results = z.object({ users: z.array(UserCard), rooms: z.array(rooms.SpaceDto), groups: z.array(groups.SpaceDto), tweets: z.array(TweetDto), products: z.array(Item), badges: z.array(Item), stickers: z.array(Item) }).partial();
api.route({
  method: 'get', path: '/', summary: 'Search everything, or one kind', description: 'Messages have their own search inside chats, rooms and groups.', limit: [60, 60],
  query: z.object({ q: z.string().trim().min(2).max(60), type: z.enum(Object.keys(kinds)).optional() }), response: Results,
  handler: async ({ user, query }) => {
    const { q, type } = query;
    await History.updateOne({ user: user._id, q }, { at: new Date() }, { upsert: true });
    const key = foldText(q);
    if (key.length >= 3 && !containsWord(q, (await getSettings()).registration.bannedWords)) {
      const day = `trend:${new Date().toISOString().slice(0, 10)}`;
      // One person counts once a day per word, so nobody can push a word up alone.
      if (await redis.set(`${day}:${user._id}:${key}`, '1', 'EX', 86400, 'NX')) await redis.multi().zincrby(day, 1, key).expire(day, 2 * 86400).exec();
    }
    const picked = type ? [type] : Object.keys(kinds);
    return Object.fromEntries(await Promise.all(picked.map(async (k) => [k, await kinds[k](user, q)])));
  },
});
api.route({
  method: 'get', path: '/ideas', summary: 'Recent, trending and suggested searches', query: pageQuery().pick({}), response: z.object({ recent: z.array(z.string()), trending: z.array(z.string()), suggested: z.array(z.string()) }),
  handler: async ({ user }) => {
    const [recent, trending, big] = await Promise.all([History.find({ user: user._id }).sort({ at: -1 }).limit(10).lean(), redis.zrevrangebyscore(`trend:${new Date().toISOString().slice(0, 10)}`, '+inf', 3, 'LIMIT', 0, 10), rooms.Space.find({ status: 'active', listed: true }).sort({ memberCount: -1 }).limit(5).lean()]);
    return { recent: recent.map((r) => r.q), trending, suggested: big.map((r) => r.name) };
  },
});
api.route({ method: 'delete', path: '/history', summary: 'Clear my search history', response: ok, handler: async ({ user }) => { await History.deleteMany({ user: user._id }); return OK; } });
