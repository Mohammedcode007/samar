import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { redis, sameId } from '../../lib/infra.js';
import { escapeRegex, nameKey } from '../../lib/names.js';
import { emitTo } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { notify } from '../notifications/notifications.service.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { rooms, gameRules } from '../spaces/rooms.js';
import { GAMES, TEAM_GAMES } from './rules/index.js';
import { assertGames, onGameEnd, onTick, openGame, stopGame } from './games.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
/**
 * A challenge between two public rooms. "pk" counts what happens in each room while the clock runs: one point for
 * each coin of gifts and one for each message, at most one every five seconds from one person. The others are a
 * game that both rooms play at the same time. Nobody stakes anything: gifts reach the person they were sent to.
 */
const schema = new Schema({
  kind: { type: String, enum: ['pk', ...TEAM_GAMES], required: true }, from: { type: oid, required: true }, to: { type: oid, required: true }, by: oid, minutes: Number, options: { type: Schema.Types.Mixed, default: {} },
  status: { type: String, enum: ['invited', 'live', 'ended', 'declined', 'expired', 'cancelled'], default: 'invited' }, scores: { type: [Number], default: [0, 0] }, game: { type: oid, default: null }, winner: { type: oid, default: null },
  helpers: { type: Schema.Types.Mixed, default: {} }, startedAt: Date, endsAt: Date, due: { type: Date, default: null },
}, { timestamps: true, collection: 'room_battles', minimize: false });
schema.index({ from: 1, _id: -1 }); schema.index({ to: 1, _id: -1 });
schema.index({ due: 1 }, { partialFilterExpression: { due: { $type: 'date' } } });
export const Battle = mongoose.model('RoomBattle', schema);

const INVITE_MS = 3 * 60_000;
const RoomSide = z.object({ id: z.string(), name: z.string(), imageUrl: z.string().nullable(), memberCount: z.number() });
export const BattleDto = z.object({ id: z.string(), kind: z.string(), status: z.string(), from: RoomSide.nullable(), to: RoomSide.nullable(), minutes: z.number(), scores: z.array(z.number()), gameId: z.string().nullable(), winnerId: z.string().nullable(), now: z.number(), endsAt: z.number().nullable(), due: z.number().nullable() });
async function toBattles(rows) {
  const names = new Map((await rooms.Space.find({ _id: { $in: rows.flatMap((b) => [b.from, b.to]) } }).select('name imageUrl memberCount').lean()).map((r) => [String(r._id), { id: String(r._id), name: r.name, imageUrl: r.imageUrl, memberCount: r.memberCount }]));
  return rows.map((b) => JSON.parse(JSON.stringify({ id: b._id, kind: b.kind, status: b.status, from: names.get(String(b.from)) ?? null, to: names.get(String(b.to)) ?? null, minutes: b.minutes, scores: b.scores, gameId: b.game, winnerId: b.winner, now: Date.now(), endsAt: b.endsAt ? +b.endsAt : null, due: b.due ? +b.due : null })));
}
async function tell(b) { const [dto] = await toBattles([b]); for (const r of [b.from, b.to]) emitTo(rooms.channel(r), 'battle:update', dto); return dto; }
const busy = (...ids) => Battle.exists({ status: { $in: ['live'] }, $or: [{ from: { $in: ids } }, { to: { $in: ids } }] });

async function settle(b, scores) {
  const winner = scores[0] === scores[1] ? null : scores[0] > scores[1] ? b.from : b.to;
  const done = await Battle.findOneAndUpdate({ _id: b._id, status: 'live' }, { status: 'ended', due: null, scores, winner }, { returnDocument: 'after' }).lean();
  if (!done) return;
  await rooms.Space.updateMany({ _id: { $in: [b.from, b.to] } }, { battleUntil: null });
  const [dto] = await toBattles([done]);
  for (const r of [done.from, done.to]) {
    const space = await rooms.getSpace(r).catch(() => null);
    if (space) await rooms.announce(space, done.by, 'battle_end', null, { winner: winner && String(winner), name: winner ? (sameId(winner, done.from) ? dto.from : dto.to)?.name : null, scores, names: [dto.from?.name, dto.to?.name] });
  }
  await tell(done);
}
async function cancelBattle(b, status = 'cancelled') {
  const done = await Battle.findOneAndUpdate({ _id: b._id, status: { $in: ['invited', 'live'] } }, { status, due: null }, { returnDocument: 'after' }).lean();
  if (!done) return;
  await rooms.Space.updateMany({ _id: { $in: [b.from, b.to] } }, { battleUntil: null });
  await tell(done);
}
onGameEnd.push(async (game) => {
  if (!game.battle) return;
  const b = await Battle.findById(game.battle).lean();
  if (!b) return;
  if (game.status === 'ended') await settle(b, game.teams); else await cancelBattle(b);
});

