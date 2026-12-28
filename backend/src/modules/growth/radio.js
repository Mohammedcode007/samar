import crypto from 'node:crypto';
import net from 'node:net';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { logger, redis, sameId } from '../../lib/infra.js';
import { containsWord } from '../../lib/names.js';
import { emitTo } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { rooms } from '../spaces/rooms.js';

/**
 * The room radio: members put links of songs (mp3, m4a, aac, ogg, or an online radio stream) in a queue. Every
 * phone plays the same song from the same second, straight from the link: the server stores the link and the
 * time it began, never the sound, and no sound passes through Socket.IO. People keep talking on the stage.
 */
const api = createApi('Room radio', '/api/v1/radio');
export default api;
const byId = z.object({ id });

// ---------- Radio ----------
const AUDIO = /\.(mp3|m4a|aac|ogg|oga|opus|wav|flac)$/i;
const isPrivateHost = (host) => {
  const h = host.replace(/^\[|\]$/g, '').toLowerCase();
  if (h === 'localhost' || h.endsWith('.local') || h.endsWith('.internal') || !h.includes('.') && !net.isIP(h)) return true;
  if (net.isIPv4(h)) return /^(10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(h);
  if (net.isIPv6(h)) return h === '::1' || h.startsWith('fc') || h.startsWith('fd') || h.startsWith('fe80');
  return false;
};

/** A link people can play: https, a public host, and not on the blocked list. Returns the clean link and a title. */
export function radioLink(value, blocked = []) {
  let u;
  try { u = new URL(value.trim()); } catch { return null; }
  if (u.protocol !== 'https:' || u.username || u.password || isPrivateHost(u.hostname)) return null;
  const text = u.toString();
  if (blocked.some((d) => text.toLowerCase().includes(d.toLowerCase()))) return null;
  const file = decodeURIComponent(u.pathname.split('/').pop() ?? '');
  const audioFile = AUDIO.test(file);
  const name = audioFile ? file.replace(AUDIO, '').replace(/[_+.-]+/g, ' ').trim() : '';
  return { url: text, title: name.slice(0, 80) || u.hostname, stream: !audioFile };
}

const Track = z.object({ id: z.string(), url: z.string(), title: z.string(), byId: z.string(), byName: z.string(), stream: z.boolean(), seconds: z.number().nullable() });
const RadioDto = z.object({ roomId: z.string(), now: Track.nullable(), position: z.number().describe('seconds into the song, at the time `serverNow`'), serverNow: z.number(), queue: z.array(Track) });
const toTrack = (t) => ({ id: t.id, url: t.url, title: t.title, byId: String(t.byId), byName: t.byName ?? '', stream: Boolean(t.stream), seconds: t.seconds ?? null });
export const toRadio = (room) => {
  const r = room.radio;
  return { roomId: String(room._id), now: r?.now ? toTrack(r.now) : null, position: r?.now ? Math.max(0, (Date.now() - r.startedAt) / 1000) : 0, serverNow: Date.now(), queue: (r?.queue ?? []).map(toTrack) };
};
const tellRadio = (room) => emitTo(rooms.channel(room._id), 'radio:update', toRadio(room));
const say = (space, key, value) => rooms.systemMessage(space, null, key, value);

async function radioRights(userId, roomId) {
  const { space, member } = await rooms.enter(userId, roomId);
  const { radio: lively, music } = await getSettings();
  if (!lively.enabled || !music.enabled) throw new AppError('NOT_AVAILABLE');
  const staff = rooms.can(space, member, 'audio');
  return { space, member, staff, lively };
}

/** The next song in the queue starts for everyone, or the radio goes quiet. `expect` makes it safe to call twice. */
export async function nextTrack(roomId, expect) {
  const room = await rooms.Space.findById(roomId).select('radio').lean();
  const r = room?.radio;
  if (!r?.now || (expect && r.now.id !== expect)) return room;
  const [next, ...rest] = r.queue ?? [];
  const radio = next ? { now: next, startedAt: Date.now(), queue: rest } : null;
  const after = await rooms.Space.findOneAndUpdate({ _id: roomId, 'radio.now.id': r.now.id }, { radio }, { returnDocument: 'after' }).lean();
  if (!after) return rooms.Space.findById(roomId).select('radio').lean(); // someone else moved it first
  tellRadio(after);
  if (next) await say(after, 'radio_now', { title: next.title, byName: next.byName });
  return after;
}

/** Runs every few seconds: a song whose length is known moves on when it ends, even if every phone is asleep. */
export async function advanceRadio(now = Date.now()) {
  const { radio: lively } = await getSettings();
  for (const r of await rooms.Space.find({ 'radio.now': { $ne: null } }).select('radio').limit(500).lean()) {
    const length = r.radio.now.seconds ? r.radio.now.seconds * 1000 + 3000 : lively.radioStreamMinutes * 60_000;
    if (now >= r.radio.startedAt + length) await nextTrack(r._id, r.radio.now.id).catch((err) => logger.warn({ err }, 'next radio track'));
  }
}

api.route({ method: 'get', path: '/rooms/:id/radio', summary: 'What the room radio plays now, and what comes next', params: byId, response: RadioDto, handler: async ({ user, params }) => toRadio((await rooms.enter(user._id, params.id, { read: true })).space) });

api.route({
  method: 'post', path: '/rooms/:id/radio', summary: 'Add a song link to the room radio', status: 201, limit: [15, 60],
  description: 'A link to a sound file (mp3, m4a, aac, ogg…) or an online radio stream, over https. Plays at once when the radio is quiet. Follows the room\'s music rule (everyone / staff / off).',
  params: byId, body: z.object({ url: z.string().trim().max(500), title: z.string().trim().max(80).optional() }), response: RadioDto,
  handler: async ({ user, params, body }) => {
    const { space, staff, lively } = await radioRights(user._id, params.id);
    if (space.music === 'off' && !staff) throw new AppError('FORBIDDEN');
    if (space.music === 'staff' && !staff) throw new AppError('FORBIDDEN');
    const { moderation, registration } = await getSettings();
    const link = radioLink(body.url, moderation.blockedDomains);
    if (!link) throw new AppError('RADIO_LINK');
    const title = body.title || link.title;
    if (containsWord(title, registration.bannedWords)) throw new AppError('CONTENT_RESTRICTED');
    const queue = space.radio?.queue ?? [];
    if (queue.length >= lively.radioQueue) throw new AppError('LIMIT_REACHED', { max: lively.radioQueue });
    if (!staff && queue.filter((t) => sameId(t.byId, user._id)).length >= lively.radioPerUser) throw new AppError('LIMIT_REACHED', { max: lively.radioPerUser });
    const track = { id: crypto.randomUUID(), url: link.url, title, byId: user._id, byName: user.displayName, stream: link.stream, seconds: null };
    // Starts now when nothing plays; otherwise waits at the end of the queue. Two adds at once both land.
    let after = await rooms.Space.findOneAndUpdate({ _id: space._id, $or: [{ radio: null }, { 'radio.now': null }] }, { radio: { now: track, startedAt: Date.now(), queue: [] } }, { returnDocument: 'after' }).lean();
    if (after) await say(after, 'radio_now', { title, byName: user.displayName });
    else {
      after = await rooms.Space.findOneAndUpdate({ _id: space._id }, { $push: { 'radio.queue': track } }, { returnDocument: 'after' }).lean();
      await say(after, 'radio_added', { title, byName: user.displayName, place: after.radio.queue.length });
    }
    tellRadio(after);
    return toRadio(after);
  },
});

api.route({
  method: 'post', path: '/rooms/:id/radio/next', summary: 'Go to the next song',
  description: 'Staff and whoever added the song skip at any time. Any listener may report that the song ended; the server believes it only after the song could really have ended.',
  limit: [30, 60], params: byId, body: z.object({ trackId: z.string().max(64), ended: z.boolean().default(false), seconds: z.number().min(1).max(4 * 3600).optional().describe('the length the phone found') }), response: RadioDto,
  handler: async ({ user, params, body }) => {
    const { space, staff } = await radioRights(user._id, params.id);
    const now = space.radio?.now;
    if (!now || now.id !== body.trackId) return toRadio(space);
    const played = (Date.now() - space.radio.startedAt) / 1000;
    const mine = sameId(now.byId, user._id);
    if (!staff && !mine) {
      if (!body.ended) throw new AppError('FORBIDDEN');
      const due = now.seconds ?? body.seconds ?? Infinity;
      if (played < Math.max(15, due - 8)) return toRadio(space);
    }
    return toRadio(await nextTrack(space._id, now.id));
  },
});

api.route({
  method: 'put', path: '/rooms/:id/radio/length', summary: 'The length of the song now playing, as the phone found it (the first answer is kept)',
  limit: [30, 60], params: byId, body: z.object({ trackId: z.string().max(64), seconds: z.number().min(1).max(4 * 3600) }), response: ok,
  handler: async ({ user, params, body }) => {
    const { space } = await rooms.enter(user._id, params.id, { read: true });
    await rooms.Space.updateOne({ _id: space._id, 'radio.now.id': body.trackId, 'radio.now.seconds': null }, { 'radio.now.seconds': Math.round(body.seconds) });
    return OK;
  },
});

api.route({
  method: 'delete', path: '/rooms/:id/radio/:trackId', summary: 'Take a song out of the queue (staff or whoever added it)', params: byId.extend({ trackId: z.string().max(64) }), response: RadioDto,
  handler: async ({ user, params }) => {
    const { space, staff } = await radioRights(user._id, params.id);
    const t = (space.radio?.queue ?? []).find((x) => x.id === params.trackId);
    if (!t) throw new AppError('NOT_FOUND');
    if (!staff && !sameId(t.byId, user._id)) throw new AppError('FORBIDDEN');
    const after = await rooms.Space.findOneAndUpdate({ _id: space._id }, { $pull: { 'radio.queue': { id: params.trackId } } }, { returnDocument: 'after' }).lean();
    tellRadio(after);
    return toRadio(after);
  },
});

api.route({
  method: 'delete', path: '/rooms/:id/radio', summary: 'Turn the radio off and clear the queue (staff)', params: byId, response: ok,
  handler: async ({ user, params }) => {
    const { space, staff } = await radioRights(user._id, params.id);
    if (!staff) throw new AppError('FORBIDDEN');
    const after = await rooms.Space.findOneAndUpdate({ _id: space._id }, { radio: null }, { returnDocument: 'after' }).lean();
    tellRadio(after);
    if (space.radio?.now) await say(after, 'radio_off', { byName: user.displayName });
    return OK;
  },
});

