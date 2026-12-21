import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { env } from '../../config/env.js';
import { logger, redis, sameId } from '../../lib/infra.js';
import { foldText } from '../../lib/names.js';
import { getSettings } from '../settings/settings.js';
import { rooms } from '../spaces/rooms.js';
import { tellWatch, toWatch } from './together.js';

/**
 * "شغل اسم الأغنية" or "play song name" in a room: the server finds the song on YouTube with the official Data API
 * and plays it in the room's YouTube player, at the same second for everyone; a card in the chat says which song
 * and who asked for it. Songs asked while one plays wait in a queue. Nothing is downloaded or copied: the song
 * plays from YouTube, in YouTube's own player, as YouTube's terms allow.
 */
export const PLAY = /^\s*(?:شغل|شغّل|تشغيل|play)\s+(.{2,80})$/iu;
export const SKIP = /^\s*(?:تخطي|تخطى|التالي|skip|next)\s*$/iu;

const decode = (s) => s.replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n))).replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>');
/** ISO 8601 durations as YouTube gives them: PT3M45S → 225. */
export const seconds = (iso) => {
  const m = /^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$/.exec(iso ?? '');
  return m ? (Number(m[1] ?? 0) * 86400) + (Number(m[2] ?? 0) * 3600) + (Number(m[3] ?? 0) * 60) + Number(m[4] ?? 0) : 0;
};

async function youtube(q, maxSeconds) {
  const key = env.YOUTUBE_API_KEY;
  if (!key) return { off: true };
  const base = 'https://www.googleapis.com/youtube/v3';
  const found = await fetch(`${base}/search?${new URLSearchParams({ part: 'snippet', type: 'video', videoEmbeddable: 'true', videoCategoryId: '10', safeSearch: 'moderate', maxResults: '5', q, key })}`, { signal: AbortSignal.timeout(8000) });
  if (!found.ok) throw new Error(`youtube search ${found.status}`);
  const items = (await found.json()).items ?? [];
  if (!items.length) return null;
  const ids = items.map((i) => i.id?.videoId).filter(Boolean);
  const details = await fetch(`${base}/videos?${new URLSearchParams({ part: 'contentDetails,status', id: ids.join(','), key })}`, { signal: AbortSignal.timeout(8000) });
  if (!details.ok) throw new Error(`youtube videos ${details.status}`);
  const info = new Map(((await details.json()).items ?? []).map((v) => [v.id, v]));
  for (const item of items) {
    const v = info.get(item.id?.videoId);
    const length = seconds(v?.contentDetails?.duration);
    if (!v || v.status?.embeddable === false || !length || length > maxSeconds) continue;
    const sn = item.snippet ?? {};
    return { video: v.id, title: decode(sn.title ?? '').slice(0, 150), channel: decode(sn.channelTitle ?? '').slice(0, 80), thumb: sn.thumbnails?.high?.url ?? sn.thumbnails?.default?.url ?? null, seconds: length };
  }
  return null;
}

let search = youtube;
/** For tests: a search that does not go to YouTube. */
export const setSongSearch = (fn) => { search = fn ?? youtube; };

/** The answer for a search, kept a week, so a song asked often costs the daily YouTube quota once. */
async function find(q, maxSeconds) {
  const key = `yt:${foldText(q).replace(/\s+/g, ' ').trim()}:${maxSeconds}`;
  const kept = await redis.get(key);
  if (kept) return JSON.parse(kept);
  const song = await search(q, maxSeconds);
  if (song && !song.off) await redis.set(key, JSON.stringify(song), 'EX', 7 * 86400);
  return song;
}

const say = (space, key, value) => rooms.systemMessage(space, null, key, value);

/** Puts a song on the room's player for everyone, from its beginning. */
async function start(space, song) {
  const watch = { video: song.video, playing: true, position: 0, at: Date.now(), by: song.byId, byName: song.byName, title: song.title, seconds: song.seconds, song: true };
  const after = await rooms.Space.findByIdAndUpdate(space._id, { watch }, { returnDocument: 'after' }).lean();
  tellWatch(after);
  return after;
}

/** When the song on the player ends (or is skipped): the next one in the queue, or the player closes. */
export async function nextSong(space) {
  const fresh = await rooms.Space.findOneAndUpdate({ _id: space._id }, { $pop: { songs: -1 } }, { returnDocument: 'before' }).lean();
  const next = fresh?.songs?.[0];
  if (next) {
    await start(space, next);
    await say(space, 'song_next', { title: next.title, byName: next.byName });
    return;
  }
  const after = await rooms.Space.findOneAndUpdate({ _id: space._id, 'watch.song': true }, { watch: null }, { returnDocument: 'after' }).lean();
  if (after) tellWatch(after);
}

