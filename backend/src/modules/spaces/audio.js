import mongoose from 'mongoose';
import { z } from 'zod';
import express, { Router } from 'express';
import { AccessToken, RoomServiceClient, WebhookReceiver } from 'livekit-server-sdk';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { env } from '../../config/env.js';
import { isDuplicate, logger, sameId } from '../../lib/infra.js';
import { emitTo, emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { notify } from '../notifications/notifications.service.js';
import { track } from '../engagement/engagement.js';
import { UserCard, publicCards } from '../users/users.dto.js';
import { rooms } from './rooms.js';
import { User } from '../users/user.model.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const sessionSchema = new Schema({
  room: { type: oid, required: true }, host: oid, status: { type: String, enum: ['live', 'ended'], default: 'live' },
  seats: [new Schema({ n: Number, user: { type: oid, default: null }, locked: { type: Boolean, default: false }, muted: { type: Boolean, default: false }, since: Date }, { _id: false })], // twenty at most
  charm: { type: Schema.Types.Mixed, default: {} }, // user id → coins of gifts received during this session
  silenced: { type: Schema.Types.Mixed, default: {} }, // user id → until when their microphone stays muted by a moderator
  speakerLimitSeconds: { type: Number, default: 0 }, peak: { type: Number, default: 0 }, endedAt: Date,
}, { timestamps: true, collection: 'room_audio_sessions' });
sessionSchema.index({ room: 1 }, { unique: true, partialFilterExpression: { status: 'live' } });
export const AudioSession = mongoose.model('RoomAudioSession', sessionSchema);

const participantSchema = new Schema({ session: { type: oid, required: true }, user: { type: oid, required: true }, present: { type: Boolean, default: true }, hand: { type: Boolean, default: false }, invitedSeat: { type: Number, default: null }, banned: { type: Boolean, default: false }, joinedAt: Date }, { timestamps: true, collection: 'audio_participants' });
participantSchema.index({ session: 1, user: 1 }, { unique: true });
participantSchema.index({ session: 1, present: 1 });
const Participant = mongoose.model('AudioParticipant', participantSchema);

const seatEventSchema = new Schema({ session: oid, user: oid, by: oid, event: String, seat: Number }, { timestamps: { createdAt: true, updatedAt: false }, collection: 'audio_seat_events' });
seatEventSchema.index({ session: 1, _id: 1 });
const SeatEvent = mongoose.model('AudioSeatEvent', seatEventSchema);

/** LiveKit carries the sound. The phone can never give itself the right to speak: only this server can. */
let client;
const svc = () => { client ??= new RoomServiceClient(env.LIVEKIT_URL.replace(/^ws/, 'http'), env.LIVEKIT_API_KEY, env.LIVEKIT_API_SECRET); return client; };
const lkRoom = (sessionId) => `audio-${sessionId}`;
export const livekit = {
  configured: () => Boolean(env.LIVEKIT_URL && env.LIVEKIT_API_KEY && env.LIVEKIT_API_SECRET),
  async token(sessionId, user, canPublish) {
    const t = new AccessToken(env.LIVEKIT_API_KEY, env.LIVEKIT_API_SECRET, { identity: String(user._id), name: user.displayName, ttl: '10m' });
    t.addGrant({ roomJoin: true, room: lkRoom(sessionId), canSubscribe: true, canPublish, canPublishData: false });
    return t.toJwt();
  },
  allow: async (sessionId, userId, canPublish) => svc().updateParticipant(lkRoom(sessionId), String(userId), undefined, { canPublish, canSubscribe: true, canPublishData: false }),
  remove: async (sessionId, userId) => svc().removeParticipant(lkRoom(sessionId), String(userId)),
  close: async (sessionId) => svc().deleteRoom(lkRoom(sessionId)),
  receive: (body, auth) => new WebhookReceiver(env.LIVEKIT_API_KEY, env.LIVEKIT_API_SECRET).receive(body, auth),
};
/** Our database decides; a phone that is not connected yet simply gets its right from the next token. */
const tryMedia = (promise) => promise.catch((err) => logger.warn({ err: err.message }, 'livekit call failed'));

