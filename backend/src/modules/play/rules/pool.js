import { MISSES, move, need, rank, shuffle } from './shared.js';

/**
 * Billiards (eight-ball) for two. The table is 2 × 1, the balls move on the server only: a player sends the
 * direction and the strength of a shot, the server rolls every ball until they all stop, and sends the path of
 * each moving ball as frames, so every phone shows the same shot and nobody can move a ball by hand.
 */
export const W = 2, H = 1, R = 0.026;
const FPS = 25; // frames sent per second of the shot
const STEP = 1 / 480; // seconds per step of the simulation
const FRICTION = 0.5; // speed lost per second, in table lengths per second
const CUSHION = 0.78; // speed kept after a cushion
const KISS = 0.96; // energy kept when two balls meet
const TOP = 4.6; // the speed of a full shot
const LONGEST = 14; // seconds a shot may roll at most
export const POCKETS = [[0, 0], [1, -0.012], [2, 0], [0, 1], [1, 1.012], [2, 1]];
const MOUTH = (i) => (i === 1 || i === 4 ? 0.048 : 0.056);
const TURN = 30_000;
const PLACE = 0.04; // a ball in hand must keep this much room from the others and the cushions

export const group = (id) => (id >= 1 && id <= 7 ? 'solid' : id >= 9 && id <= 15 ? 'stripe' : null);

/** The triangle: the eight in the middle, a solid and a stripe in the back corners, the rest mixed. */
function rack(ctx) {
  const rest = shuffle([2, 3, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15], ctx);
  const order = [1, null, null, null, 8, null, null, null, null, null, 9, null, null, null, null];
  const corners = ctx.int(2) ? [1, 9] : [9, 1];
  order[10] = corners[0];
  order[14] = corners[1];
  order[0] = rest.pop();
  for (let i = 0; i < order.length; i += 1) if (order[i] === null) order[i] = rest.pop();
  const balls = [{ id: 0, x: 0.5, y: 0.5, in: false }];
  let k = 0;
  for (let row = 0; row < 5; row += 1) {
    for (let j = 0; j <= row; j += 1) {
      balls.push({ id: order[k], x: 1.5 + row * R * 2 * 0.8661 + row * 0.0005, y: 0.5 + (j - row / 2) * (R * 2 + 0.0005), in: false });
      k += 1;
    }
  }
  return balls.sort((a, b) => a.id - b.id);
}

/**
 * Rolls the balls of a shot until they stop. Returns the frames of the balls that moved, the pots with the
 * frame they fell in, and the first ball the cue ball touched.
 */
