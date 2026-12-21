import { MISSES, move, need, rank } from './shared.js';

/** The classic board: a ladder lifts its foot to its top, a snake takes its head down to its tail. */
export const LADDERS = { 1: 38, 4: 14, 9: 31, 21: 42, 28: 84, 36: 44, 51: 67, 71: 91, 80: 100 };
export const SNAKES = { 16: 6, 47: 26, 49: 11, 56: 53, 62: 19, 64: 60, 87: 24, 93: 73, 95: 75, 98: 78 };
export const END = 100;
const TURN = 15_000;
const SHOW = 2600; // the dice, the walk, then the ladder or the snake

const playing = (s) => s.players.filter((p) => !p.out);
function turnTo(s, seat, ctx) { Object.assign(s, { turn: seat, phase: 'roll', due: ctx.now + TURN }); }
function next(s, ctx) {
  if (playing(s).length <= 1 && s.players.length > 1) return Object.assign(s, { phase: 'over', due: null, winner: s.players.findIndex((p) => !p.out) });
  let seat = s.turn;
  do seat = (seat + 1) % s.players.length; while (s.players[seat].out);
  return turnTo(s, seat, ctx);
}
function roll(s, ctx) {
  const p = s.players[s.turn];
  const dice = ctx.int(6) + 1;
  const from = p.at;
  // Past the last square the piece walks back what is left over.
  const to = from + dice > END ? END - (from + dice - END) : from + dice;
  const end = LADDERS[to] ?? SNAKES[to] ?? to;
  const via = LADDERS[to] ? 'ladder' : SNAKES[to] ? 'snake' : null;
  p.at = end;
  if (via === 'ladder') p.ladders += 1;
  if (via === 'snake') p.snakes += 1;
  move(s, 'move', { seat: s.turn, dice, from, to, end, via });
  if (end === END) return Object.assign(s, { phase: 'over', due: null, winner: s.turn });
  return Object.assign(s, { phase: 'show', dice, due: ctx.now + SHOW });
}

export default {
  key: 'snakes', min: 2, max: 6, options: {}, defaults: {},
  start(players, _o, ctx) {
    const s = { players: players.map((user) => ({ user, at: 0, misses: 0, ladders: 0, snakes: 0, out: false })), dice: null, winner: null };
    turnTo(s, ctx.int(players.length), ctx);
    s.last = { n: 1, kind: 'go' };
    return s;
  },
  act(s, user, a, ctx) {
    const p = s.players[s.turn];
    need(s.phase === 'roll' && p.user === user, 'NOT_YOUR_TURN');
    need(a.type === 'roll');
    p.misses = 0;
    return roll(s, ctx);
  },
  tick(s, ctx) {
    if (s.phase === 'show') return next(s, ctx);
    // Someone away still plays: the server throws for them, until they miss too many turns.
    const p = s.players[s.turn];
    p.misses += 1;
    if (p.misses >= MISSES) return this.leave(s, p.user, ctx);
    return roll(s, ctx);
  },
  leave(s, user, ctx) {
    const seat = s.players.findIndex((p) => p.user === user);
    const p = s.players[seat];
    if (!p || p.out || s.phase === 'over') return s;
    p.out = true;
    move(s, 'left', { seat });
    if (playing(s).length <= 1) return Object.assign(s, { phase: 'over', due: null, winner: s.players.findIndex((x) => !x.out) });
    return seat === s.turn ? next(s, ctx) : s;
  },
  view: (s) => ({ phase: s.phase, turn: s.turn, dice: s.dice, winner: s.winner, players: s.players.map(({ misses, ...p }) => p) }),
  result(s) {
    if (s.phase !== 'over') return null;
    // The winner first, then whoever got furthest.
    return rank(s.players.map((p, i) => ({ user: p.user, score: p.out ? 0 : i === s.winner ? 1000 : p.at })));
  },
};
