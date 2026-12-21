import mongoose from 'mongoose';
import { AccessToken } from 'livekit-server-sdk';
import { z } from 'zod';
import { env } from '../../config/env.js';
import { AppError } from '../../config/errors.js';
import { createApi, id } from '../../lib/http.js';
import { sameId } from '../../lib/infra.js';
import { emitToUser } from '../../lib/bus.js';
import { notify, queuePush } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { UserCard, publicCards } from '../users/users.dto.js';
import { allows, relationTo } from '../social/relations.js';
import { assertCanMessage, openConversation, systemNote } from './chat.service.js';

/**
 * Voice calls between two people, over LiveKit like the rooms. The server only rings, answers and ends;
 * the voice itself never passes through it. Who may ring whom is the callee's privacy rule "calls".
 */
const RING_MS = 40_000;
const { Schema } = mongoose;
const callSchema = new Schema({
  conversation: Schema.Types.ObjectId, caller: Schema.Types.ObjectId, callee: Schema.Types.ObjectId,
  status: { type: String, enum: ['ringing', 'active', 'ended', 'missed', 'declined', 'cancelled'], default: 'ringing' },
  ringUntil: Date, answeredAt: { type: Date, default: null }, endedAt: { type: Date, default: null }, endedBy: { type: Schema.Types.ObjectId, default: null },
}, { timestamps: true, collection: 'calls' });
callSchema.index({ caller: 1, status: 1 });
callSchema.index({ callee: 1, status: 1 });
callSchema.index({ status: 1, ringUntil: 1 });
export const Call = mongoose.model('Call', callSchema);

const LIVE = ['ringing', 'active'];
const configured = () => Boolean(env.LIVEKIT_URL && env.LIVEKIT_API_KEY && env.LIVEKIT_API_SECRET);
async function ticket(call, user) {
  const t = new AccessToken(env.LIVEKIT_API_KEY, env.LIVEKIT_API_SECRET, { identity: String(user._id), name: user.displayName, ttl: '2h' });
  t.addGrant({ roomJoin: true, room: `call-${call._id}`, canPublish: true, canSubscribe: true, canPublishData: false });
  return { url: env.LIVEKIT_URL, token: await t.toJwt() };
}

const CallDto = z.object({
  id: z.string(), conversationId: z.string(), status: z.string(), outgoing: z.boolean(), peer: UserCard,
  ringUntil: z.string(), answeredAt: z.string().nullable(), endedAt: z.string().nullable(), seconds: z.number(),
});
async function toCall(call, viewerId) {
  const peerId = sameId(call.caller, viewerId) ? call.callee : call.caller;
  const peer = (await publicCards([peerId])).get(String(peerId));
  const seconds = call.answeredAt ? Math.round(((call.endedAt ?? new Date()) - call.answeredAt) / 1000) : 0;
  return { id: call._id, conversationId: call.conversation, status: call.status, outgoing: sameId(call.caller, viewerId), peer, ringUntil: call.ringUntil, answeredAt: call.answeredAt, endedAt: call.endedAt, seconds };
}
const tell = async (call) => {
  for (const who of [call.caller, call.callee]) emitToUser(who, 'call:update', JSON.parse(JSON.stringify(await toCall(call, who))));
};

/** Ends a call once, writes how it went in the chat, and tells both phones. */
async function finish(callId, status, by = null) {
  const call = await Call.findOneAndUpdate({ _id: callId, status: { $in: LIVE } }, { status, endedAt: new Date(), endedBy: by }, { returnDocument: 'after' }).lean();
  if (!call) return null;
  await tell(call);
  const seconds = call.answeredAt ? Math.round((call.endedAt - call.answeredAt) / 1000) : 0;
  const conv = await mongoose.model('PrivateConversation').findById(call.conversation).lean();
  if (conv) await systemNote(conv, call.caller, 'call', { status, seconds, callerId: String(call.caller) });
  if (status === 'missed' || status === 'cancelled') {
    await notify({ user: call.callee, kind: 'call', actor: call.caller, data: { event: 'call_missed', route: `/chats/${call.conversation}` } });
  }
  return call;
}

