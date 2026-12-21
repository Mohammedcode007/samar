import { Router } from 'express';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { isDuplicate, pairKey, sameId } from '../../lib/infra.js';
import { containsWord } from '../../lib/names.js';
import { emitTo, emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { notify } from '../notifications/notifications.service.js';
import { relationTo } from '../social/relations.js';
import { rooms } from '../spaces/rooms.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { hereIds } from '../spaces/here.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;

// ---------- Bonds: two people who show each other on their profiles ----------
const bondSchema = new Schema({ pair: { type: String, required: true, unique: true }, users: [oid], by: oid, kind: { type: String, enum: ['duo', 'friends', 'siblings'] }, state: { type: String, enum: ['asked', 'active'], default: 'asked' }, since: Date }, { timestamps: true, collection: 'bonds' });
bondSchema.index({ users: 1, state: 1 });
export const Bond = mongoose.model('Bond', bondSchema);
const MAX_BONDS = 5;
const BondDto = z.object({ id: z.string(), kind: z.string(), state: z.string(), mine: z.boolean().describe('I asked for it'), user: UserCard, since: z.string().nullable(), days: z.number() });
async function toBonds(viewer, owner, rows) {
  const other = (b) => b.users.find((u) => !sameId(u, owner));
  const cards = await cardMap(viewer, rows.map(other));
  return rows.filter((b) => cards.has(String(other(b)))).map((b) => ({ id: b._id, kind: b.kind, state: b.state, mine: sameId(b.by, owner), user: cards.get(String(other(b))), since: b.since ?? null, days: b.since ? Math.floor((Date.now() - b.since) / 864e5) + 1 : 0 }));
}
/** My other half, when they are in the same room now: their names enter together. */
export async function partnerIn(userId, roomId) {
  const b = await Bond.findOne({ users: userId, kind: 'duo', state: 'active' }).lean();
  const other = b?.users.find((u) => !sameId(u, userId));
  if (!other || !(await hereIds(roomId)).includes(String(other))) return null;
  return { id: String(other), name: (await User.findById(other).select('displayName').lean())?.displayName ?? '' };
}
/** One pair has one bond, and one person has one "duo" and five bonds in all. */
async function room4(userId, kind) {
  const mine = await Bond.find({ users: userId, state: 'active' }).select('kind').lean();
  if (mine.length >= MAX_BONDS || (kind === 'duo' && mine.some((b) => b.kind === 'duo'))) throw new AppError('LIMIT_REACHED', { max: kind === 'duo' ? 1 : MAX_BONDS });
}
const api = createApi('Together', '/api/v1/together');
export default api;
const byId = z.object({ id });
api.route({ method: 'get', path: '/bonds', summary: 'My bonds, and the ones that wait for an answer', response: z.array(BondDto), handler: async ({ user }) => toBonds(user._id, user._id, await Bond.find({ users: user._id }).sort({ state: 1, since: 1 }).lean()) });
api.route({ method: 'get', path: '/bonds/:id', summary: 'Bonds on a profile', params: byId, response: z.array(BondDto), handler: async ({ user, params }) => toBonds(user._id, params.id, await Bond.find({ users: params.id, state: 'active' }).sort({ since: 1 }).lean()) });
api.route({
  method: 'post', path: '/bonds/:id', summary: 'Ask a friend for a bond', limit: [20, 3600], params: byId, body: z.object({ kind: z.enum(['duo', 'friends', 'siblings']) }), response: ok,
  handler: async ({ user, params, body }) => {
    if (!(await getSettings()).together.bonds) throw new AppError('NOT_AVAILABLE');
    if (sameId(user._id, params.id)) throw new AppError('CANNOT_TARGET_SELF');
    if (!(await relationTo(user._id, params.id)).friend) throw new AppError('PRIVACY_RESTRICTED');
    await room4(user._id, body.kind);
    try { await Bond.create({ pair: pairKey(user._id, params.id), users: [user._id, params.id], by: user._id, kind: body.kind }); } catch (err) { if (isDuplicate(err)) throw new AppError('CONFLICT'); throw err; }
    await notify({ user: params.id, kind: 'friend_request', actor: user._id, data: { event: 'bond_request', route: '/bonds' } });
    return OK;
  },
});
api.route({
  method: 'post', path: '/bonds/:id/accept', summary: 'Accept a bond', params: byId, response: ok,
  handler: async ({ user, params }) => {
    const b = await Bond.findOne({ _id: params.id, users: user._id, state: 'asked', by: { $ne: user._id } }).lean();
    if (!b) throw new AppError('NOT_FOUND');
    for (const u of b.users) await room4(u, b.kind);
    await Bond.updateOne({ _id: b._id, state: 'asked' }, { state: 'active', since: new Date() });
    await notify({ user: b.by, kind: 'friend_accept', actor: user._id, data: { event: 'bond_accepted', route: '/bonds' } });
    for (const u of b.users) emitToUser(u, 'bond:update', { id: String(b._id) });
    return OK;
  },
});
api.route({ method: 'delete', path: '/bonds/:id', summary: 'Refuse, take back or end a bond', params: byId, response: ok, handler: async ({ user, params }) => { const b = await Bond.findOneAndDelete({ _id: params.id, users: user._id }).lean(); if (!b) throw new AppError('NOT_FOUND'); for (const u of b.users) emitToUser(u, 'bond:update', { id: String(b._id) }); return OK; } });

// ---------- Meets: a room announces when it gathers ----------
const meetSchema = new Schema({ room: { type: oid, required: true }, by: oid, title: String, note: { type: String, default: '' }, at: { type: Date, required: true }, waiting: { type: [oid], default: [] }, count: { type: Number, default: 0 }, told: { type: Boolean, default: false } }, { timestamps: true, collection: 'room_meets' });
meetSchema.index({ at: 1 }); meetSchema.index({ room: 1, at: 1 });
const Meet = mongoose.model('RoomMeet', meetSchema);
const MeetDto = z.object({ id: z.string(), roomId: z.string(), roomName: z.string(), roomImage: z.string().nullable(), title: z.string(), note: z.string(), at: z.string(), count: z.number(), mine: z.boolean(), started: z.boolean(), mayDelete: z.boolean() });
async function toMeets(viewer, rows, manage = false) {
  const places = new Map((await rooms.Space.find({ _id: { $in: rows.map((m) => m.room) }, status: 'active' }).select('name imageUrl').lean()).map((r) => [String(r._id), r]));
  return rows.filter((m) => places.has(String(m.room))).map((m) => { const r = places.get(String(m.room)); return { id: m._id, roomId: m.room, roomName: r.name, roomImage: r.imageUrl, title: m.title, note: m.note, at: m.at, count: m.count, mine: m.waiting.some((u) => sameId(u, viewer)), started: m.at <= new Date(), mayDelete: manage || sameId(m.by, viewer) }; });
}
const soon = () => ({ at: { $gt: new Date(Date.now() - 2 * 36e5) } });
api.route({
  method: 'get', path: '/meets', summary: 'Coming meets: of my rooms first, then of open rooms', response: z.array(MeetDto),
  handler: async ({ user }) => {
    const mine = (await rooms.Member.find({ user: user._id, state: 'active' }).distinct('space')).map(String);
    const open = (await rooms.Space.find({ status: 'active', listed: true, joinMode: 'open' }).sort({ lastMessageAt: -1 }).limit(500).distinct('_id')).map(String);
    const rows = await Meet.find({ room: { $in: [...new Set([...mine, ...open])] }, ...soon() }).sort({ at: 1 }).limit(60).lean();
    const own = new Set(mine);
    return (await toMeets(user._id, rows)).sort((a, b) => own.has(String(b.roomId)) - own.has(String(a.roomId)) || a.at - b.at).slice(0, 30);
  },
});
api.route({ method: 'get', path: '/rooms/:id/meets', summary: 'Meets of a room', params: byId, response: z.array(MeetDto), handler: async ({ user, params }) => { const { space, member } = await rooms.enter(user._id, params.id, { read: true }); return toMeets(user._id, await Meet.find({ room: space._id, ...soon() }).sort({ at: 1 }).limit(30).lean(), rooms.rank(member) >= 4); } });
api.route({
  method: 'post', path: '/rooms/:id/meets', summary: 'Announce a meet (administrators)', status: 201, limit: [20, 3600], params: byId, body: z.object({ title: z.string().trim().min(2).max(80), note: z.string().trim().max(300).default(''), at: z.iso.datetime() }), response: MeetDto,
  handler: async ({ user, params, body }) => {
    const { space } = await rooms.enter(user._id, params.id, { action: 'announce' });
    const { together, registration } = await getSettings();
    if (!together.meets) throw new AppError('NOT_AVAILABLE');
    const at = new Date(body.at);
    if (at < new Date() || at > new Date(Date.now() + 60 * 864e5)) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'at', message: 'within the next 60 days' }] });
    if (containsWord(`${body.title} ${body.note}`, registration.bannedWords)) throw new AppError('CONTENT_RESTRICTED');
    if (await Meet.countDocuments({ room: space._id, told: false }) >= 10) throw new AppError('LIMIT_REACHED', { max: 10 });
    const m = (await Meet.create({ ...body, at, room: space._id, by: user._id, waiting: [user._id], count: 1 })).toObject();
    await rooms.announce(space, user._id, 'meet', null, { title: body.title, at: body.at });
    return (await toMeets(user._id, [m]))[0];
  },
});
api.route({
  method: 'put', path: '/meets/:id/remind', summary: 'Remind me, or not', limit: [60, 60], params: byId, body: z.object({ on: z.boolean() }), response: ok,
  handler: async ({ user, params, body }) => {
    const m = await Meet.findById(params.id).lean();
    if (!m) throw new AppError('NOT_FOUND');
    await rooms.enter(user._id, m.room, { read: true });
    if (body.on) await Meet.updateOne({ _id: m._id, waiting: { $ne: user._id }, count: { $lt: 5000 } }, { $push: { waiting: user._id }, $inc: { count: 1 } });
    else await Meet.updateOne({ _id: m._id, waiting: user._id }, { $pull: { waiting: user._id }, $inc: { count: -1 } });
    return OK;
  },
});
api.route({
  method: 'delete', path: '/meets/:id', summary: 'Cancel a meet', params: byId, response: ok,
  handler: async ({ user, params }) => { const m = await Meet.findById(params.id).lean(); if (!m) throw new AppError('NOT_FOUND'); const { member } = await rooms.enter(user._id, m.room); if (!sameId(m.by, user._id) && rooms.rank(member) < 4) throw new AppError('FORBIDDEN'); await Meet.deleteOne({ _id: m._id }); return OK; },
});
/** Tells everyone who waits for a meet that it starts now. */
export async function startMeets(now = new Date()) {
  for (const m of await Meet.find({ told: false, at: { $lte: now } }).limit(100).lean()) {
    if (!(await Meet.updateOne({ _id: m._id, told: false }, { told: true })).modifiedCount) continue;
    const space = await rooms.getSpace(m.room).catch(() => null);
    if (!space) continue;
    for (const u of m.waiting) await notify({ user: u, kind: 'meet', data: { event: 'meet_start', name: space.name, text: m.title, route: `/rooms/${space._id}` } });
    await rooms.announce(space, m.by, 'meet_start', null, { title: m.title });
  }
}

