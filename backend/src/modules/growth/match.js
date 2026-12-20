import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { env } from '../../config/env.js';
import { isDuplicate, logger, pairKey, sameId } from '../../lib/infra.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { emitToUser } from '../../lib/bus.js';
import { isOnline } from '../../realtime/presence.js';
import { getSettings } from '../settings/settings.js';
import { livekit } from '../spaces/audio.js';
import { Block, Friendship } from '../social/relations.js';
import { onTick } from '../play/games.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { User } from '../users/user.model.js';

/**
 * A short voice call between two adults who do not know each other. Neither is named before it starts, both can
 * leave at any second, and they become friends only when both say so. Reports use the normal reports.
 */
const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const Queue = mongoose.model('MatchQueue', new Schema({ user: { type: oid, required: true, unique: true }, at: { type: Date, default: Date.now, expires: 120 } }, { collection: 'match_queue' }));
const schema = new Schema({ users: [oid], pair: String, likes: { type: [oid], default: [] }, status: { type: String, enum: ['live', 'ended'], default: 'live' }, endsAt: Date }, { timestamps: true, collection: 'voice_matches' });
schema.index({ status: 1, endsAt: 1 }); schema.index({ pair: 1, createdAt: -1 }); schema.index({ users: 1, status: 1 });
schema.index({ createdAt: 1 }, { expireAfterSeconds: 90 * 86400 });
const Match = mongoose.model('VoiceMatch', schema);
const roomOf = (m) => `match-${m._id}`;

async function state(user, m) {
  const other = m.users.find((u) => !sameId(u, user._id));
  return { id: String(m._id), endsAt: +m.endsAt, now: Date.now(), url: env.LIVEKIT_URL ?? '', token: await livekit.token(roomOf(m), user, true), liked: m.likes.some((u) => sameId(u, user._id)), user: (await cardMap(user._id, [other])).get(String(other)) };
}
async function finish(m, why) {
  if (!(await Match.updateOne({ _id: m._id, status: 'live' }, { status: 'ended' })).modifiedCount) return;
  for (const u of m.users) emitToUser(u, 'match:end', { id: String(m._id), why });
  await livekit.close(roomOf(m)).catch((err) => logger.warn({ err: err.message }, 'livekit call failed'));
}
let last = 0;
onTick.push(async () => { if (Date.now() - last < 1000) return; last = Date.now(); for (const m of await Match.find({ status: 'live', endsAt: { $lte: new Date() } }).limit(100).lean()) await finish(m, 'time'); });

const api = createApi('Voice matching', '/api/v1/match');
export default api;
const Live = z.object({ id: z.string(), endsAt: z.number(), now: z.number(), url: z.string(), token: z.string(), liked: z.boolean(), user: UserCard });
api.route({ method: 'get', path: '/', summary: 'Is it open, and am I in a call?', response: z.object({ enabled: z.boolean(), minutes: z.number(), live: Live.nullable() }), handler: async ({ user }) => { const { match } = await getSettings(); const m = await Match.findOne({ users: user._id, status: 'live', endsAt: { $gt: new Date() } }).lean(); return { enabled: match.enabled && livekit.configured(), minutes: match.minutes, live: m && livekit.configured() ? await state(user, m) : null }; } });
api.route({
  method: 'post', path: '/join', summary: 'Look for someone to talk to; repeat every minute while waiting', limit: [20, 60], body: z.object({ adult: z.literal(true).describe('I am 18 or older') }), response: z.object({ waiting: z.boolean(), live: Live.nullable() }),
  handler: async ({ user }) => {
    const { match } = await getSettings();
    if (!match.enabled) throw new AppError('NOT_AVAILABLE');
    if (!livekit.configured()) throw new AppError('AUDIO_NOT_CONFIGURED');
    const now = await Match.findOne({ users: user._id, status: 'live' }).lean();
    if (now) return { waiting: false, live: await state(user, now) };
    const [blocks, today] = await Promise.all([Block.find({ $or: [{ blocker: user._id }, { blocked: user._id }] }).lean(), Match.find({ users: user._id, createdAt: { $gt: new Date(Date.now() - 864e5) } }).lean()]);
    if (today.length >= match.perDay) throw new AppError('LIMIT_REACHED', { max: match.perDay });
    const skip = [user._id, ...blocks.flatMap((b) => [b.blocker, b.blocked]), ...today.flatMap((m) => m.users)];
    await Queue.deleteOne({ user: user._id });
    for (;;) {
      const other = await Queue.findOneAndDelete({ user: { $nin: skip } }, { sort: { at: 1 } }).lean();
      if (!other) break;
      const peer = await isOnline(other.user) && await User.findOne({ _id: other.user, status: 'active' }).lean();
      if (!peer) continue;
      await rateLimit(`match:${user._id}`, 10, 60);
      const m = (await Match.create({ users: [user._id, peer._id], pair: pairKey(user._id, peer._id), endsAt: new Date(Date.now() + match.minutes * 60_000) })).toObject();
      emitToUser(peer._id, 'match:found', JSON.parse(JSON.stringify(await state(peer, m))));
      return { waiting: false, live: await state(user, m) };
    }
    await Queue.updateOne({ user: user._id }, { at: new Date() }, { upsert: true });
    return { waiting: true, live: null };
  },
});
api.route({ method: 'post', path: '/leave', summary: 'Stop looking, or end the call', response: ok, handler: async ({ user }) => { await Queue.deleteOne({ user: user._id }); for (const m of await Match.find({ users: user._id, status: 'live' }).lean()) await finish(m, 'left'); return OK; } });
api.route({
  method: 'post', path: '/:id/like', summary: 'I want to stay in touch; when both say it, we are friends', params: z.object({ id }), response: z.object({ friends: z.boolean() }),
  handler: async ({ user, params }) => {
    const m = await Match.findOneAndUpdate({ _id: params.id, users: user._id, createdAt: { $gt: new Date(Date.now() - 36e5) } }, { $addToSet: { likes: user._id } }, { returnDocument: 'after' }).lean();
    if (!m) throw new AppError('NOT_FOUND');
    if (m.likes.length < 2) return { friends: false };
    try { await Friendship.updateOne({ pair: m.pair }, { $set: { status: 'accepted', acceptedAt: new Date() }, $setOnInsert: { users: m.users, requester: m.users[0] } }, { upsert: true }); } catch (err) { if (!isDuplicate(err)) throw err; }
    for (const u of m.users) { const other = m.users.find((x) => !sameId(x, u)); emitToUser(u, 'friend:update', { userId: String(other), state: 'friend' }); emitToUser(u, 'match:friends', { id: String(m._id), userId: String(other) }); }
    return { friends: true };
  },
});
