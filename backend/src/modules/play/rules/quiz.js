import { move, need, rank, shuffle } from './shared.js';

const SHOW = 4500;
const ask = (s, ctx) => {
  const q = s.questions[s.round];
  Object.assign(s, { phase: 'ask', answers: {}, askedAt: ctx.now, due: ctx.now + s.seconds * 1000 });
  move(s, 'ask', { round: s.round, q: q.id });
};
const reveal = (s, ctx) => {
  const { answer } = s.questions[s.round];
  const gained = {};
  for (const [user, a] of Object.entries(s.answers)) {
    const right = a.choice === answer;
    s.streaks[user] = right ? (s.streaks[user] ?? 0) + 1 : 0;
    if (!right) continue;
    // Half for knowing, half for speed, and a little for several in a row.
    gained[user] = 100 + Math.round(100 * Math.max(0, 1 - a.ms / (s.seconds * 1000))) + Math.min(50, (s.streaks[user] - 1) * 10);
    s.scores[user] = (s.scores[user] ?? 0) + gained[user];
    s.right[user] = (s.right[user] ?? 0) + 1;
  }
  Object.assign(s, { phase: 'reveal', gained, due: ctx.now + SHOW });
  move(s, 'reveal', { round: s.round, answer });
};

export default {
  key: 'quiz', min: 1, max: 200, open: true, teams: true, deck: 'quiz-questions',
  options: { rounds: [5, 10, 15, 20], seconds: [10, 15, 20] }, defaults: { rounds: 10, seconds: 15 },
  start(players, o, ctx) {
    const questions = ctx.deck.slice(0, o.rounds).map((q) => {
      const order = shuffle(q.optionsAr.map((_, i) => i), ctx);
      return { id: q.id, ar: q.textAr, en: q.textEn || q.textAr, optionsAr: order.map((i) => q.optionsAr[i]), optionsEn: order.map((i) => (q.optionsEn.length === q.optionsAr.length ? q.optionsEn : q.optionsAr)[i]), answer: order.indexOf(q.answer - 1) };
    });
    need(questions.length >= 3, 'NO_CONTENT');
    const s = { seconds: o.seconds, round: 0, questions, scores: Object.fromEntries(players.map((p) => [p, 0])), right: {}, streaks: {}, gained: {} };
    ask(s, ctx);
    return s;
  },
  join: (s, user) => { s.scores[user] ??= 0; },
  act(s, user, a, ctx) {
    need(a.type === 'answer' && s.phase === 'ask' && a.round === s.round, 'TOO_LATE');
    need(!s.answers[user], 'ALREADY');
    need(Number.isInteger(a.choice) && a.choice >= 0 && a.choice < s.questions[s.round].optionsAr.length);
    s.answers[user] = { choice: a.choice, ms: ctx.now - s.askedAt };
    if (ctx.present?.length && ctx.present.every((p) => s.answers[p])) reveal(s, ctx);
  },
  tick(s, ctx) {
    if (s.phase === 'ask') return reveal(s, ctx);
    s.round += 1;
    if (s.round < s.questions.length) return ask(s, ctx);
    return Object.assign(s, { phase: 'over', due: null });
  },
  view(s) {
    const q = s.questions[Math.min(s.round, s.questions.length - 1)];
    const open = s.phase === 'reveal';
    const { answer, ...asked } = q;
    return {
      phase: s.phase, round: s.round, rounds: s.questions.length, seconds: s.seconds, question: { ...asked, ...(open && { answer }) }, scores: s.scores, right: s.right, streaks: s.streaks,
      answered: Object.keys(s.answers), gained: open ? s.gained : {},
      picked: open ? q.optionsAr.map((_, i) => Object.values(s.answers).filter((a) => a.choice === i).length) : null,
    };
  },
  secret: (s, user) => ({ choice: s.answers[user]?.choice ?? null }),
  result: (s) => (s.phase === 'over' ? rank(Object.entries(s.scores).map(([user, score]) => ({ user, score }))) : null),
};
