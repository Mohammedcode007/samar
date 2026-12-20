import { move, need, rank } from './shared.js';

/** A stage: each contestant performs (a poem, a joke, a song of their own), then the audience votes from 1 to 10. */
const VOTE = 20_000;
const SHOW = 6000;
const score = (s, i) => { const v = Object.values(s.votes[i] ?? {}); return v.length ? Math.round((v.reduce((a, b) => a + b, 0) / v.length) * 10) / 10 : 0; };
const stage = (s, ctx) => { Object.assign(s, { phase: 'stage', due: ctx.now + s.seconds * 1000 }); move(s, 'stage', { seat: s.at }); };
const vote = (s, ctx) => { Object.assign(s, { phase: 'vote', due: ctx.now + VOTE }); move(s, 'vote', { seat: s.at }); };
const onward = (s, ctx) => { do s.at += 1; while (s.players[s.at]?.out); return s.at < s.players.length ? stage(s, ctx) : Object.assign(s, { phase: 'over', due: null }); };
export default {
  key: 'talent', min: 2, max: 12, audience: true,
  options: { seconds: [60, 90, 120, 180] }, defaults: { seconds: 90 },
  start(players, o, ctx) { const s = { seconds: o.seconds, at: 0, players: players.map((user) => ({ user, out: false })), votes: {} }; stage(s, ctx); return s; },
  act(s, user, a, ctx) {
    if (a.type === 'finish') { need(s.phase === 'stage' && s.players[s.at].user === user, 'NOT_YOUR_TURN'); return vote(s, ctx); }
    if (a.type === 'cheer') { need(s.phase === 'stage'); return move(s, 'cheer', { user }); }
    need(a.type === 'vote' && s.phase === 'vote', 'TOO_LATE');
    need(s.players[s.at].user !== user, 'NOT_YOURSELF');
    need(Number.isInteger(a.stars) && a.stars >= 1 && a.stars <= 10);
    (s.votes[s.at] ??= {})[user] = a.stars;
    return move(s, 'voted', { count: Object.keys(s.votes[s.at]).length });
  },
  tick(s, ctx) {
    if (s.phase === 'stage') return vote(s, ctx);
    if (s.phase === 'vote') { Object.assign(s, { phase: 'score', due: ctx.now + SHOW }); return move(s, 'score', { seat: s.at, score: score(s, s.at) }); }
    return onward(s, ctx);
  },
  leave(s, user, ctx) {
    const i = s.players.findIndex((p) => p.user === user);
    if (i < 0 || s.phase === 'over' || i < s.at || s.players[i].out) return s;
    s.players[i].out = true;
    return i === s.at && s.phase === 'stage' ? onward(s, ctx) : s;
  },
  view: (s) => ({ phase: s.phase, at: Math.min(s.at, s.players.length - 1), seconds: s.seconds, votes: Object.keys(s.votes[s.at] ?? {}).length, players: s.players.map((p, i) => ({ ...p, score: i < s.at || (i === s.at && s.phase !== 'stage' && s.phase !== 'vote') ? score(s, i) : null })) }),
  secret: (s, user) => ({ stars: s.votes[s.at]?.[user] ?? null }),
  result: (s) => (s.phase === 'over' ? rank(s.players.map((p, i) => ({ user: p.user, score: p.out ? 0 : score(s, i) }))) : null),
};
