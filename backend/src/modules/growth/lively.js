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
import { Catalog, PARTY_KEYS } from '../catalog/catalog.js';
import { giftPlaces, sendGift, toSent } from '../economy/gifts.js';
import { AudioSession } from '../spaces/audio.js';
import { User } from '../users/user.model.js';
import { idempotencyKey } from '../economy/wallet.js';

/**
 * A room that feels alive.
 *
 * Radio: members put links of songs (mp3, m4a, aac, ogg, or an online radio stream) in a queue. Every phone plays
 * the same song from the same second, straight from the link: the server stores the link and the time it began,
 * never the sound, and no sound passes through Socket.IO. People keep talking on the stage over the music.
 *
 * Hearts: a tap sends hearts that float up on every screen, and fill the room's "heat". When the heat is full,
 * fireworks go off for everyone and it starts again.
 */
const api = createApi('Lively rooms', '/api/v1/lively');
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
  const { lively, music } = await getSettings();
  if (!lively.radio || !music.enabled) throw new AppError('NOT_AVAILABLE');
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
  const { lively } = await getSettings();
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
    if (!link) throw new AppError('LINK_UNAVAILABLE');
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

// ---------- Hearts and heat ----------
const heatKey = (roomId) => `heat:${roomId}`;
const Heat = z.object({ heat: z.number(), goal: z.number() });

api.route({ method: 'get', path: '/rooms/:id/heat', summary: 'How warm the room is now', params: byId, response: Heat, handler: async ({ user, params }) => { const { space } = await rooms.enter(user._id, params.id, { read: true }); return { heat: Number(await redis.get(heatKey(space._id)) ?? 0), goal: (await getSettings()).lively.heatGoal }; } });

api.route({
  method: 'post', path: '/rooms/:id/hearts', summary: 'Send hearts that float on every screen and warm the room',
  description: 'Hearts sent in a short time travel together, so a busy room does not flood the phones. A full heat bar sets off fireworks for everyone.',
  limit: [40, 10], params: byId, body: z.object({ n: z.number().int().min(1).max(10).default(1) }), response: Heat,
  handler: async ({ user, params, body }) => {
    const { space } = await rooms.enter(user._id, params.id);
    const { lively } = await getSettings();
    if (!lively.hearts) throw new AppError('NOT_AVAILABLE');
    const key = heatKey(space._id);
    let heat = await redis.incrby(key, body.n);
    await redis.expire(key, lively.heatMinutes * 60); // a quiet room cools down
    const pend = `hearts:pending:${space._id}`;
    await redis.incrby(pend, body.n);
    await redis.expire(pend, 60);
    if (heat >= lively.heatGoal && await redis.set(`heat:boom:${space._id}`, '1', 'EX', 10, 'NX')) {
      await redis.del(key);
      heat = 0;
      emitTo(rooms.channel(space._id), 'room:fireworks', { roomId: String(space._id), byName: user.displayName });
      await say(space, 'room_fireworks', { byName: user.displayName });
    }
    // One message for the room at most every 600 ms, carrying every heart sent since the last one.
    if (await redis.set(`hearts:tick:${space._id}`, '1', 'PX', 600, 'NX')) {
      const [[, got]] = await redis.multi().get(pend).del(pend).exec();
      const n = Number(got ?? 0);
      if (n > 0) emitTo(rooms.channel(space._id), 'room:hearts', { roomId: String(space._id), n, heat, goal: lively.heatGoal, by: String(user._id) });
    }
    return { heat, goal: lively.heatGoal };
  },
});

