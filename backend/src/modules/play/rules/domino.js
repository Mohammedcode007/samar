import { MISSES, move, need, rank, shuffle } from './shared.js';

const TURN = 25_000;
const SHOW = 6000;
const pips = (hand) => hand.reduce((n, [a, b]) => n + a + b, 0);
const fits = (s, [a, b]) => { if (!s.line.length) return ['right']; const out = []; if (a === s.left || b === s.left) out.push('left'); if (a === s.right || b === s.right) out.push('right'); return out; };
const canPlay = (s, p) => p.hand.some((t) => fits(s, t).length);
const playing = (s) => s.players.filter((p) => !p.out);

function deal(s, ctx) {
  const all = [];
  for (let a = 0; a <= 6; a += 1) for (let b = a; b <= 6; b += 1) all.push([a, b]);
  const deck = shuffle(all, ctx);
  for (const p of s.players) { p.hand = p.out ? [] : deck.splice(0, 7); p.passed = false; }
  Object.assign(s, { stock: deck, line: [], left: null, right: null, phase: 'play', winner: null });
  if (s.lastWinner === null) {
    // The first round opens with the highest double; with no doubles, the heaviest tile.
    const value = ([a, b]) => (a === b ? 100 + a : a + b);
    let best = -1;
    s.players.forEach((p, i) => { if (!p.out) { const v = Math.max(...p.hand.map(value)); if (v > best) { best = v; s.turn = i; } } });
  } else s.turn = s.lastWinner;
  s.due = ctx.now + TURN;
  move(s, 'deal', { round: s.round, seat: s.turn });
}
function next(s, ctx) {
  do s.turn = (s.turn + 1) % s.players.length; while (s.players[s.turn].out);
  s.due = ctx.now + TURN;
}
function endRound(s, seat, reason, ctx) {
  const total = s.players.reduce((n, p, i) => n + (i === seat ? 0 : pips(p.hand)), 0);
  const gained = reason === 'blocked' ? total - pips(s.players[seat].hand) : total;
  s.players[seat].score += Math.max(0, gained);
  Object.assign(s, { winner: seat, lastWinner: seat, phase: 'round', due: ctx.now + SHOW });
  move(s, 'round', { seat, gained: Math.max(0, gained), reason, hands: s.players.map((p) => p.hand) });
}
function put(s, seat, tile, side, ctx) {
  const p = s.players[seat];
  const i = p.hand.findIndex(([a, b]) => a === tile[0] && b === tile[1]);
  need(i >= 0 && fits(s, p.hand[i]).includes(side));
  const [[a, b]] = p.hand.splice(i, 1);
  // A tile on the line is stored as it lies, left end first.
  if (!s.line.length) { s.line = [[a, b]]; s.left = a; s.right = b; } else if (side === 'left') { const t = b === s.left ? [a, b] : [b, a]; s.line.unshift(t); s.left = t[0]; } else { const t = a === s.right ? [a, b] : [b, a]; s.line.push(t); s.right = t[1]; }
  p.passed = false;
  move(s, 'put', { seat, tile: [a, b], side, left: p.hand.length });
  if (!p.hand.length) return endRound(s, seat, 'empty', ctx);
  next(s, ctx);
  return settle(s, ctx);
}
/** Everyone is stuck and nothing is left to draw: the lightest hand wins the round. */
function settle(s, ctx) {
  if (s.stock.length || playing(s).some((p) => canPlay(s, p))) return s;
  const light = s.players.map((p, i) => ({ i, n: p.out ? Infinity : pips(p.hand) })).sort((a, b) => a.n - b.n)[0];
  return endRound(s, light.i, 'blocked', ctx);
}
function draw(s, ctx) {
  const p = s.players[s.turn];
  if (s.stock.length) { p.hand.push(s.stock.pop()); s.due = ctx.now + TURN; move(s, 'draw', { seat: s.turn, left: p.hand.length }); return settle(s, ctx); }
  p.passed = true;
  move(s, 'pass', { seat: s.turn });
  next(s, ctx);
  return settle(s, ctx);
}

export default {
  key: 'domino', min: 2, max: 4,
  options: { target: [0, 51, 101] }, defaults: { target: 0 }, // 0: one round
  start(players, o, ctx) {
    const s = { target: o.target, round: 1, lastWinner: null, turn: 0, players: players.map((user) => ({ user, hand: [], score: 0, misses: 0, passed: false, out: false })) };
    deal(s, ctx);
    return s;
  },
  act(s, user, a, ctx) {
    const p = s.players[s.turn];
    need(s.phase === 'play' && p.user === user, 'NOT_YOUR_TURN');
    if (a.type === 'draw') { need(!canPlay(s, p), 'CAN_PLAY'); p.misses = 0; return draw(s, ctx); }
    need(a.type === 'put' && Array.isArray(a.tile) && a.tile.length === 2);
    p.misses = 0;
    return put(s, s.turn, a.tile, a.side === 'left' ? 'left' : 'right', ctx);
  },
  tick(s, ctx) {
    if (s.phase === 'round') {
      if (!s.target || s.players.some((p) => p.score >= s.target)) return Object.assign(s, { phase: 'over', due: null });
      s.round += 1;
      return deal(s, ctx);
    }
    const p = s.players[s.turn];
    p.misses += 1;
    if (p.misses >= MISSES) return this.leave(s, p.user, ctx);
    for (;;) {
      const tile = p.hand.find((t) => fits(s, t).length);
      if (tile) return put(s, s.turn, tile, fits(s, tile)[0], ctx);
      const had = s.stock.length;
      draw(s, ctx);
      if (!had || s.phase !== 'play') return s;
    }
  },
  leave(s, user, ctx) {
    const seat = s.players.findIndex((p) => p.user === user);
    const p = s.players[seat];
    if (!p || p.out || s.phase === 'over') return s;
    p.out = true; s.stock = shuffle([...s.stock, ...p.hand], ctx); p.hand = [];
    if (s.lastWinner === seat) s.lastWinner = null;
    move(s, 'left', { seat });
    if (playing(s).length <= 1) return Object.assign(s, { phase: 'over', due: null });
    if (s.phase === 'play' && seat === s.turn) next(s, ctx);
    return s;
  },
  view: (s) => ({ phase: s.phase, turn: s.turn, round: s.round, target: s.target, line: s.line, left: s.left, right: s.right, stock: s.stock.length, winner: s.winner, players: s.players.map((p) => ({ user: p.user, count: p.hand.length, score: p.score, passed: p.passed, out: p.out })) }),
  secret: (s, user) => { const p = s.players.find((x) => x.user === user); return p && !p.out ? { hand: p.hand.map((t) => ({ tile: t, sides: s.phase === 'play' ? fits(s, t) : [] })), canDraw: s.phase === 'play' && !canPlay(s, p) } : null; },
  result: (s) => (s.phase === 'over' ? rank(s.players.map((p) => ({ user: p.user, score: p.out ? 0 : 1 + p.score }))) : null),
};
