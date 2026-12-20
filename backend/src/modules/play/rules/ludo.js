import { MISSES, move, need, rank } from './shared.js';

/** −1 in the yard, 0–50 on the road counted from one's own start, 51–55 on the way home, 56 home. */
export const HOME = 56;
export const SAFE = new Set([0, 8, 13, 21, 26, 34, 39, 47]);
export const cellOf = (color, at) => (at < 0 || at > 50 ? null : (color * 13 + at) % 52);
const TURN = 20_000;
const SHOW = 1600;

const movable = (p, dice) => p.tokens.map((at, i) => ((at < 0 ? dice === 6 : at + dice <= HOME) && at !== HOME ? i : -1)).filter((i) => i >= 0);
const playing = (s) => s.players.filter((p) => !p.out && !p.place);
function turnTo(s, seat, ctx) {
  Object.assign(s, { turn: seat, phase: 'roll', dice: null, sixes: 0, due: ctx.now + TURN });
}
function next(s, ctx) {
  const rest = playing(s);
  if (rest.length <= 1) return finish(s);
  let seat = s.turn;
  do seat = (seat + 1) % s.players.length; while (s.players[seat].out || s.players[seat].place);
  return turnTo(s, seat, ctx);
}
function finish(s) {
  for (const p of playing(s)) p.place = s.players.filter((x) => x.place).length + 1;
  Object.assign(s, { phase: 'over', due: null });
}
function roll(s, ctx) {
  const p = s.players[s.turn];
  const dice = ctx.int(6) + 1;
  s.dice = dice;
  s.sixes = dice === 6 ? s.sixes + 1 : 0;
  const can = s.sixes === 3 ? [] : movable(p, dice);
  move(s, 'roll', { seat: s.turn, dice, can, lost: s.sixes === 3 });
  if (!can.length) return Object.assign(s, { phase: 'pass', due: ctx.now + SHOW });
  return Object.assign(s, { phase: 'move', can, due: ctx.now + TURN });
}
function step(s, token, ctx) {
  const p = s.players[s.turn];
  const from = p.tokens[token];
  const to = from < 0 ? 0 : from + s.dice;
  p.tokens[token] = to;
  const cell = cellOf(p.color, to);
  const captured = [];
  if (cell !== null && !SAFE.has(cell)) {
    s.players.forEach((o, seat) => { if (seat !== s.turn && !o.out) o.tokens.forEach((at, i) => { if (cellOf(o.color, at) === cell) { captured.push({ seat, token: i, from: at }); o.tokens[i] = -1; } }); });
  }
  p.captures += captured.length;
  const home = to === HOME;
  move(s, 'move', { seat: s.turn, token, from, to, dice: s.dice, captured, home });
  if (p.tokens.every((t) => t === HOME)) {
    p.place = s.players.filter((x) => x.place).length + 1;
    return next(s, ctx);
  }
  // A six, a capture or a piece that got home gives another throw.
  if (s.dice === 6 || captured.length || home) return Object.assign(s, { phase: 'roll', dice: null, due: ctx.now + TURN });
  return next(s, ctx);
}

export default {
  key: 'ludo', min: 2, max: 4,
  options: { tokens: [2, 4] }, defaults: { tokens: 4 },
  start(players, o, ctx) {
    const colors = players.length === 2 ? [0, 2] : [0, 1, 2, 3];
    const s = { players: players.map((user, i) => ({ user, color: colors[i], tokens: Array(o.tokens).fill(-1), misses: 0, captures: 0, out: false, place: 0 })) };
    turnTo(s, ctx.int(players.length), ctx);
    s.last = { n: 1, kind: 'go' };
    return s;
  },
  act(s, user, a, ctx) {
    const p = s.players[s.turn];
    need(p.user === user, 'NOT_YOUR_TURN');
    p.misses = 0;
    if (a.type === 'roll') { need(s.phase === 'roll'); return roll(s, ctx); }
    need(a.type === 'move' && s.phase === 'move' && s.can.includes(a.token));
    return step(s, a.token, ctx);
  },
  tick(s, ctx) {
    const p = s.players[s.turn];
    if (s.phase === 'pass') return next(s, ctx);
    // The game goes on for someone who is away: first the throw, then the piece that is furthest.
    if (s.phase === 'roll') {
      p.misses += 1;
      if (p.misses >= MISSES) return this.leave(s, p.user, ctx);
      roll(s, ctx);
      if (s.phase === 'move') s.due = ctx.now + SHOW;
      return s;
    }
    return step(s, s.can.reduce((best, i) => (p.tokens[i] > p.tokens[best] ? i : best), s.can[0]), ctx);
  },
  leave(s, user, ctx) {
    const seat = s.players.findIndex((p) => p.user === user);
    const p = s.players[seat];
    if (!p || p.out || p.place) return s;
    p.out = true; p.tokens = p.tokens.map(() => -1);
    move(s, 'left', { seat });
    if (playing(s).length <= 1) return finish(s);
    return seat === s.turn ? next(s, ctx) : s;
  },
  view: (s) => ({ phase: s.phase, turn: s.turn, dice: s.dice, can: s.phase === 'move' ? s.can : [], players: s.players.map(({ misses, ...p }) => p) }),
  result(s) {
    if (s.phase !== 'over') return null;
    const n = s.players.length;
    return rank(s.players.map((p) => ({ user: p.user, score: p.out ? 0 : (n - p.place + 1) * 100 + p.captures })));
  },
};
