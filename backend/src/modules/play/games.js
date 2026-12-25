import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { logger, sameId } from '../../lib/infra.js';
import { containsWord } from '../../lib/names.js';
import { emitTo, emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { Catalog, view as itemView } from '../catalog/catalog.js';
import { track } from '../engagement/engagement.js';
import { UserCard, cardMap, publicCards } from '../users/users.dto.js';
import { User } from '../users/user.model.js';
import { rooms, GameRules, gameRules } from '../spaces/rooms.js';
import '../spaces/audio.js'; // its room hooks come first
import { GAMES, GAME_KEYS } from './rules/index.js';
import { Rule } from './rules/shared.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const schema = new Schema({
  game: { type: String, enum: GAME_KEYS, required: true }, rooms: { type: [oid], required: true }, host: oid, battle: { type: oid, default: null },
  status: { type: String, enum: ['lobby', 'live', 'ended', 'cancelled'], default: 'lobby' }, options: { type: Schema.Types.Mixed, default: {} },
  players: [new Schema({ user: oid, team: { type: Number, default: 0 }, left: { type: Boolean, default: false } }, { _id: false })],
  state: { type: Schema.Types.Mixed, default: null }, rev: { type: Number, default: 0 }, due: { type: Date, default: null },
  result: { type: Schema.Types.Mixed, default: null }, teams: { type: [Number], default: [] }, startedAt: Date, endedAt: Date,
}, { timestamps: true, collection: 'game_sessions', minimize: false });
schema.index({ due: 1 }, { partialFilterExpression: { due: { $type: 'date' } } });
schema.index({ rooms: 1, status: 1 });
schema.index({ endedAt: 1 }, { expireAfterSeconds: 30 * 86400 });
export const GameSession = mongoose.model('GameSession', schema);

/** One row for each player of each finished game: the boards of best players. */
const resultSchema = new Schema({ game: String, user: { type: oid, required: true }, room: oid, score: Number, place: Number, players: Number, won: Boolean, at: { type: Date, default: Date.now, expires: 120 * 86400 } }, { collection: 'game_results' });
resultSchema.index({ at: -1, game: 1 });
resultSchema.index({ user: 1, at: -1 });
export const GameResult = mongoose.model('GameResult', resultSchema);

const LOBBY_MS = 5 * 60_000;
/** A whole room must arrive, so a match between rooms starts by itself after a short wait. */
export const TEAM_LOBBY_MS = 30_000;
const CODES = { NOT_YOUR_TURN: 'NOT_YOUR_TURN', SAID_THE_WORD: 'SAID_THE_WORD', NO_CONTENT: 'NO_CONTENT' };
const ruled = async (fn) => { try { return await fn(); } catch (err) { if (err instanceof Rule) throw new AppError(CODES[err.message] ?? 'GAME_MOVE', { why: err.message }); throw err; } };
const context = (doc, deck) => ({ now: Date.now(), int: (max) => crypto.randomInt(max), deck, teams: doc.rooms.length > 1, present: doc.players.filter((p) => !p.left).map((p) => String(p.user)) });
const running = { status: { $in: ['lobby', 'live'] } };