// ---------- A gift to every microphone ----------
api.route({
  method: 'post', path: '/rooms/:id/gift-mics', summary: 'Send the same gift to everyone on a microphone at once',
  description: 'One gift each, paid one by one (each with its own idempotency key), shown in the room once for all. If the coins run out half way, those already sent stay sent and the answer says how many.',
  limit: [30, 60], params: byId,
  body: z.object({ giftId: id, quantity: z.number().int().min(1).max(99).default(1), idempotencyKey }),
  response: z.object({ sent: z.number(), total: z.number(), stopped: z.string().nullable().describe('why it stopped early (INSUFFICIENT_COINS…)'), gifts: z.array(z.any()) }),
  handler: async ({ user, params, body }) => {
    const { space } = await rooms.enter(user._id, params.id);
    const session = await AudioSession.findOne({ room: space._id, status: 'live' }).select('seats').lean();
    const to = (session?.seats ?? []).map((x) => x.user).filter((u) => u && !sameId(u, user._id));
    if (!to.length) throw new AppError('MIC_EMPTY');
    const rows = []; const names = []; let stopped = null; let fresh = false;
    for (const target of to) {
      try {
        const { row, target: who, fresh: made } = await sendGift(user, { giftId: body.giftId, toUserId: String(target), quantity: body.quantity, place: { kind: 'room', id: String(space._id) }, idempotencyKey: `${body.idempotencyKey}:${target}` }, { quiet: true });
        rows.push(row);
        fresh ||= made;
        names.push(who?.displayName ?? (await User.findById(target).select('displayName').lean())?.displayName ?? '');
      } catch (err) {
        if (['PRIVACY_RESTRICTED', 'USER_NOT_FOUND', 'NOT_MEMBER'].includes(err.code)) continue; // that one is skipped, the rest still get it
        if (!rows.length) throw err;
        stopped = err.code ?? 'INTERNAL_ERROR';
        break;
      }
    }
    if (!rows.length) throw new AppError('MIC_EMPTY');
    if (fresh) await giftPlaces.room.showAll(user, rows, space._id, names); // a repeated tap shows nothing twice
    return { sent: rows.length, total: rows.reduce((a, r) => a + r.total, 0), stopped, gifts: await toSent(user._id, rows) };
  },
});

// ---------- Celebrations ----------
/** Where each celebration's art and sound come from: what the team uploaded, else the ones that come with Samar. */
export const partyView = (p) => {
  const own = PARTY_KEYS.includes(p.key);
  return {
    key: p.key, nameAr: p.nameAr, nameEn: p.nameEn, icon: p.icon ?? '', color: p.color, color2: p.color2, minutes: p.minutes, staffOnly: p.staffOnly !== false,
    bannerAr: p.bannerAr ?? '', bannerAr2: p.bannerAr2 ?? '', bannerEn: p.bannerEn ?? '', bannerEn2: p.bannerEn2 ?? '',
    art: p.artUrl || (own ? `/art/parties/${p.key}.json` : null),
    loop: p.loopUrl || (own ? `/art/parties/${p.key}-loop.json` : null),
    sound: p.soundUrl || (own ? `asset:party/${p.key}` : null),
  };
};
const PartyDef = z.object({ key: z.string(), nameAr: z.string(), nameEn: z.string(), icon: z.string(), color: z.string(), color2: z.string(), minutes: z.number(), staffOnly: z.boolean(),
  bannerAr: z.string(), bannerAr2: z.string(), bannerEn: z.string(), bannerEn2: z.string(),
  art: z.string().nullable().describe('https link, or a path on this server, of a Lottie, SVG or picture'), loop: z.string().nullable(), sound: z.string().nullable().describe('https link, or asset:party/<key> for the sound in the app') });
const PartyNow = z.object({ kind: z.string(), name: z.string(), byName: z.string(), byId: z.string(), startedAt: z.string(), until: z.string() });
const partyNow = (r) => (r?.party && new Date(r.party.until) > new Date() ? { kind: r.party.kind, name: r.party.name ?? '', byName: r.party.byName ?? '', byId: String(r.party.byId ?? ''), startedAt: r.party.startedAt ?? r.party.until, until: r.party.until } : null);
const partyList = async () => (await Catalog.parties.find({ active: true, archived: false }).sort({ order: 1 }).lean()).map(partyView);

api.route({ method: 'get', path: '/parties', summary: 'The celebrations a room can start, with their art and sound', response: z.array(PartyDef), handler: () => partyList() });
api.route({ method: 'get', path: '/rooms/:id/party', summary: 'The celebration going on in the room now', params: byId, response: PartyNow.nullable(), handler: async ({ user, params }) => partyNow((await rooms.enter(user._id, params.id, { read: true })).space) });

