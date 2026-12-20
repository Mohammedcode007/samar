import { move, need, rank } from './shared.js';

const PENALTY = 2500;
const problem = (level, ctx) => {
  const kind = ctx.int(level < 4 ? 2 : 3);
  const big = 10 + level * 4;
  let a; let b; let value; let sign;
  if (kind === 0) { a = 2 + ctx.int(big); b = 2 + ctx.int(big); value = a + b; sign = '+'; }
  else if (kind === 1) { b = 1 + ctx.int(big); value = 1 + ctx.int(big); a = b + value; sign = '−'; }
  else { a = 2 + ctx.int(9); b = 2 + ctx.int(9); value = a * b; sign = '×'; }
  const choices = new Set([value]);
  while (choices.size < 4) { const near = value + (1 + ctx.int(9)) * (ctx.int(2) ? 1 : -1); if (near >= 0) choices.add(near); }
  const list = [...choices].sort((x, y) => x - y);
  return { text: `${a} ${sign} ${b}`, choices: list, answer: list.indexOf(value) };
};
const runner = (ctx) => ({ at: 0, level: 0, wrong: 0, until: 0, q: problem(0, ctx), n: 0, done: null });

export default {
  key: 'race', min: 1, max: 100, open: true, teams: true,
  options: { goal: [10, 15, 20], seconds: [60, 90, 120] }, defaults: { goal: 10, seconds: 90 },
  start(players, o, ctx) {
    return { goal: o.goal, phase: 'run', startedAt: ctx.now, due: ctx.now + o.seconds * 1000, finished: 0, runners: Object.fromEntries(players.map((p) => [p, runner(ctx)])), last: { n: 1, kind: 'go' } };
  },
  join: (s, user, ctx) => { s.runners[user] ??= runner(ctx); },
  act(s, user, a, ctx) {
    const r = s.runners[user];
    need(r && s.phase === 'run' && a.type === 'answer', 'TOO_LATE');
    need(!r.done, 'ALREADY');
    need(ctx.now >= r.until, 'WAIT');
    need(a.n === r.n, 'TOO_LATE');
    const right = a.choice === r.q.answer;
    if (right) { r.at += 1; r.level += 1; } else { r.wrong += 1; r.until = ctx.now + PENALTY; }
    if (r.at >= s.goal) { s.finished += 1; r.done = { place: s.finished, ms: ctx.now - s.startedAt }; } else { r.q = problem(r.level, ctx); }
    r.n += 1;
    move(s, right ? 'forward' : 'slip', { user, at: r.at, done: Boolean(r.done) });
    const left = Object.values(s.runners).filter((x) => !x.done).length;
    // The race ends when three are home, or nobody is left on the road.
    if (!left || (s.finished >= 3 && !ctx.teams)) Object.assign(s, { phase: 'over', due: null });
  },
  tick: (s) => Object.assign(s, { phase: 'over', due: null }),
  view: (s) => ({ phase: s.phase, goal: s.goal, runners: Object.fromEntries(Object.entries(s.runners).map(([u, r]) => [u, { at: r.at, wrong: r.wrong, done: r.done }])) }),
  secret: (s, user) => { const r = s.runners[user]; return r && { n: r.n, text: r.q.text, choices: r.q.choices, until: r.until }; },
  // The first home wins; among the rest, whoever went further with fewer slips.
  result: (s) => (s.phase === 'over' ? rank(Object.entries(s.runners).map(([user, r]) => ({ user, score: r.at * 10 + (r.done ? Math.max(0, 60 - r.done.place * 10) : 0) }))) : null),
};