// ---------- What phones see ----------
const Player = z.object({ userId: z.string(), team: z.number(), left: z.boolean(), user: UserCard.nullable().optional() });
export const GameDto = z.object({
  id: z.string(), game: z.string(), rooms: z.array(z.string()), hostId: z.string(), battleId: z.string().nullable(), status: z.string(), options: z.record(z.string(), z.number()), rev: z.number(), now: z.number().describe('server clock, to show the time that is left'), due: z.number().nullable(),
  players: z.array(Player), view: z.any(), last: z.any(), mine: z.any(), result: z.array(z.object({ userId: z.string(), score: z.number(), place: z.number(), team: z.number() })).nullable(), teams: z.array(z.number()),
});
const teamScores = (doc, rows, top) => doc.rooms.map((_, t) => {
  const team = new Map(doc.players.map((p) => [String(p.user), p.team]));
  return rows.filter((r) => team.get(r.user) === t).map((r) => r.score).sort((a, b) => b - a).slice(0, top).reduce((a, b) => a + b, 0);
});
function liveTeams(doc, top) {
  if (doc.rooms.length < 2 || !doc.state) return doc.teams;
  if (doc.result) return doc.teams;
  const scores = doc.state.scores ? Object.entries(doc.state.scores).map(([user, score]) => ({ user, score })) : Object.entries(doc.state.runners ?? {}).map(([user, r]) => ({ user, score: r.at }));
  return teamScores(doc, scores, top);
}
async function toGame(doc, { viewer, people } = {}) {
  const rules = GAMES[doc.game];
  const cards = people ? await (viewer ? cardMap(viewer, doc.players.map((p) => p.user)) : publicCards(doc.players.map((p) => p.user))) : null;
  return JSON.parse(JSON.stringify({
    id: doc._id, game: doc.game, rooms: doc.rooms, hostId: doc.host, battleId: doc.battle, status: doc.status, options: doc.options, rev: doc.rev, now: Date.now(), due: doc.due ? +doc.due : null,
    players: doc.players.map((p) => ({ userId: p.user, team: p.team, left: p.left, ...(cards && { user: cards.get(String(p.user)) ?? null }) })),
    view: doc.state ? rules.view(doc.state) : null, last: doc.state?.last ?? null, mine: viewer && doc.state ? rules.secret?.(doc.state, String(viewer)) ?? null : null,
    result: doc.result?.map(({ user, ...r }) => ({ userId: user, ...r })) ?? null, teams: liveTeams(doc, (await getSettings()).games.teamTop),
  }));
}
/** Tells both rooms, then gives every player what only they may see. */
async function publish(doc, { people = false, actor = null } = {}) {
  const dto = await toGame(doc, { people });
  for (const r of doc.rooms) emitTo(rooms.channel(r), 'game:update', dto);
  const rules = GAMES[doc.game];
  if (!rules.secret || doc.status !== 'live') return;
  // In open games a secret changes only for the person who moved.
  const whom = rules.open && actor ? [actor] : rules.key === 'quiz' ? [] : doc.players.filter((p) => !p.left).map((p) => String(p.user));
  for (const u of whom) emitToUser(u, 'game:mine', { id: dto.id, rev: dto.rev, mine: JSON.parse(JSON.stringify(rules.secret(doc.state, u) ?? null)) });
}

// ---------- One change at a time ----------
const queues = new Map();
/** Changes of one game run one after the other here, and the number `rev` keeps other servers honest. */
async function change(gameId, fn) {
  const key = String(gameId);
  const run = async () => {
    for (let attempt = 0; attempt < 20; attempt += 1) {
      const doc = await GameSession.findById(key).lean();
      if (!doc) throw new AppError('NOT_FOUND');
      const before = doc.rev;
      const info = await fn(doc);
      if (info === false) return { doc, info };
      if (doc.state) doc.due = doc.state.due ? new Date(doc.state.due) : null;
      const result = doc.status === 'live' ? GAMES[doc.game].result(doc.state) : null;
      if (result) {
        const team = new Map(doc.players.map((p) => [String(p.user), p.team]));
        Object.assign(doc, { status: 'ended', due: null, endedAt: new Date(), result: result.map((r) => ({ ...r, team: team.get(r.user) ?? 0 })) });
        if (doc.rooms.length > 1) doc.teams = teamScores(doc, result, (await getSettings()).games.teamTop);
      }
      doc.rev = before + 1;
      const { _id, createdAt, updatedAt, __v, ...set } = doc;
      if ((await GameSession.updateOne({ _id, rev: before }, { $set: set })).modifiedCount) {
        if (result) await finished(doc).catch((err) => logger.error({ err, game: key }, 'the end of a game was not counted'));
        return { doc, info };
      }
      await new Promise((r) => { setTimeout(r, 5 + crypto.randomInt(25)); });
    }
    throw new AppError('CONFLICT');
  };
  const tail = (queues.get(key) ?? Promise.resolve()).then(run, run);
  const quiet = tail.catch(() => {});
  queues.set(key, quiet);
  quiet.then(() => { if (queues.get(key) === quiet) queues.delete(key); });
  return tail;
}
const count = async (roomIds) => { for (const r of roomIds) { await rooms.Space.updateOne({ _id: r }, { playing: await GameSession.countDocuments({ rooms: r, ...running }) }); emitTo(rooms.channel(r), 'room:update', { id: String(r) }); } };