export function simulate(balls, vx, vy) {
  const live = balls.map((b) => ({ ...b, vx: 0, vy: 0, moved: false }));
  const cue = live.find((b) => b.id === 0);
  Object.assign(cue, { vx, vy, moved: true });
  const frames = new Map(live.map((b) => [b.id, []]));
  const pots = [];
  let first = null, cushions = 0, t = 0, frame = 0;
  const shoot = () => { for (const b of live) if (!b.in) frames.get(b.id).push(Math.round(b.x * 1000), Math.round(b.y * 1000)); };
  shoot();
  const near = (b) => POCKETS.some(([px, py], i) => Math.hypot(b.x - px, b.y - py) < MOUTH(i) + R * 1.2);
  while (t < LONGEST) {
    let moving = false;
    for (const b of live) {
      if (b.in) continue;
      const speed = Math.hypot(b.vx, b.vy);
      if (speed === 0) continue;
      const slow = Math.max(0, speed - FRICTION * STEP);
      if (slow < 0.004) { b.vx = 0; b.vy = 0; continue; }
      b.vx *= slow / speed; b.vy *= slow / speed;
      b.x += b.vx * STEP; b.y += b.vy * STEP;
      moving = true;
      b.moved = true;
      // A pocket swallows a ball whose middle comes into its mouth.
      const pocket = POCKETS.findIndex(([px, py], i) => Math.hypot(b.x - px, b.y - py) < MOUTH(i));
      if (pocket >= 0) {
        Object.assign(b, { in: true, vx: 0, vy: 0, x: POCKETS[pocket][0], y: POCKETS[pocket][1] });
        frames.get(b.id).push(Math.round(b.x * 1000), Math.round(b.y * 1000));
        pots.push({ id: b.id, frame: frame + 1, pocket });
        continue;
      }
      // Cushions, except in the mouth of a pocket, where the ball goes in instead.
      if (!near(b)) {
        if (b.x < R) { b.x = 2 * R - b.x; b.vx = -b.vx * CUSHION; b.vy *= 0.97; cushions += 1; }
        if (b.x > W - R) { b.x = 2 * (W - R) - b.x; b.vx = -b.vx * CUSHION; b.vy *= 0.97; cushions += 1; }
        if (b.y < R) { b.y = 2 * R - b.y; b.vy = -b.vy * CUSHION; b.vx *= 0.97; cushions += 1; }
        if (b.y > H - R) { b.y = 2 * (H - R) - b.y; b.vy = -b.vy * CUSHION; b.vx *= 0.97; cushions += 1; }
      }
    }
    for (let i = 0; i < live.length; i += 1) {
      const a = live[i];
      if (a.in) continue;
      for (let j = i + 1; j < live.length; j += 1) {
        const b = live[j];
        if (b.in) continue;
        const dx = b.x - a.x, dy = b.y - a.y;
        const d = Math.hypot(dx, dy);
        if (d >= 2 * R || d === 0) continue;
        const nx = dx / d, ny = dy / d;
        const along = (a.vx - b.vx) * nx + (a.vy - b.vy) * ny;
        // Pushed apart so they do not stick, then the push along the line between their middles.
        const overlap = (2 * R - d) / 2;
        a.x -= nx * overlap; a.y -= ny * overlap; b.x += nx * overlap; b.y += ny * overlap;
        if (along <= 0) continue;
        const k = along * (1 + KISS) / 2;
        a.vx -= k * nx; a.vy -= k * ny; b.vx += k * nx; b.vy += k * ny;
        a.moved = true; b.moved = true;
        if (first === null && (a.id === 0 || b.id === 0)) first = a.id === 0 ? b.id : a.id;
      }
    }
    t += STEP;
    if (t * FPS >= frame + 1) { frame += 1; shoot(); }
    if (!moving) break;
  }
  frame += 1;
  shoot();
  const out = live.map(({ id, x, y, in: inside }) => ({ id, x: Math.round(x * 10000) / 10000, y: Math.round(y * 10000) / 10000, in: inside }));
  const paths = live.filter((b) => b.moved).map((b) => [b.id, ...frames.get(b.id)]);
  return { balls: out, paths, pots, first, cushions, seconds: frame / FPS, frames: frame };
}

const opponent = (s) => 1 - s.turn;
const left = (s, seat) => (s.players[seat].group ? s.balls.filter((b) => !b.in && group(b.id) === s.players[seat].group).length : 7);

/** The nearest free place to a spot, for the cue ball or the eight put back on the table. */
function freeSpot(balls, x, y, id) {
  for (let k = 0; k < 40; k += 1) {
    const tx = x + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * R * 2.2;
    if (tx < R * 2 || tx > W - R * 2) continue;
    if (balls.every((b) => b.id === id || b.in || Math.hypot(b.x - tx, b.y - y) > 2 * R + 0.002)) return { x: tx, y };
  }
  return { x, y };
}

function turnTo(s, seat, ctx, inHand = false) {
  return Object.assign(s, { turn: seat, phase: 'aim', inHand, due: ctx.now + TURN });
}

/** Judges a shot by the rules of eight-ball. */
function judge(s, shot, ctx) {
  const p = s.players[s.turn];
  let potted = shot.pots.map((x) => x.id);
  const scratch = potted.includes(0);
  if (s.breaking && potted.includes(8)) {
    // The eight in on the break goes back to its spot, and the game goes on.
    Object.assign(s.balls.find((b) => b.id === 8), { in: false, ...freeSpot(s.balls, 1.5, 0.5, 8) });
    potted = potted.filter((id) => id !== 8);
  }
  const eight = potted.includes(8);
  const mine = p.group;
  let foul = null;
  if (shot.first === null) foul = 'none';
  else if (mine && group(shot.first) !== mine && !(shot.first === 8 && s.clearedBefore)) foul = 'wrong';
  else if (!mine && shot.first === 8 && !s.breaking) foul = 'wrong';
  if (scratch) foul = 'scratch';

  // The first ball in after the break gives its kind to the shooter.
  if (!mine && !s.breaking && !foul) {
    const own = potted.map(group).find(Boolean);
    if (own) {
      p.group = own;
      s.players[opponent(s)].group = own === 'solid' ? 'stripe' : 'solid';
    }
  }
  if (p.group) for (const id of potted) if (id !== 0 && id !== 8) s.players[group(id) === p.group ? s.turn : opponent(s)].potted += 1;

  if (eight) {
    // The eight wins only when it is the last ball, without a foul.
    const won = !s.breaking && s.clearedBefore && !foul;
    return { over: true, winner: won ? s.turn : opponent(s), foul, why: won ? 'eight' : 'eightEarly' };
  }
  const keep = !foul && potted.some((id) => id !== 0 && (!p.group || group(id) === p.group));
  return { over: false, foul, keep };
}