/** Runs every few seconds: rooms whose song has ended go on to the next. */
export async function advanceSongs(now = Date.now()) {
  for (const r of await rooms.Space.find({ 'watch.song': true, 'watch.playing': true }).select('watch songs').limit(500).lean()) {
    const ends = r.watch.at + Math.max(0, r.watch.seconds - r.watch.position) * 1000 + 2500;
    if (now >= ends) await nextSong(r).catch((err) => logger.warn({ err }, 'next song'));
  }
}

async function play(space, user, q) {
  const { music } = await getSettings();
  const fresh = await rooms.Space.findById(space._id).lean();
  const member = await rooms.getMember(space._id, user._id);
  if (!music.enabled || !(await getSettings()).together.watch || fresh.music === 'off') return say(space, 'song_closed', { byName: user.displayName });
  if (fresh.music === 'staff' && !rooms.can(fresh, member, 'audio')) return say(space, 'song_staff', { byName: user.displayName });
  const hour = await redis.incr(`songs:${user._id}`);
  if (hour === 1) await redis.expire(`songs:${user._id}`, 3600);
  if (hour > music.perUserHour) return say(space, 'song_wait', { byName: user.displayName });
  if ((fresh.songs?.length ?? 0) >= music.maxQueue) return say(space, 'song_full', { byName: user.displayName });

  let found;
  try {
    found = await find(q, music.maxMinutes * 60);
  } catch (err) {
    logger.warn({ err }, 'song search');
    return say(space, 'song_error', { byName: user.displayName, query: q });
  }
  if (found?.off) return say(space, 'song_off', { byName: user.displayName });
  if (!found) return say(space, 'song_none', { byName: user.displayName, query: q });

  const song = { ...found, byId: String(user._id), byName: user.displayName, query: q };
  const playing = fresh.watch && (!fresh.watch.song || Date.now() < fresh.watch.at + Math.max(0, (fresh.watch.seconds ?? 0) - fresh.watch.position) * 1000);
  let place = 0;
  if (playing) {
    const after = await rooms.Space.findOneAndUpdate({ _id: space._id }, { $push: { songs: song } }, { returnDocument: 'after' }).lean();
    place = after.songs.length;
    tellWatch(after);
  } else {
    await start(space, song);
  }
  const card = await rooms.persist(space, null, { type: 'song', text: song.title, song: { ...song, place } });
  await rooms.broadcast(space, 'message:new', card);
}

async function skip(space, user) {
  const fresh = await rooms.Space.findById(space._id).lean();
  if (!fresh.watch?.song) return;
  const member = await rooms.getMember(space._id, user._id);
  if (!sameId(fresh.watch.by, user._id) && !rooms.can(fresh, member, 'audio')) return;
  await nextSong(fresh);
}

// Read after every text in a room. The search runs beside the message, so sending never waits for YouTube.
export const pending = new Set();
rooms.onMessage.push(async (space, user, message) => {
  if (message.type !== 'text') return;
  const text = message.text ?? '';
  const asked = PLAY.exec(text);
  const job = asked ? play(space, user, asked[1].trim()) : SKIP.test(text) ? skip(space, user) : null;
  if (!job) return;
  const p = job.catch((err) => logger.warn({ err }, 'room music')).finally(() => pending.delete(p));
  pending.add(p);
});

const api = createApi('Music', '/api/v1/music');
export default api;
const Song = z.object({ video: z.string(), title: z.string(), channel: z.string(), thumb: z.string().nullable(), seconds: z.number(), byId: z.string(), byName: z.string() });
api.route({
  method: 'get', path: '/rooms/:id', summary: 'The song on the room player and the ones waiting', params: z.object({ id }),
  response: z.object({ now: z.any(), queue: z.array(Song) }),
  handler: async ({ user, params }) => {
    const { space } = await rooms.enter(user._id, params.id, { read: true });
    return { now: toWatch(space), queue: (space.songs ?? []).map(({ query, ...s }) => ({ thumb: null, channel: '', ...s })) };
  },
});
api.route({
  method: 'post', path: '/rooms/:id/skip', summary: 'Go on to the next song (staff, or whoever asked for this one)', params: z.object({ id }), response: ok,
  handler: async ({ user, params }) => {
    const { space, member } = await rooms.enter(user._id, params.id, { read: true });
    if (!space.watch?.song) throw new AppError('NOT_FOUND');
    if (!sameId(space.watch.by, user._id) && !rooms.can(space, member, 'audio')) throw new AppError('FORBIDDEN');
    await nextSong(space);
    return OK;
  },
});