// ---------- Watching a video together ----------
const VIDEO = /^[A-Za-z0-9_-]{11}$/;
/** Accepts a link as people copy it, or the id itself. */
export const videoId = (value) => {
  const v = value.trim();
  if (VIDEO.test(v)) return v;
  try {
    const u = new URL(v);
    const host = u.hostname.replace(/^(www|m|music)\./, '');
    const found = host === 'youtu.be' ? u.pathname.slice(1) : host === 'youtube.com' ? u.searchParams.get('v') ?? /^\/(?:shorts|live|embed)\/([^/]+)/.exec(u.pathname)?.[1] : null;
    return found && VIDEO.test(found) ? found : null;
  } catch { return null; }
};
const WatchDto = z.object({ roomId: z.string(), video: z.string(), title: z.string().nullable(), song: z.object({ byId: z.string(), byName: z.string(), seconds: z.number(), queued: z.number() }).nullable(), playing: z.boolean(), position: z.number().describe('seconds, at the time `now`'), now: z.number(), by: z.string(), url: z.string() }).nullable();
export const toWatch = (r) => (r.watch ? { roomId: String(r._id), video: r.watch.video, playing: r.watch.playing, position: r.watch.playing ? r.watch.position + (Date.now() - r.watch.at) / 1000 : r.watch.position, now: Date.now(), by: String(r.watch.by), url: `/watch/${r.watch.video}`, title: r.watch.title ?? null, song: r.watch.song ? { byId: String(r.watch.by), byName: r.watch.byName ?? '', seconds: r.watch.seconds ?? 0, queued: r.songs?.length ?? 0 } : null } : null);
export const tellWatch = (r) => emitTo(rooms.channel(r._id), 'watch:update', { roomId: String(r._id), watch: toWatch(r) });
api.route({ method: 'get', path: '/rooms/:id/watch', summary: 'The video a room watches now', params: byId, response: WatchDto, handler: async ({ user, params }) => toWatch((await rooms.enter(user._id, params.id, { read: true })).space) });
api.route({
  method: 'put', path: '/rooms/:id/watch', summary: 'Start a YouTube video for the room, or move, pause and play it (staff)', limit: [120, 60], params: byId, body: z.object({ link: z.string().max(300).optional(), playing: z.boolean().default(true), position: z.number().min(0).max(86400).default(0) }), response: WatchDto,
  handler: async ({ user, params, body }) => {
    const { space } = await rooms.enter(user._id, params.id, { action: 'audio' });
    if (!(await getSettings()).together.watch) throw new AppError('NOT_AVAILABLE');
    const video = body.link ? videoId(body.link) : space.watch?.video;
    if (!video) throw new AppError('LINK_UNAVAILABLE');
    const after = await rooms.Space.findByIdAndUpdate(space._id, { watch: { video, playing: body.playing, position: body.position, at: Date.now(), by: user._id } }, { returnDocument: 'after' }).lean();
    if (!space.watch) await rooms.announce(space, user._id, 'watch_on');
    tellWatch(after);
    return toWatch(after);
  },
});
api.route({ method: 'delete', path: '/rooms/:id/watch', summary: 'Stop watching (staff)', params: byId, response: ok, handler: async ({ user, params }) => { const { space } = await rooms.enter(user._id, params.id, { action: 'audio' }); await rooms.Space.updateOne({ _id: space._id }, { watch: null, songs: [] }); tellWatch({ _id: space._id }); return OK; } });