/** Points of the room in a running pk challenge. */
async function score(roomId, user, n) {
  const b = await Battle.findOne({ kind: 'pk', status: 'live', endsAt: { $gt: new Date() }, $or: [{ from: roomId }, { to: roomId }] }).select('from to').lean();
  if (!b) return;
  const side = sameId(b.from, roomId) ? 0 : 1;
  const after = await Battle.findOneAndUpdate({ _id: b._id, status: 'live' }, { $inc: { [`scores.${side}`]: n, [`helpers.${side}.${user}`]: n } }, { returnDocument: 'after' }).lean();
  if (after) for (const r of [b.from, b.to]) emitTo(rooms.channel(r), 'battle:score', { id: String(b._id), scores: after.scores, side, n });
}
rooms.onGift.push((space, user, _target, row) => score(space._id, user._id, row.total));
rooms.onMessage.push(async (space, user) => { if (space.battleUntil > new Date() && await redis.set(`pk:${space._id}:${user._id}`, '1', 'EX', 5, 'NX')) await score(space._id, user._id, 1); });

export async function tickBattles(now = new Date()) {
  for (const b of await Battle.find({ due: { $lte: now } }).limit(100).lean()) {
    if (b.status === 'invited') await cancelBattle(b, 'expired');
    else if (b.kind === 'pk') await settle(b, (await Battle.findById(b._id).lean()).scores);
    else await Battle.updateOne({ _id: b._id }, { due: null });
  }
}
let last = 0;
onTick.push(async () => { if (Date.now() - last > 1000) { last = Date.now(); await tickBattles(); } });