const SeatDto = z.object({ n: z.number(), user: UserCard.nullable(), locked: z.boolean(), muted: z.boolean(), since: z.string().nullable(), charm: z.number().describe('coins of gifts this person received during the session') });
const StateDto = z.object({ id: z.string(), roomId: z.string(), hostId: z.string(), startedAt: z.string(), speakerLimitSeconds: z.number(), seats: z.array(SeatDto), listeners: z.number(), hands: z.array(UserCard) });
async function toState(s) {
  const [hands, present] = await Promise.all([Participant.find({ session: s._id, hand: true, present: true }).sort({ updatedAt: 1 }).limit(50).distinct('user'), Participant.countDocuments({ session: s._id, present: true })]);
  const cards = await publicCards([...s.seats.map((x) => x.user), ...hands]);
  return {
    id: String(s._id), roomId: String(s.room), hostId: String(s.host), startedAt: s.createdAt, speakerLimitSeconds: s.speakerLimitSeconds, listeners: Math.max(0, present - s.seats.filter((x) => x.user).length),
    seats: s.seats.map((x) => ({ n: x.n, user: cards.get(String(x.user)) ?? null, locked: x.locked, muted: x.muted, since: x.since ?? null, charm: x.user ? Number(s.charm?.[String(x.user)] ?? 0) : 0 })), hands: hands.map((h) => cards.get(String(h))).filter(Boolean),
  };
}
export const tellAudio = (sessionId) => tell(sessionId);
const tell = async (sessionId) => { const s = await AudioSession.findById(sessionId).lean(); emitTo(rooms.channel(s.room), 'audio:state', JSON.parse(JSON.stringify(await toState(s)))); };
const liveIn = async (roomId) => { const s = await AudioSession.findOne({ room: roomId, status: 'live' }).lean(); if (!s) throw new AppError('AUDIO_NOT_LIVE'); return s; };
const seatOf = (s, userId) => s.seats.find((x) => sameId(x.user, userId));
/** A moderator muted this person's microphone for a while: sitting again does not open it. */
const silencedNow = (s, userId) => new Date(s.silenced?.[String(userId)] ?? 0) > new Date();

/** Takes a seat in one step: two people can never end up on the same one, nor one person on two. */
async function sit(session, userId, seat, by) {
  const free = session.seats.filter((x) => !x.user && !x.locked).map((x) => x.n);
  for (const n of seat ? [seat] : free) {
    const done = await AudioSession.findOneAndUpdate(
      { _id: session._id, status: 'live', seats: { $elemMatch: { n, user: null, locked: false } }, 'seats.user': { $ne: userId } },
      { $set: { 'seats.$[s].user': userId, 'seats.$[s].since': new Date(), 'seats.$[s].muted': silencedNow(session, userId) } }, { arrayFilters: [{ 's.n': n }] },
    );
    if (done) {
      await Participant.updateOne({ session: session._id, user: userId }, { hand: false, invitedSeat: null, present: true }, { upsert: true });
      await SeatEvent.create({ session: session._id, user: userId, by, event: 'sit', seat: n });
      await tryMedia(livekit.allow(session._id, userId, !silencedNow(session, userId)));
      await tell(session._id);
      return n;
    }
  }
  throw new AppError('SEAT_TAKEN');
}
async function stand(session, userId, by, event = 'stand') {
  const before = await AudioSession.findOneAndUpdate({ _id: session._id, 'seats.user': userId }, { $set: { 'seats.$[s].user': null, 'seats.$[s].since': null, 'seats.$[s].muted': false } }, { arrayFilters: [{ 's.user': userId }] }).lean();
  const seat = before && seatOf(before, userId);
  if (!seat) return false;
  await SeatEvent.create({ session: session._id, user: userId, by, event, seat: seat.n });
  await tryMedia(livekit.allow(session._id, userId, false));
  const minutes = Math.floor((Date.now() - seat.since) / 60_000);
  if (minutes > 0) await track(userId, 'audioMinutes', minutes);
  return true;
}
async function depart(session, userId) {
  await stand(session, userId, userId);
  await Participant.updateOne({ session: session._id, user: userId }, { present: false, hand: false, invitedSeat: null });
  await tell(session._id);
}
export async function endSession(session, by) {
  const done = await AudioSession.findOneAndUpdate({ _id: session._id, status: 'live' }, { status: 'ended', endedAt: new Date() }).lean();
  if (!done) return;
  for (const s of done.seats) if (s.user) { const m = Math.floor((Date.now() - s.since) / 60_000); if (m > 0) await track(s.user, 'audioMinutes', m); }
  await Participant.updateMany({ session: session._id }, { present: false, hand: false, invitedSeat: null });
  await rooms.Space.updateOne({ _id: session.room }, { audioLive: false });
  emitTo(rooms.channel(session.room), 'audio:ended', { roomId: String(session.room) });
  await SeatEvent.create({ session: session._id, by, event: 'end' });
  await tryMedia(livekit.close(session._id));
}
rooms.hooks.leave = async (room, userId) => {
  const s = await AudioSession.findOne({ room: room._id, status: 'live' }).lean();
  if (!s || !await Participant.exists({ session: s._id, user: userId, present: true })) return;
  await depart(s, userId);
  await tryMedia(livekit.remove(s._id, userId));
};
rooms.hooks.remove = async (room) => { const s = await AudioSession.findOne({ room: room._id, status: 'live' }).lean(); if (s) await endSession(s); };