/**
 * The player inside the app. YouTube wants its own player on a real web page, so the app opens this one.
 * The app calls samar(position, playing); the page answers on the channel "Samar" when someone touches the player.
 */
export const watchPages = Router();
watchPages.get('/watch/:video', (req, res, next) => {
  if (!VIDEO.test(req.params.video)) return next();
  res.set('Content-Security-Policy', "default-src 'none'; script-src 'unsafe-inline' https://www.youtube.com https://s.ytimg.com; style-src 'unsafe-inline'; frame-src https://www.youtube.com https://www.youtube-nocookie.com; img-src https://i.ytimg.com; connect-src https://www.youtube.com");
  res.set('Referrer-Policy', 'strict-origin-when-cross-origin');
  res.set('Cross-Origin-Embedder-Policy', 'unsafe-none');
  return res.send(`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no"><style>html,body,#p{margin:0;width:100%;height:100%;background:#000;overflow:hidden}</style></head><body><div id="p"></div><script>
var player,ready=false,wanted=null;
function say(m){if(window.Samar)Samar.postMessage(JSON.stringify(m))}
function samar(position,playing){wanted=[position,playing,Date.now()];apply()}
function apply(){if(!ready||!wanted)return;var at=wanted[0]+(wanted[1]?(Date.now()-wanted[2])/1000:0);if(Math.abs(player.getCurrentTime()-at)>2.5)player.seekTo(at,true);wanted[1]?player.playVideo():player.pauseVideo()}
function onYouTubeIframeAPIReady(){player=new YT.Player('p',{videoId:'${req.params.video}',width:'100%',height:'100%',playerVars:{playsinline:1,rel:0,origin:location.origin},events:{onReady:function(){ready=true;say({ready:true});apply()},onStateChange:function(e){say({state:e.data,at:player.getCurrentTime()})},onError:function(e){say({error:e.data})}}})}
</script><script src="https://www.youtube.com/iframe_api"></script></body></html>`);
});