function shoot(s, a, ctx) {
  const cue = s.balls.find((b) => b.id === 0);
  if (a.place) {
    need(s.inHand, 'NOT_ALLOWED');
    const { x, y } = a.place;
    need(Number.isFinite(x) && Number.isFinite(y) && x > R + PLACE / 2 && x < W - R - PLACE / 2 && y > R + PLACE / 2 && y < H - R - PLACE / 2, 'NOT_ALLOWED');
    need(s.balls.every((b) => b.id === 0 || b.in || Math.hypot(b.x - x, b.y - y) > 2 * R + PLACE / 2), 'NOT_ALLOWED');
    Object.assign(cue, { x, y, in: false });
  }
  if (cue.in) Object.assign(cue, { in: false, ...freeSpot(s.balls, 0.5, 0.5, 0) }); // after a scratch the next shooter starts from the spot
  need(Number.isFinite(a.angle) && Number.isFinite(a.power), 'NOT_ALLOWED');
  const power = Math.min(1, Math.max(0.04, a.power));
  const speed = TOP * power;
  s.clearedBefore = Boolean(s.players[s.turn].group) && left(s, s.turn) === 0;
  const shot = simulate(s.balls, Math.cos(a.angle) * speed, Math.sin(a.angle) * speed);
  s.balls = shot.balls;
  const verdict = judge(s, shot, ctx);
  s.breaking = false;
  s.shots += 1;
  move(s, 'shot', { seat: s.turn, angle: a.angle, power, paths: shot.paths, pots: shot.pots.map((x) => [x.id, x.frame, x.pocket]), first: shot.first, frames: shot.frames, fps: FPS, foul: verdict.foul, keep: Boolean(verdict.keep), placed: a.place ?? null });
  s.after = verdict;
  return Object.assign(s, { phase: 'show', due: ctx.now + Math.round(shot.seconds * 1000) + 1400 });
}

export default {
  key: 'pool', min: 2, max: 2, options: {}, defaults: {},
  start(players, _o, ctx) {
    const s = { balls: rack(ctx), players: players.map((user) => ({ user, group: null, potted: 0, misses: 0, out: false })), breaking: true, shots: 0, winner: null };
    turnTo(s, ctx.int(2), ctx);
    s.last = { n: 1, kind: 'go' };
    return s;
  },
  act(s, user, a, ctx) {
    need(s.phase === 'aim' && s.players[s.turn].user === user, 'NOT_YOUR_TURN');
    need(a.type === 'shoot');
    s.players[s.turn].misses = 0;
    return shoot(s, a, ctx);
  },
  tick(s, ctx) {
    if (s.phase === 'show') {
      const v = s.after ?? {};
      s.after = null;
      // The path is only for the animation of that shot: someone who comes later sees the balls where they stopped.
      if (s.last?.kind === 'shot') { delete s.last.paths; delete s.last.pots; }
      if (v.over) return Object.assign(s, { phase: 'over', due: null, winner: v.winner, why: v.why });
      return v.keep ? turnTo(s, s.turn, ctx) : turnTo(s, opponent(s), ctx, Boolean(v.foul));
    }
    // Time is up: the turn passes, and the other player gets the ball in hand.
    const p = s.players[s.turn];
    p.misses += 1;
    if (p.misses >= MISSES) return this.leave(s, p.user, ctx);
    move(s, 'timeout', { seat: s.turn });
    return turnTo(s, opponent(s), ctx, true);
  },
  leave(s, user, ctx) {
    const seat = s.players.findIndex((p) => p.user === user);
    if (seat < 0 || s.phase === 'over') return s;
    s.players[seat].out = true;
    move(s, 'left', { seat });
    return Object.assign(s, { phase: 'over', due: null, winner: 1 - seat, why: 'left' });
  },
  view: (s) => ({
    phase: s.phase, turn: s.turn, inHand: s.inHand, winner: s.winner, why: s.why ?? null, breaking: s.breaking,
    balls: s.balls, players: s.players.map(({ misses, ...p }, i) => ({ ...p, left: left(s, i) })),
  }),
  result(s) {
    if (s.phase !== 'over') return null;
    return rank(s.players.map((p, i) => ({ user: p.user, score: i === s.winner ? 1000 : p.potted })));
  },
};
export const _test = { rack, freeSpot };