/** Other modules add here what happens after a game, such as the end of a challenge between rooms. */
export const onGameEnd = [];
async function finished(doc) {
  const real = doc.result.length > 1;
  const names = new Map((await User.find({ _id: { $in: doc.result.slice(0, 5).map((r) => r.user) } }).select('displayName').lean()).map((u) => [String(u._id), u.displayName]));
  const team = new Map(doc.players.map((p) => [String(p.user), p]));
  await GameResult.insertMany(doc.result.map((r) => ({ game: doc.game, user: r.user, room: doc.rooms[r.team] ?? doc.rooms[0], score: r.score, place: r.place, players: doc.result.length, won: real && r.place === 1 && r.score > 0 })));
  // Playing alone, or leaving, earns nothing.
  if (real) for (const r of doc.result) if (r.score > 0 && !team.get(r.user)?.left) { await track(r.user, 'gamesPlayed'); if (r.place === 1) await track(r.user, 'gamesWon'); }
  if (!doc.battle) {
    const winners = doc.result.filter((r) => r.place === 1 && r.score > 0).map((r) => names.get(r.user)).filter(Boolean);
    const space = await rooms.getSpace(doc.rooms[0]).catch(() => null);
    if (space && real) await rooms.announce(space, doc.host, 'game_won', null, { game: doc.game, names: winners.slice(0, 3), draw: winners.length > 1 });
  }
  for (const step of onGameEnd) await step(doc);
  await count(doc.rooms);
}

// ---------- Life of a game ----------
async function deckFor(game, n = 200) {
  const key = GAMES[game].deck;
  if (!key) return [];
  const rows = await Catalog[key].aggregate([{ $match: { active: true, archived: false } }, { $sample: { size: n } }]);
  return rows.map(itemView);
}
function optionsFor(game, wanted = {}) {
  const { options, defaults } = GAMES[game];
  const out = { ...defaults };
  for (const [k, v] of Object.entries(wanted)) { if (!options[k]?.includes(v)) throw new AppError('VALIDATION_ERROR', { issues: [{ path: `options.${k}`, message: 'not one of the choices' }] }); out[k] = v; }
  return out;
}
export async function assertGames(space, game) {
  const { games } = await getSettings();
  const mine = gameRules(space);
  if (!games.enabled || !mine.enabled || (game && (games.off.includes(game) || mine.off.includes(game)))) throw new AppError('GAMES_OFF');
  return { games, mine };
}
export async function openGame({ game, roomIds, host, options, battle = null, players = [] }) {
  const doc = (await GameSession.create({ game, rooms: roomIds, host, battle, options: optionsFor(game, options), players, due: new Date(Date.now() + (battle ? TEAM_LOBBY_MS : LOBBY_MS)) })).toObject();
  await count(roomIds);
  await publish(doc, { people: true });
  return doc;
}
async function begin(doc) {
  const rules = GAMES[doc.game];
  const people = doc.players.filter((p) => !p.left).map((p) => String(p.user));
  if (people.length < rules.min) throw new AppError('GAME_NEEDS_PLAYERS', { min: rules.min });
  const deck = await deckFor(doc.game);
  // Some games read more before they start, such as the card decks of the arena.
  const extra = rules.prepare ? await rules.prepare(people) : {};
  await ruled(() => { doc.state = rules.start(people, doc.options, { ...context(doc, deck), ...extra }); });
  doc.players = doc.players.filter((p) => !p.left);
  doc.status = 'live'; doc.startedAt = new Date();
}
const cancel = (doc) => Object.assign(doc, { status: 'cancelled', due: null, endedAt: new Date(), state: doc.state && { ...doc.state, due: null } });
export async function stopGame(gameId) {
  const { doc, info } = await change(gameId, (d) => (['lobby', 'live'].includes(d.status) ? cancel(d) : false));
  if (info !== false) { await publish(doc); await count(doc.rooms); }
  return doc;
}
/** The room this person plays from: the one of the game they are a member of. */
async function seatIn(user, doc) {
  for (const [team, r] of doc.rooms.entries()) {
    try { const at = await rooms.enter(user._id, r); if (!at.member.staff || doc.rooms.length === 1 || await rooms.Member.exists({ space: r, user: user._id, state: 'active' })) return { ...at, team }; } catch (err) { if (!(err instanceof AppError)) throw err; }
  }
  throw new AppError('NOT_MEMBER');
}
const load = async (gameId) => { const doc = await GameSession.findById(gameId).lean(); if (!doc) throw new AppError('NOT_FOUND'); return doc; };
const inGame = (doc, userId) => doc.players.find((p) => sameId(p.user, userId));