const api = createApi('Audio Rooms', '/api/v1/rooms/:id/audio');
export default api;
const byId = z.object({ id });
const byUser = z.object({ id, userId: id });
const Joined = z.object({ state: StateDto, url: z.string(), token: z.string() });
async function staff(user, roomId) { const { space } = await rooms.enter(user._id, roomId, { action: 'audio' }); return { space, session: await liveIn(space._id) }; }
async function ticket(session, user) {
  const p = await Participant.findOne({ session: session._id, user: user._id }).lean();
  if (p?.banned) throw new AppError('SPACE_BANNED');
  await Participant.updateOne({ session: session._id, user: user._id }, { $set: { present: true }, $setOnInsert: { joinedAt: new Date() } }, { upsert: true });
  const fresh = await AudioSession.findById(session._id).lean();
  await AudioSession.updateOne({ _id: session._id }, { $max: { peak: await Participant.countDocuments({ session: session._id, present: true }) } });
  const seat = seatOf(fresh, user._id);
  await tell(session._id);
  return { state: await toState(fresh), url: env.LIVEKIT_URL ?? '', token: await livekit.token(session._id, user, Boolean(seat && !seat.muted)) };
}

api.route({ method: 'get', path: '/', summary: 'The live session, or null', params: byId, response: StateDto.nullable(), handler: async ({ user, params }) => { await rooms.enter(user._id, params.id, { read: true }); const s = await AudioSession.findOne({ room: params.id, status: 'live' }).lean(); return s && toState(s); } });
api.route({
  method: 'post', path: '/start', summary: 'Start a live session; the host takes seat 1', params: byId, body: z.object({ seats: z.number().int().min(2).max(20).optional(), speakerLimitSeconds: z.number().int().min(0).max(7200).default(0) }), response: Joined,
  handler: async ({ user, params, body }) => {
    const { audio } = await getSettings();
    if (!livekit.configured() || !audio.enabled) throw new AppError('AUDIO_NOT_CONFIGURED');
    const { space } = await rooms.enter(user._id, params.id, { action: 'audio' });
    const count = Math.min(body.seats ?? space.seatCount ?? audio.defaultSeats, audio.maxSeats);
    let session;
    try {
      session = (await AudioSession.create({ room: space._id, host: user._id, speakerLimitSeconds: body.speakerLimitSeconds, seats: Array.from({ length: count }, (_, i) => ({ n: i + 1 })) })).toObject();
    } catch (err) { if (isDuplicate(err)) throw new AppError('CONFLICT'); throw err; }
    await rooms.Space.updateOne({ _id: space._id }, { audioLive: true });
    await sit(session, user._id, 1, user._id);
    await rooms.systemMessage(space, user._id, 'audio_started');
    const members = await rooms.Member.find({ space: space._id, state: 'active', silent: false, user: { $ne: user._id } }).sort({ _id: -1 }).limit(1000).distinct('user');
    for (const m of members) await notify({ user: m, kind: 'audio', actor: user._id, data: { event: 'audio_started', route: `/rooms/${space._id}`, name: space.name } });
    return ticket(session, user);
  },
});
api.route({ method: 'post', path: '/end', summary: 'End the session for everyone', params: byId, response: ok, handler: async ({ user, params }) => { const { session, space } = await staff(user, params.id); await endSession(session, user._id); await rooms.systemMessage(space, user._id, 'audio_ended'); return OK; } });
api.route({
  method: 'post', path: '/join', summary: 'Join as a listener; call again for a fresh token', description: 'The token lasts ten minutes and allows speaking only for someone who holds a seat.', limit: [60, 60], params: byId, response: Joined,
  handler: async ({ user, params }) => { if (!livekit.configured()) throw new AppError('AUDIO_NOT_CONFIGURED'); await rooms.enter(user._id, params.id); return ticket(await liveIn(params.id), user); },
});
api.route({ method: 'post', path: '/leave', summary: 'Leave the session', params: byId, response: ok, handler: async ({ user, params }) => { await depart(await liveIn(params.id), user._id); return OK; } });
api.route({ method: 'post', path: '/stand', summary: 'Leave my seat and keep listening', params: byId, response: ok, handler: async ({ user, params }) => { const s = await liveIn(params.id); await stand(s, user._id, user._id); await tell(s._id); return OK; } });
api.route({
  method: 'put', path: '/hand', summary: 'Raise or lower my hand', limit: [30, 60], params: byId, body: z.object({ raised: z.boolean() }), response: ok,
  handler: async ({ user, params, body }) => {
    const { member } = await rooms.enter(user._id, params.id);
    if (member.mutedUntil > new Date()) throw new AppError('SPACE_MUTED');
    const s = await liveIn(params.id);
    if (seatOf(s, user._id)) throw new AppError('CONFLICT');
    if (!(await Participant.updateOne({ session: s._id, user: user._id, present: true, banned: false }, { hand: body.raised })).matchedCount) throw new AppError('NOT_MEMBER');
    await tell(s._id);
    return OK;
  },
});
for (const yes of [true, false]) {
  api.route({
    method: 'post', path: `/hands/:userId/${yes ? 'accept' : 'reject'}`, summary: `${yes ? 'Accept' : 'Reject'} a raised hand`, params: byUser, response: ok,
    handler: async ({ user, params }) => {
      const { session } = await staff(user, params.id);
      if (!await Participant.exists({ session: session._id, user: params.userId, hand: true, present: true })) throw new AppError('NOT_FOUND');
      if (yes) { await sit(session, params.userId, null, user._id); await notify({ user: params.userId, kind: 'audio', data: { event: 'audio_accepted', route: `/rooms/${params.id}` } }); } else { await Participant.updateOne({ session: session._id, user: params.userId }, { hand: false }); await tell(session._id); }
      emitToUser(params.userId, 'audio:hand', { roomId: params.id, accepted: yes });
      return OK;
    },
  });
}
api.route({
  method: 'post', path: '/invite/:userId', summary: 'Invite a listener to a seat', params: byUser, body: z.object({ seat: z.number().int().min(1).max(20).nullable().default(null) }), response: ok,
  handler: async ({ user, params, body }) => {
    const { session, space } = await staff(user, params.id);
    if (!(await Participant.updateOne({ session: session._id, user: params.userId, present: true, banned: false }, { invitedSeat: body.seat ?? 0 })).matchedCount) throw new AppError('NOT_MEMBER');
    emitToUser(params.userId, 'audio:invite', { roomId: params.id, roomName: space.name, byName: user.displayName, seat: body.seat });
    await notify({ user: params.userId, kind: 'audio', actor: user._id, data: { event: 'audio_invite', route: `/rooms/${params.id}`, name: space.name } });
    return OK;
  },
});
api.route({
  method: 'post', path: '/invite-reply', summary: 'Accept or refuse an invitation to speak', params: byId, body: z.object({ accept: z.boolean() }), response: ok,
  handler: async ({ user, params, body }) => {
    const s = await liveIn(params.id);
    const p = await Participant.findOneAndUpdate({ session: s._id, user: user._id, invitedSeat: { $ne: null }, banned: false }, { invitedSeat: null }).lean();
    if (!p) throw new AppError('NOT_FOUND');
    if (body.accept) await sit(s, user._id, p.invitedSeat || null, user._id);
    return OK;
  },
});
api.route({
  method: 'put', path: '/seats/:seat/lock', summary: 'Lock or unlock a seat', params: z.object({ id, seat: z.coerce.number().int().min(1).max(20) }), body: z.object({ locked: z.boolean() }), response: ok,
  handler: async ({ user, params, body }) => { const { session } = await staff(user, params.id); await AudioSession.updateOne({ _id: session._id }, { $set: { 'seats.$[s].locked': body.locked } }, { arrayFilters: [{ 's.n': params.seat }] }); await tell(session._id); return OK; },
});
/** Staff act only on people below them, exactly as in the room itself. */
async function overSpeaker(user, params) {
  const { session, space } = await staff(user, params.id);
  const [{ member: a }, b] = await Promise.all([rooms.enter(user._id, params.id), rooms.getMember(params.id, params.userId)]);
  if (!sameId(user._id, params.userId) && sameId(space.owner, params.userId)) throw new AppError('OWNER_PROTECTED');
  if (!sameId(user._id, params.userId) && rooms.rank(b) >= rooms.rank(a)) throw new AppError('FORBIDDEN');
  return { session, space };
}
api.route({
  method: 'put', path: '/speakers/:userId', summary: 'Mute or allow a speaker (for some minutes, if given), or move them to another seat',
  params: byUser, body: z.object({ muted: z.boolean().optional(), minutes: z.number().int().min(1).max(1440).optional().describe('with muted: the microphone stays shut this long, even after leaving the seat and sitting again'), seat: z.number().int().min(1).max(20).optional() }), response: ok,
  handler: async ({ user, params, body }) => {
    const { session, space } = await overSpeaker(user, params);
    if (!seatOf(session, params.userId)) throw new AppError('NOT_FOUND');
    if (body.muted !== undefined) {
      const until = body.muted && body.minutes ? new Date(Date.now() + body.minutes * 60_000) : null;
      await AudioSession.updateOne({ _id: session._id }, { $set: { 'seats.$[s].muted': body.muted, [`silenced.${params.userId}`]: until } }, { arrayFilters: [{ 's.user': new mongoose.Types.ObjectId(params.userId) }] });
      await tryMedia(livekit.allow(session._id, params.userId, !body.muted));
      await SeatEvent.create({ session: session._id, user: params.userId, by: user._id, event: body.muted ? 'mute' : 'unmute' });
      if (until) {
        const who = await User.findById(params.userId).select('displayName').lean();
        await rooms.systemMessage(space, user._id, 'mic_silenced', { name: who?.displayName ?? '', byName: user.displayName, minutes: body.minutes });
      }
    }
    if (body.seat) {
      if (session.seats.find((x) => x.n === body.seat && !x.user && !x.locked) === undefined) throw new AppError('SEAT_TAKEN');
      await stand(session, params.userId, user._id, 'move');
      await sit(await liveIn(params.id), params.userId, body.seat, user._id);
    } else await tell(session._id);
    return OK;
  },
});
api.route({
  method: 'post', path: '/speakers/:userId/remove', summary: 'Take someone off the stage; with ban, out of this session', params: byUser, body: z.object({ ban: z.boolean().default(false) }), response: ok,
  handler: async ({ user, params, body }) => {
    const { session, space } = await overSpeaker(user, params);
    const was = await stand(session, params.userId, user._id, 'removed');
    if (body.ban) { await Participant.updateOne({ session: session._id, user: params.userId }, { banned: true, present: false, hand: false, invitedSeat: null }, { upsert: true }); await tryMedia(livekit.remove(session._id, params.userId)); }
    if (was) await notify({ user: params.userId, kind: 'audio', data: { event: 'audio_removed', route: `/rooms/${params.id}`, name: space.name } });
    emitToUser(params.userId, 'audio:removed', { roomId: params.id, banned: body.ban });
    await rooms.log(space, user._id, body.ban ? 'audioBan' : 'audioRemove', params.userId);
    await tell(session._id);
    return OK;
  },
});
api.route({ method: 'patch', path: '/', summary: 'Set the time limit for each speaker (0 = none)', params: byId, body: z.object({ speakerLimitSeconds: z.number().int().min(0).max(7200) }), response: ok, handler: async ({ user, params, body }) => { const { session } = await staff(user, params.id); await AudioSession.updateOne({ _id: session._id }, body); await tell(session._id); return OK; } });

