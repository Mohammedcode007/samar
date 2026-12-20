import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { audit } from '../admin/admin.service.js';
import { User } from '../users/user.model.js';
import { rooms } from '../spaces/rooms.js';
import { GAME_KEYS } from './rules/index.js';
import { GameResult, GameSession, onGameEnd, stopGame } from './games.js';
import { Battle } from './battles.js';

const api = createApi('Admin games', '/api/v1/admin/games');
export default api;
const Row = z.object({ id: z.string(), game: z.string(), status: z.string(), players: z.number(), rooms: z.array(z.object({ id: z.string(), name: z.string() })), host: z.object({ id: z.string(), displayName: z.string() }).nullable(), createdAt: z.string() });
api.route({
  method: 'get', path: '/', auth: 'admin', permission: 'spaces.read', summary: 'Games running now, and how much each one is played', response: z.object({ live: z.array(Row), battles: z.number(), week: z.array(z.object({ game: z.string(), games: z.number(), people: z.number() })), rooms: z.array(z.object({ id: z.string(), name: z.string(), plays: z.number() })) }),
  handler: async () => {
    const since = new Date(Date.now() - 7 * 864e5);
    const [live, battles, week, busy] = await Promise.all([
      GameSession.find({ status: { $in: ['lobby', 'live'] } }).sort({ _id: -1 }).limit(100).lean(), Battle.countDocuments({ status: 'live' }),
      GameResult.aggregate([{ $match: { at: { $gt: since } } }, { $group: { _id: '$game', plays: { $sum: { $divide: [1, '$players'] } }, users: { $addToSet: '$user' } } }, { $project: { plays: 1, people: { $size: '$users' } } }]),
      GameResult.aggregate([{ $match: { at: { $gt: since } } }, { $group: { _id: '$room', plays: { $sum: 1 } } }, { $sort: { plays: -1 } }, { $limit: 10 }]),
    ]);
    const [names, hosts] = await Promise.all([rooms.Space.find({ _id: { $in: [...live.flatMap((g) => g.rooms), ...busy.map((b) => b._id)] } }).select('name').lean(), User.find({ _id: { $in: live.map((g) => g.host) } }).select('displayName').lean()]);
    const name = new Map(names.map((r) => [String(r._id), r.name]));
    return {
      battles, live: live.map((g) => ({ id: g._id, game: g.game, status: g.status, players: g.players.filter((p) => !p.left).length, rooms: g.rooms.map((r) => ({ id: r, name: name.get(String(r)) ?? '' })), host: hosts.filter((h) => h._id.equals(g.host)).map((h) => ({ id: h._id, displayName: h.displayName }))[0] ?? null, createdAt: g.createdAt })),
      week: GAME_KEYS.map((k) => { const w = week.find((x) => x._id === k); return { game: k, games: Math.round(w?.plays ?? 0), people: w?.people ?? 0 }; }).sort((a, b) => b.games - a.games), rooms: busy.map((b) => ({ id: b._id, name: name.get(String(b._id)) ?? '', plays: b.plays })),
    };
  },
});
api.route({
  method: 'post', path: '/:id/stop', auth: 'admin', permission: 'spaces.manage', summary: 'End a game', params: z.object({ id }), body: z.object({ reason: z.string().trim().min(3).max(300) }), response: ok,
  handler: async (ctx) => { const doc = await stopGame(ctx.params.id); if (doc.battle) for (const step of onGameEnd) await step(doc); await audit(ctx, 'game.stop', { targetType: 'game', targetId: ctx.params.id, reason: ctx.body.reason, after: { game: doc.game } }); return OK; },
});
