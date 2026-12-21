import { MISSES, move, need, rank } from './shared.js';

/**
 * Hopscotch (الحجلة) for two to six. In a turn the player throws the stone at the square they have reached. On it,
 * they hop up the board over that square and back again, then go on to the next square in the same turn.
 * A stone that misses, or a hop that loses its balance, ends the turn. The first to finish square 10 wins.
 * The server throws and hops: a farther square is harder to hit, and a long walk is easier to lose.
 */
export const SQUARES = 10;
const TURN = 15_000;
const THROW = 1300; // the stone flies, bounces, and settles
const HOP = 420; // one hop
const FALL = 900;

/** The chance that the stone lands on square n. */
export const hitChance = (n) => 0.93 - (n - 1) * 0.04;
/** The chance of losing the balance on any one hop. */
export const slipChance = 0.012;

const playing = (s) => s.players.filter((p) => !p.out);
function turnTo(s, seat, ctx) { return Object.assign(s, { turn: seat, phase: 'throw', due: ctx.now + TURN }); }
function next(s, ctx) {
  if (s.players.length > 1 && playing(s).length <= 1) return Object.assign(s, { phase: 'over', due: null, winner: s.players.findIndex((p) => !p.out) });
  let seat = s.turn;
  do seat = (seat + 1) % s.players.length; while (s.players[seat].out);
  return turnTo(s, seat, ctx);
}
/** The squares walked on a trip up the board and back, without the one with the stone. */
export function trip(stone) {
  const up = [];
  for (let n = 1; n <= SQUARES; n += 1) if (n !== stone) up.push(n);
  const down = [...up].reverse().slice(1);
  return [...up, ...down];
}

function play(s, ctx) {
  const p = s.players[s.turn];
  const target = p.at + 1;
  // A miss lands next to the square aimed at, or off the board.
  const hit = ctx.int(1000) < hitChance(target) * 1000;
  let landed = target;
  if (!hit) {
    const off = ctx.int(3);
    landed = off === 0 ? 0 : off === 1 ? Math.max(0, target - 1) : target + 1 > SQUARES ? 0 : target + 1;
    if (landed === target) landed = 0;
  }
  let fell = null;
  const steps = hit ? trip(target) : [];
  for (let i = 0; i < steps.length; i += 1) if (ctx.int(1000) < slipChance * 1000) { fell = i; break; }
  const done = hit && fell === null;
  if (done) { p.at = target; p.best = Math.max(p.best, target); }
  if (!hit) p.missed += 1;
  if (fell !== null) p.falls += 1;
  move(s, 'throw', { seat: s.turn, target, landed, hops: steps.length, fell, done });
  const show = THROW + (hit ? (fell === null ? steps.length : fell + 1) * HOP + (fell === null ? 400 : FALL) : 500);
  s.keep = done;
  // The last trip is shown in full before the game ends.
  return Object.assign(s, { phase: 'show', due: ctx.now + show, finish: p.at === SQUARES });
}

export default {
  key: 'hop', min: 2, max: 6, options: {}, defaults: {},
  start(players, _o, ctx) {
    const s = { players: players.map((user) => ({ user, at: 0, best: 0, missed: 0, falls: 0, misses: 0, out: false })), winner: null };
    turnTo(s, ctx.int(players.length), ctx);
    s.last = { n: 1, kind: 'go' };
    return s;
  },
  act(s, user, a, ctx) {
    const p = s.players[s.turn];
    need(s.phase === 'throw' && p.user === user, 'NOT_YOUR_TURN');
    need(a.type === 'throw');
    p.misses = 0;
    return play(s, ctx);
  },
  tick(s, ctx) {
    if (s.phase === 'show' && s.finish) return Object.assign(s, { phase: 'over', due: null, winner: s.turn });
    if (s.phase === 'show') return s.keep ? turnTo(s, s.turn, ctx) : next(s, ctx);
    // Someone away still throws, until they miss too many turns.
    const p = s.players[s.turn];
    p.misses += 1;
    if (p.misses >= MISSES) return this.leave(s, p.user, ctx);
    return play(s, ctx);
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
  view: (s) => ({ phase: s.phase, turn: s.turn, winner: s.winner, players: s.players.map(({ misses, ...p }) => p) }),
  result(s) {
    if (s.phase !== 'over') return null;
    return rank(s.players.map((p, i) => ({ user: p.user, score: p.out ? 0 : i === s.winner ? 1000 : p.at * 10 - p.falls })));
  },
};