/** Enforces speaking time and the longest session. Runs every ten seconds. */
export async function superviseAudio(now = Date.now()) {
  const { maxSessionMinutes } = (await getSettings()).audio;
  let n = 0;
  for (const s of await AudioSession.find({ status: 'live' }).limit(1000).lean()) {
    if (now - s.createdAt > maxSessionMinutes * 60_000) { await endSession(s); n += 1; continue; }
    if (!s.speakerLimitSeconds) continue;
    const over = s.seats.filter((x) => x.user && !sameId(x.user, s.host) && now - x.since > s.speakerLimitSeconds * 1000);
    for (const x of over) { await stand(s, x.user, null, 'time'); n += 1; }
    if (over.length) await tell(s._id);
  }
  return n;
}

export const livekitWebhook = Router();
livekitWebhook.post('/livekit', express.raw({ type: '*/*', limit: '256kb' }), async (req, res) => {
  if (!livekit.configured()) throw new AppError('AUDIO_NOT_CONFIGURED');
  const event = await livekit.receive(req.body.toString(), req.get('authorization')).catch(() => { throw new AppError('FORBIDDEN'); });
  const sessionId = /^audio-([a-f0-9]{24})$/.exec(event.room?.name ?? '')?.[1];
  const userId = event.participant?.identity;
  const session = sessionId && await AudioSession.findOne({ _id: sessionId, status: 'live' }).lean();
  if (session && userId) {
    if (event.event === 'participant_left') await depart(session, userId); // the phone lost its connection
    // Someone removed may still hold a token for a few minutes: send them out again.
    if (event.event === 'participant_joined' && await Participant.exists({ session: session._id, user: userId, banned: true })) await tryMedia(livekit.remove(sessionId, userId));
  }
  res.json({ ok: true });
});