async function joinGame(user, gameId) {
  const { team } = await seatIn(user, await load(gameId));
  const { doc } = await change(gameId, (d) => {
    const rules = GAMES[d.game];
    const known = inGame(d, user._id);
    if (known && !known.left) return false;
    if (!['lobby', 'live'].includes(d.status)) throw new AppError('GAME_OVER');
    if (d.status === 'live' && !rules.open) throw new AppError('GAME_FULL');
    if (d.players.filter((p) => !p.left).length >= rules.max) throw new AppError('GAME_FULL');
    if (known) known.left = false; else d.players.push({ user: user._id, team, left: false });
    if (d.status === 'live') rules.join(d.state, String(user._id), context(d));
    return true;
  });
  await publish(doc, { people: true, actor: String(user._id) });
  return toGame(doc, { viewer: user._id, people: true });
}
async function leaveGame(userId, gameId) {
  const { doc, info } = await change(gameId, (d) => {
    const me = inGame(d, userId);
    if (!me || me.left || !['lobby', 'live'].includes(d.status)) return false;
    me.left = true;
    if (d.status === 'lobby') {
      d.players = d.players.filter((p) => !p.left);
      // The table passes to the next person, or closes with the last one.
      if (!d.battle && !d.players.length) return cancel(d);
      if (sameId(d.host, userId) && d.players.length) d.host = d.players[0].user;
    } else if (GAMES[d.game].leave) GAMES[d.game].leave(d.state, String(userId), context(d));
    else if (!d.players.some((p) => !p.left) && !d.battle) return cancel(d);
    return true;
  });
  if (info !== false) { await publish(doc, { people: true }); await count(doc.rooms); }
}
const leaveAudio = rooms.hooks.leave;
rooms.hooks.leave = async (room, userId) => {
  await leaveAudio?.(room, userId);
  for (const g of await GameSession.find({ rooms: room._id, ...running, players: { $elemMatch: { user: userId, left: false } } }).distinct('_id')) await leaveGame(userId, g);
};
const removeAudio = rooms.hooks.remove;
rooms.hooks.remove = async (room) => { await removeAudio?.(room); for (const g of await GameSession.find({ rooms: room._id, ...running }).distinct('_id')) await stopGame(g); };

/** Moves every game whose time for a step is over. Called several times a second by each server. */
export async function tickGames(now = new Date()) {
  const ids = await GameSession.find({ due: { $lte: now } }).sort({ due: 1 }).limit(200).distinct('_id');
  await Promise.all(ids.map(async (gameId) => {
    try {
      const { doc, info } = await change(gameId, async (d) => {
        if (!d.due || d.due > now) return false; // another server was first
        if (d.status === 'lobby') {
          const enough = d.players.filter((p) => !p.left).length >= Math.max(2, GAMES[d.game].min);
          if (enough) { try { await begin(d); return true; } catch (err) { if (!(err instanceof AppError)) throw err; } }
          return cancel(d);
        }
        if (d.status !== 'live') { d.due = null; return true; }
        GAMES[d.game].tick(d.state, { ...context(d), now: Math.max(+now, Date.now()) });
        return true;
      });
      if (info === false) return;
      await publish(doc, { people: doc.status !== 'live' || doc.rev < 3 });
      if (doc.status === 'cancelled') { await count(doc.rooms); for (const step of onGameEnd) await step(doc); }
    } catch (err) { logger.error({ err, gameId }, 'a game could not move'); }
  }));
  return ids.length;
}
export function startGames(every = 400) {
  let busy = false; let stopped = false;
  const timer = setInterval(async () => {
    if (busy || stopped) return;
    busy = true;
    try { await tickGames(); for (const step of onTick) await step(); } catch (err) { logger.error({ err }, 'game clock failed'); } finally { busy = false; }
  }, every);
  return () => { stopped = true; clearInterval(timer); };
}
/** Other clocks of the same kind: challenges between rooms and voice matching. */
export const onTick = [];