api.route({
  method: 'put', path: '/rooms/:id/party', summary: 'Start a celebration in the room: a big show on every screen, its music, then decorations for a while',
  description: 'A celebration marked for staff needs the right to announce. A new one replaces the one going on. Between two starts in one room there is a short wait (settings).',
  limit: [10, 3600], params: byId,
  body: z.object({ kind: z.string().regex(/^[a-z0-9_]{2,30}$|^none$/), name: z.string().trim().max(30).default('').describe('for whom: a name shown on the banner') }), response: PartyNow.nullable(),
  handler: async ({ user, params, body }) => {
    const { space, member } = await rooms.enter(user._id, params.id);
    const { lively, registration } = await getSettings();
    if (!lively.parties) throw new AppError('NOT_AVAILABLE');
    const staff = rooms.can(space, member, 'announce');
    let party = null;
    if (body.kind === 'none') {
      if (!staff && !sameId(space.party?.byId, user._id)) throw new AppError('FORBIDDEN');
      await rooms.Space.updateOne({ _id: space._id }, { party: null });
    } else {
      const def = await Catalog.parties.findOne({ key: body.kind, active: true, archived: false }).lean();
      if (!def) throw new AppError('NOT_FOUND');
      if (def.staffOnly !== false && !staff) throw new AppError('FORBIDDEN');
      if (body.name && containsWord(body.name, registration.bannedWords)) throw new AppError('CONTENT_RESTRICTED');
      const wait = await redis.pttl(`party:${space._id}`);
      if (wait > 0) throw new AppError('PARTY_WAIT', { retryAfter: Math.ceil(wait / 1000) });
      if (lively.partyGapMinutes) await redis.set(`party:${space._id}`, '1', 'EX', 60 * lively.partyGapMinutes);
      const startedAt = new Date();
      const until = new Date(Date.now() + (def.minutes ?? 30) * 60_000);
      const doc = { kind: def.key, name: body.name, byName: user.displayName, byId: user._id, startedAt, until };
      await rooms.Space.updateOne({ _id: space._id }, { party: doc });
      party = partyNow({ party: doc });
      await say(space, 'party_on', { kind: def.key, name: body.name, byName: user.displayName, partyAr: def.nameAr, partyEn: def.nameEn });
    }
    emitTo(rooms.channel(space._id), 'room:party', { roomId: String(space._id), party: party && JSON.parse(JSON.stringify(party)) });
    emitTo(rooms.channel(space._id), 'room:update', { id: String(space._id) });
    return party;
  },
});

// ---------- The sound board ----------
export const BOARD = ['applause', 'cheer', 'zaghrouta', 'darbuka', 'drumroll', 'rimshot', 'airhorn', 'tada', 'sadtrombone', 'crickets', 'heartbeat', 'kiss', 'boing'];
api.route({
  method: 'post', path: '/rooms/:id/sound', summary: 'Play a sound for everyone in the room: applause, zaghrouta, darbuka…',
  description: 'The room decides who may (everyone, people on the stage, staff, or no one). One sound at a time in a room: one that comes while another plays is not sent.',
  limit: [6, 20], params: byId, body: z.object({ key: z.enum(BOARD) }), response: z.object({ played: z.boolean() }),
  handler: async ({ user, params, body }) => {
    const { space, member } = await rooms.enter(user._id, params.id);
    const { lively } = await getSettings();
    if (!lively.soundboard) throw new AppError('NOT_AVAILABLE');
    const who = space.board ?? 'everyone';
    const staff = rooms.can(space, member, 'audio');
    if (who === 'off' || (who === 'staff' && !staff)) throw new AppError('FORBIDDEN');
    if (who === 'stage' && !staff && !await AudioSession.exists({ room: space._id, status: 'live', 'seats.user': user._id })) throw new AppError('NOT_ON_SEAT');
    if (!await redis.set(`board:${space._id}`, '1', 'PX', lively.soundGapMs, 'NX')) return { played: false };
    emitTo(rooms.channel(space._id), 'room:sound', { roomId: String(space._id), key: body.key, by: String(user._id), byName: user.displayName });
    return { played: true };
  },
});

// ---------- Reactions on the seats ----------
export const REACTIONS = ['😂', '😍', '🥰', '😮', '😢', '😡', '👏', '🔥', '💯', '🎉', '❤️', '👍', '🙏', '😎', '🤣', '🥳', '😘', '🤔'];
api.route({
  method: 'post', path: '/rooms/:id/react', summary: 'A big emoji over my seat for a moment (people on the stage)', limit: [20, 10],
  params: byId, body: z.object({ emoji: z.enum(REACTIONS) }), response: ok,
  handler: async ({ user, params, body }) => {
    const { space } = await rooms.enter(user._id, params.id);
    const on = await AudioSession.exists({ room: space._id, status: 'live', 'seats.user': user._id });
    if (!on) throw new AppError('NOT_ON_SEAT');
    emitTo(rooms.channel(space._id), 'audio:react', { roomId: String(space._id), userId: String(user._id), emoji: body.emoji });
    return OK;
  },
});