/** Calls that rang for too long become missed calls. Runs with the other jobs. */
export async function expireCalls(now = new Date()) {
  const late = await Call.find({ status: 'ringing', ringUntil: { $lte: now } }).select('_id').limit(200).lean();
  for (const c of late) await finish(c._id, 'missed');
  // A call nobody ended (both phones lost) closes after four hours.
  const stale = await Call.find({ status: 'active', answeredAt: { $lte: new Date(+now - 4 * 36e5) } }).select('_id').limit(200).lean();
  for (const c of stale) await finish(c._id, 'ended');
  return late.length + stale.length;
}

const api = createApi('Calls', '/api/v1/calls');
export default api;
const byId = z.object({ id });
const Ticket = z.object({ call: CallDto, url: z.string(), token: z.string() });
const mine = async (user, callId) => {
  const call = await Call.findOne({ _id: callId, $or: [{ caller: user._id }, { callee: user._id }] }).lean();
  if (!call) throw new AppError('NOT_FOUND');
  return call;
};

api.route({
  method: 'post', path: '/', summary: 'Ring someone', status: 201, limit: [20, 300],
  description: 'Who may call is the privacy rule `calls` of the person called: everyone, friends (the default) or nobody. Blocking in either way stops it.',
  body: z.object({ userId: id }), response: Ticket,
  handler: async ({ user, body }) => {
    if (!configured()) throw new AppError('CALLS_NOT_CONFIGURED');
    if (sameId(user._id, body.userId)) throw new AppError('CANNOT_TARGET_SELF');
    const peer = await assertCanMessage(user, body.userId);
    if (!allows(peer, 'calls', await relationTo(peer._id, user._id))) throw new AppError('CALL_NOT_ALLOWED');
    // A call that I left ringing or open ends now; the other person must be free.
    for (const old of await Call.find({ status: { $in: LIVE }, $or: [{ caller: user._id }, { callee: user._id }] }).select('_id caller').lean()) {
      await finish(old._id, sameId(old.caller, user._id) ? 'cancelled' : 'ended', user._id);
    }
    if (await Call.exists({ status: { $in: LIVE }, $or: [{ caller: peer._id }, { callee: peer._id }] })) throw new AppError('CALL_BUSY');
    const conv = await openConversation(user, peer._id);
    const call = (await Call.create({ conversation: conv._id, caller: user._id, callee: peer._id, ringUntil: new Date(Date.now() + RING_MS) })).toObject();
    emitToUser(peer._id, 'call:incoming', JSON.parse(JSON.stringify(await toCall(call, peer._id))));
    await queuePush({ user: String(peer._id), kind: 'call', actor: String(user._id), event: 'call_incoming', collapse: `call:${call._id}`, data: { route: `/calls/${call._id}` } });
    return { call: await toCall(call, user._id), ...await ticket(call, user) };
  },
});
api.route({
  method: 'get', path: '/:id', summary: 'One call', params: byId, response: CallDto,
  handler: async ({ user, params }) => toCall(await mine(user, params.id), user._id),
});
api.route({
  method: 'post', path: '/:id/accept', summary: 'Answer', params: byId, response: Ticket,
  handler: async ({ user, params }) => {
    const seen = await mine(user, params.id);
    if (!sameId(seen.callee, user._id)) throw new AppError('FORBIDDEN');
    const call = await Call.findOneAndUpdate({ _id: seen._id, status: 'ringing' }, { status: 'active', answeredAt: new Date() }, { returnDocument: 'after' }).lean();
    if (!call) throw new AppError('CALL_OVER');
    await tell(call);
    return { call: await toCall(call, user._id), ...await ticket(call, user) };
  },
});
api.route({
  method: 'post', path: '/:id/decline', summary: 'Refuse', params: byId, response: CallDto,
  handler: async ({ user, params }) => {
    const seen = await mine(user, params.id);
    if (!sameId(seen.callee, user._id)) throw new AppError('FORBIDDEN');
    if (!await finish(seen._id, 'declined', user._id)) throw new AppError('CALL_OVER');
    return toCall(await Call.findById(seen._id).lean(), user._id);
  },
});
api.route({
  method: 'post', path: '/:id/end', summary: 'Hang up, or stop ringing', params: byId, response: CallDto,
  handler: async ({ user, params }) => {
    const seen = await mine(user, params.id);
    await finish(seen._id, seen.status === 'ringing' ? (sameId(seen.caller, user._id) ? 'cancelled' : 'declined') : 'ended', user._id);
    return toCall(await Call.findById(seen._id).lean(), user._id);
  },
});