// ---------- Endpoints ----------
const api = createApi('Games', '/api/v1/games');
export default api;
const byId = z.object({ id });
const Definition = z.object({ key: z.string(), min: z.number(), max: z.number(), open: z.boolean(), teams: z.boolean(), audience: z.boolean(), options: z.record(z.string(), z.array(z.number())), defaults: z.record(z.string(), z.number()) });
api.route({
  method: 'get', path: '/', summary: 'The games that are open now', response: z.array(Definition),
  handler: async () => { const { games } = await getSettings(); return games.enabled ? GAME_KEYS.filter((k) => !games.off.includes(k)).map((k) => { const g = GAMES[k]; return { key: k, min: g.min, max: g.max, open: g.open ?? false, teams: g.teams ?? false, audience: g.audience ?? false, options: g.options, defaults: g.defaults }; }) : []; },
});
api.route({
  method: 'get', path: '/leaders', summary: 'Best players', query: z.object({ game: z.enum(GAME_KEYS).optional(), days: z.coerce.number().int().min(1).max(90).default(7), roomId: id.optional() }), response: z.array(z.object({ user: UserCard, wins: z.number(), played: z.number() })),
  handler: async ({ user, query }) => {
    const rows = await GameResult.aggregate([{ $match: { at: { $gt: new Date(Date.now() - query.days * 864e5) }, players: { $gt: 1 }, ...(query.game && { game: query.game }), ...(query.roomId && { room: new mongoose.Types.ObjectId(query.roomId) }) } }, { $group: { _id: '$user', wins: { $sum: { $cond: ['$won', 1, 0] } }, played: { $sum: 1 } } }, { $match: { wins: { $gt: 0 } } }, { $sort: { wins: -1, played: 1 } }, { $limit: 50 }]);
    const cards = await cardMap(user._id, rows.map((r) => r._id));
    return rows.filter((r) => cards.has(String(r._id))).map((r) => ({ user: cards.get(String(r._id)), wins: r.wins, played: r.played }));
  },
});
const RoomGames = z.object({ rules: GameRules, mayChange: z.boolean(), mayStart: z.boolean(), open: z.boolean().describe('false when the creator or the team closed games'), items: z.array(GameDto) });
const mayStart = (space, member) => gameRules(space).who === 'everyone' || rooms.rank(member) >= 2;
async function roomGames(user, space, member) {
  const { games } = await getSettings();
  const rows = await GameSession.find({ rooms: space._id, ...running }).sort({ _id: 1 }).limit(20).lean();
  return { rules: gameRules(space), mayChange: rooms.rank(member) >= 6, mayStart: member?.state === 'active' && mayStart(space, member), open: games.enabled && gameRules(space).enabled, items: await Promise.all(rows.map((d) => toGame(d, { viewer: user._id, people: true }))) };
}
api.route({ method: 'get', path: '/room/:id', summary: 'Games of a room now, and its rules', params: byId, response: RoomGames, handler: async ({ user, params }) => { const { space, member } = await rooms.enter(user._id, params.id, { read: true }); return roomGames(user, space, member); } });
api.route({
  method: 'patch', path: '/room/:id', summary: 'Switch games on or off in a room (creator only)', params: byId, body: z.strictObject({ enabled: z.boolean(), who: z.enum(['everyone', 'staff']), battles: z.boolean(), off: z.array(z.enum(GAME_KEYS)) }).partial(), response: RoomGames,
  handler: async ({ user, params, body }) => {
    const { space, member } = await rooms.enter(user._id, params.id);
    if (rooms.rank(member) < 6) throw new AppError('FORBIDDEN');
    const before = gameRules(space);
    const after = await rooms.Space.findByIdAndUpdate(space._id, { $set: Object.fromEntries(Object.entries(body).map(([k, v]) => [`games.${k}`, v])) }, { returnDocument: 'after' }).lean();
    const now = gameRules(after);
    for (const g of await GameSession.find({ rooms: space._id, ...running }).select('game battle').lean()) if (!now.enabled || now.off.includes(g.game) || (g.battle && !now.battles)) await stopGame(g._id);
    await rooms.log(space, user._id, 'games', null, body);
    if (now.enabled !== before.enabled) await rooms.announce(space, user._id, now.enabled ? 'games_on' : 'games_off');
    emitTo(rooms.channel(space._id), 'room:update', { id: String(space._id) });
    return roomGames(user, after, member);
  },
});
api.route({
  method: 'post', path: '/room/:id', summary: 'Open a game; the others join, then the host starts', status: 201, limit: [20, 300], params: byId, body: z.object({ game: z.enum(GAME_KEYS), options: z.record(z.string(), z.number()).default({}) }), response: GameDto,
  handler: async ({ user, params, body }) => {
    const { space, member } = await rooms.enter(user._id, params.id);
    const { games } = await assertGames(space, body.game);
    if (!mayStart(space, member)) throw new AppError('FORBIDDEN');
    if (await GameSession.countDocuments({ rooms: space._id, ...running }) >= games.perRoom) throw new AppError('LIMIT_REACHED', { max: games.perRoom });
    const doc = await openGame({ game: body.game, roomIds: [space._id], host: user._id, options: body.options, players: [{ user: user._id, team: 0 }] });
    await rooms.announce(space, user._id, 'game_open', null, { game: body.game, id: String(doc._id) });
    return toGame(doc, { viewer: user._id, people: true });
  },
});
api.route({ method: 'get', path: '/:id', summary: 'A game as I see it', params: byId, response: GameDto, handler: async ({ user, params }) => { const doc = await load(params.id); await seatInOrWatch(user, doc); return toGame(doc, { viewer: user._id, people: true }); } });
async function seatInOrWatch(user, doc) { for (const r of doc.rooms) { try { await rooms.enter(user._id, r, { read: true }); return; } catch (err) { if (!(err instanceof AppError)) throw err; } } throw new AppError('NOT_FOUND'); }
api.route({ method: 'post', path: '/:id/join', summary: 'Join a game', limit: [60, 60], params: byId, response: GameDto, handler: ({ user, params }) => joinGame(user, params.id) });
api.route({ method: 'post', path: '/:id/leave', summary: 'Leave a game', limit: [60, 60], params: byId, response: ok, handler: async ({ user, params }) => { await leaveGame(user._id, params.id); return OK; } });
api.route({
  method: 'post', path: '/:id/start', summary: 'Start (the host, or room staff)', params: byId, response: GameDto,
  handler: async ({ user, params }) => {
    const seen = await load(params.id);
    const { member } = await seatIn(user, seen);
    if (seen.battle || (!sameId(seen.host, user._id) && rooms.rank(member) < 2)) throw new AppError('FORBIDDEN');
    const { doc } = await change(params.id, async (d) => { if (d.status !== 'lobby') throw new AppError('CONFLICT'); await begin(d); return true; });
    await publish(doc, { people: true });
    return toGame(doc, { viewer: user._id, people: true });
  },
});
api.route({
  method: 'post', path: '/:id/stop', summary: 'End a game without a winner (the host, or room staff)', params: byId, response: ok,
  handler: async ({ user, params }) => {
    const doc = await load(params.id);
    const { member } = await seatIn(user, doc);
    if (doc.battle ? rooms.rank(member) < 4 : !sameId(doc.host, user._id) && rooms.rank(member) < 2) throw new AppError('FORBIDDEN');
    const done = await stopGame(doc._id);
    if (doc.battle) for (const step of onGameEnd) await step(done);
    return OK;
  },
});
const Action = z.looseObject({ type: z.string().max(20), text: z.string().max(80).optional(), tile: z.array(z.number().int().min(0).max(6)).length(2).optional(), side: z.enum(['left', 'right']).optional(), choice: z.number().int().optional(), round: z.number().int().optional(), n: z.number().int().optional(), token: z.number().int().optional(), col: z.number().int().optional(), stars: z.number().int().optional(), angle: z.number().min(-10).max(10).optional(), power: z.number().min(0).max(1).optional(), place: z.object({ x: z.number(), y: z.number() }).optional() });
api.route({
  method: 'post', path: '/:id/act', summary: 'Make a move', description: 'quiz {answer, round, choice}; race {answer, n, choice}; ludo {roll} or {move, token}; snakes {roll}; domino {put, tile, side} or {draw}; connect4 {drop, col}; arena {play, choice: the card id in my hand, target: a userId for cards that aim}; word {hint, text} or {guess, text}; talent {finish}, {cheer} or {vote, stars}; pool {shoot, angle, power, place?}; hop {throw}. The server decides everything, dice included.', limit: [240, 60], params: byId, body: Action, response: GameDto,
  handler: async ({ user, params, body }) => {
    const me = String(user._id);
    const seen = await load(params.id);
    const rules = GAMES[seen.game];
    const { member } = await seatIn(user, seen);
    if (body.text) {
      if (member.mutedUntil > new Date()) throw new AppError('SPACE_MUTED', { until: member.mutedUntil });
      if (containsWord(body.text, (await getSettings()).registration.bannedWords)) throw new AppError('CONTENT_RESTRICTED');
    }
    let joined = false;
    if (rules.open && seen.status === 'live' && !seen.players.some((p) => sameId(p.user, user._id) && !p.left)) { await joinGame(user, params.id); joined = true; }
    const { doc } = await change(params.id, async (d) => {
      if (d.status !== 'live') throw new AppError('GAME_OVER');
      const seat = inGame(d, me);
      if (!(seat && !seat.left) && !rules.audience) throw new AppError('NOT_YOUR_TURN');
      await ruled(() => rules.act(d.state, me, body, context(d)));
      return true;
    });
    await publish(doc, { actor: me, people: joined || doc.status === 'ended' });
    return toGame(doc, { viewer: user._id, people: true });
  },
});