const api = createApi('Room challenges', '/api/v1/battles');
export default api;
const byId = z.object({ id });
/** Administrators of the room speak for it. */
const lead = async (user, roomId) => { const at = await rooms.enter(user._id, roomId); if (rooms.rank(at.member) < 4) throw new AppError('FORBIDDEN'); return at.space; };
api.route({
  method: 'get', path: '/rivals', summary: 'Rooms that can be challenged', query: z.object({ roomId: id, q: z.string().trim().max(60).optional() }), response: z.array(RoomSide),
  handler: async ({ user, query }) => {
    await lead(user, query.roomId);
    const rows = await rooms.Space.find({ _id: { $ne: query.roomId }, status: 'active', listed: true, 'games.enabled': { $ne: false }, 'games.battles': { $ne: false }, $or: [{ battleUntil: null }, { battleUntil: { $lte: new Date() } }], ...(query.q && { nameKey: { $regex: escapeRegex(nameKey(query.q)) } }) }).sort({ lastMessageAt: -1 }).limit(30).select('name imageUrl memberCount').lean();
    return rows.map((r) => ({ id: r._id, name: r.name, imageUrl: r.imageUrl, memberCount: r.memberCount }));
  },
});
api.route({
  method: 'get', path: '/room/:id', summary: 'The challenge of a room now, and its last ones', params: byId, response: z.object({ now: BattleDto.nullable(), invitations: z.array(BattleDto), last: z.array(BattleDto), wins: z.number() }),
  handler: async ({ user, params }) => {
    const { member } = await rooms.enter(user._id, params.id, { read: true });
    const mine = { $or: [{ from: params.id }, { to: params.id }] };
    const [live, invited, past, wins] = await Promise.all([Battle.findOne({ ...mine, status: 'live' }).lean(), rooms.rank(member) >= 4 ? Battle.find({ ...mine, status: 'invited', due: { $gt: new Date() } }).sort({ _id: -1 }).limit(20).lean() : [], Battle.find({ ...mine, status: 'ended' }).sort({ _id: -1 }).limit(10).lean(), Battle.countDocuments({ winner: params.id, status: 'ended' })]);
    return { now: live ? (await toBattles([live]))[0] : null, invitations: await toBattles(invited), last: await toBattles(past), wins };
  },
});
api.route({
  method: 'post', path: '/', summary: 'Challenge another room', status: 201, limit: [20, 600], body: z.object({ roomId: id, rivalId: id, kind: z.enum(['pk', ...TEAM_GAMES]), minutes: z.number().int().min(1).max(60).optional(), options: z.record(z.string(), z.number()).default({}) }), response: BattleDto,
  handler: async ({ user, body }) => {
    const space = await lead(user, body.roomId);
    if (sameId(body.roomId, body.rivalId)) throw new AppError('CANNOT_TARGET_SELF');
    const rival = await rooms.getSpace(body.rivalId);
    const { games } = await getSettings();
    for (const s of [space, rival]) { await assertGames(s, body.kind === 'pk' ? null : body.kind); if (!games.battles || !gameRules(s).battles) throw new AppError('GAMES_OFF'); }
    if (await busy(space._id, rival._id)) throw new AppError('ROOM_BUSY');
    await Battle.updateMany({ from: space._id, status: 'invited' }, { status: 'cancelled', due: null });
    const b = (await Battle.create({ kind: body.kind, from: space._id, to: rival._id, by: user._id, minutes: body.minutes ?? games.battleMinutes, options: body.options, due: new Date(Date.now() + INVITE_MS) })).toObject();
    for (const u of await rooms.Member.find({ space: rival._id, state: 'active', role: { $in: ['owner', 'super_admin', 'admin'] } }).limit(20).distinct('user')) await notify({ user: u, kind: 'room', actor: user._id, data: { event: 'battle_invite', route: `/rooms/${rival._id}`, name: space.name } });
    return tell(b);
  },
});
api.route({
  method: 'post', path: '/:id/accept', summary: 'Accept a challenge', params: byId, response: BattleDto,
  handler: async ({ user, params }) => {
    const b = await Battle.findOne({ _id: params.id, status: 'invited', due: { $gt: new Date() } }).lean();
    if (!b) throw new AppError('NOT_FOUND');
    const space = await lead(user, b.to);
    await assertGames(space, b.kind === 'pk' ? null : b.kind);
    if (await busy(b.from, b.to)) throw new AppError('ROOM_BUSY');
    const endsAt = b.kind === 'pk' ? new Date(Date.now() + b.minutes * 60_000) : null;
    const live = await Battle.findOneAndUpdate({ _id: b._id, status: 'invited' }, { status: 'live', startedAt: new Date(), endsAt, due: endsAt }, { returnDocument: 'after' }).lean();
    if (!live) throw new AppError('CONFLICT');
    await rooms.Space.updateMany({ _id: { $in: [b.from, b.to] } }, { battleUntil: endsAt ?? new Date(Date.now() + 36e5) });
    let now = live;
    if (b.kind !== 'pk') {
      const game = await openGame({ game: b.kind, roomIds: [b.from, b.to], host: b.by, options: Object.fromEntries(Object.entries(b.options).filter(([k, v]) => GAMES[b.kind].options[k]?.includes(v))), battle: b._id });
      now = await Battle.findByIdAndUpdate(b._id, { game: game._id }, { returnDocument: 'after' }).lean();
    }
    const [dto] = await toBattles([now]);
    for (const r of [b.from, b.to]) await rooms.announce(await rooms.getSpace(r), user._id, 'battle_start', null, { kind: b.kind, names: [dto.from?.name, dto.to?.name] });
    return tell(now);
  },
});
api.route({
  method: 'post', path: '/:id/end', summary: 'Decline an invitation, take it back, or stop a running challenge', params: byId, response: ok,
  handler: async ({ user, params }) => {
    const b = await Battle.findOne({ _id: params.id, status: { $in: ['invited', 'live'] } }).lean();
    if (!b) throw new AppError('NOT_FOUND');
    const mine = await lead(user, b.to).then(() => 'to', async (err) => { if (!(err instanceof AppError)) throw err; await lead(user, b.from); return 'from'; });
    if (b.status === 'live' && b.kind === 'pk') await settle(b, b.scores);
    else if (b.status === 'live' && b.game) { await stopGame(b.game); await cancelBattle(b); } else await cancelBattle(b, mine === 'to' ? 'declined' : 'cancelled');
    return OK;
  },
});
api.route({
  method: 'get', path: '/:id/helpers', summary: 'Who gave the most points to each room', params: byId, response: z.array(z.array(z.object({ user: UserCard, points: z.number() }))),
  handler: async ({ user, params }) => {
    const b = await Battle.findById(params.id).lean();
    if (!b) throw new AppError('NOT_FOUND');
    const top = [0, 1].map((s) => Object.entries(b.helpers?.[s] ?? {}).sort((x, y) => y[1] - x[1]).slice(0, 10));
    const cards = await cardMap(user._id, top.flat().map(([u]) => u));
    return top.map((list) => list.filter(([u]) => cards.has(u)).map(([u, points]) => ({ user: cards.get(u), points })));
  },
});