// A gift in a room counts for the person's charm on the stage, while the session lasts.
rooms.onGift.push(async (space, _user, target, row) => {
  const s = await AudioSession.findOneAndUpdate({ room: space._id, status: 'live' }, { $inc: { [`charm.${target._id}`]: row.total } }).select('_id seats').lean();
  if (s?.seats.some((x) => sameId(x.user, target._id))) await tell(s._id);
});

/** Runs every few seconds: a microphone muted for a while opens again by itself when the time is up. */
export async function liftSilence(now = new Date()) {
  for (const s of await AudioSession.find({ status: 'live', silenced: { $exists: true, $ne: {} } }).select('room seats silenced').limit(500).lean()) {
    for (const [userId, until] of Object.entries(s.silenced ?? {})) {
      if (!until || new Date(until) > now) continue;
      const seat = s.seats.find((x) => sameId(x.user, userId));
      await AudioSession.updateOne({ _id: s._id }, { $unset: { [`silenced.${userId}`]: 1 } });
      if (seat?.muted) {
        await AudioSession.updateOne({ _id: s._id }, { $set: { 'seats.$[s].muted': false } }, { arrayFilters: [{ 's.user': new mongoose.Types.ObjectId(userId) }] });
        await tryMedia(livekit.allow(s._id, userId, true));
      }
      await tell(s._id);
    }
  }
}
