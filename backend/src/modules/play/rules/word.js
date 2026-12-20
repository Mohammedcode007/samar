import { foldText } from '../../../lib/names.js';
import { MISSES, bad, move, need, rank } from './shared.js';

const SHOW = 5000;
/** "الأهرامات" and "اهرامات" are the same answer. */
export const plain = (v) => foldText(v).replace(/[^\p{L}\p{N}]/gu, '').replace(/^ال(?=.{2,})/, '');
function open(s, ctx) {
  Object.assign(s, { phase: 'hint', guesses: [], hints: [], solvedBy: null, due: ctx.now + s.seconds * 1000, startedAt: ctx.now });
  move(s, 'turn', { round: s.round, seat: s.order[s.round] });
}
function close(s, ctx) { Object.assign(s, { phase: 'reveal', due: ctx.now + SHOW }); move(s, 'reveal', { round: s.round, by: s.solvedBy }); }
export default {
  key: 'word', min: 2, max: 12, deck: 'secret-words',
  options: { seconds: [45, 60, 90] }, defaults: { seconds: 60 },
  start(players, o, ctx) {
    const order = players.length < 4 ? [...players, ...players] : players;
    const words = ctx.deck.slice(0, order.length).map((w) => ({ ar: w.nameAr, en: w.nameEn, hint: w.hint }));
    need(words.length === order.length, 'NO_CONTENT');
    const s = { seconds: o.seconds, round: 0, order, words, scores: Object.fromEntries(players.map((p) => [p, 0])), out: [], missed: {} };
    open(s, ctx);
    return s;
  },
  act(s, user, a, ctx) {
    need(s.phase === 'hint', 'TOO_LATE');
    const teller = s.order[s.round];
    const w = s.words[s.round];
    const text = String(a.text ?? '').trim().slice(0, 80);
    const said = plain(text);
    need(said);
    const answers = [plain(w.ar), plain(w.en)];
    if (a.type === 'hint') {
      need(user === teller, 'NOT_YOUR_TURN');
      if (answers.some((x) => x.length > 1 && said.includes(x))) bad('SAID_THE_WORD');
      need(s.hints.length < 12);
      s.hints.push(text);
      s.missed[user] = 0;
      return move(s, 'hint', { text });
    }
    need(a.type === 'guess' && user !== teller && user in s.scores);
    const right = answers.includes(said);
    s.guesses = [...s.guesses.slice(-29), { user, text: right ? null : text }];
    move(s, 'guess', { user, text: right ? null : text, right });
    if (!right) return s;
    // Quicker is worth more, and the one who explained well gets a share.
    const speed = Math.round(50 * Math.max(0, 1 - (ctx.now - s.startedAt) / (s.seconds * 1000)));
    s.scores[user] += 100 + speed;
    s.scores[teller] += 60;
    s.solvedBy = user;
    return close(s, ctx);
  },
  tick(s, ctx) {
    if (s.phase === 'hint') {
      const t = s.order[s.round];
      if (!s.hints.length && (s.missed[t] = (s.missed[t] ?? 0) + 1) >= MISSES - 1) s.out.push(t);
      return close(s, ctx);
    }
    do s.round += 1; while (s.round < s.order.length && s.out.includes(s.order[s.round]));
    if (s.round < s.order.length && Object.keys(s.scores).filter((u) => !s.out.includes(u)).length > 1) return open(s, ctx);
    return Object.assign(s, { phase: 'over', due: null });
  },
  leave(s, user, ctx) {
    if (!(user in s.scores) || s.out.includes(user) || s.phase === 'over') return s;
    s.out.push(user);
    if (Object.keys(s.scores).filter((u) => !s.out.includes(u)).length < 2) return Object.assign(s, { phase: 'over', due: null });
    return s.phase === 'hint' && s.order[s.round] === user ? close(s, ctx) : s;
  },
  view: (s) => { const i = Math.min(s.round, s.order.length - 1); return { phase: s.phase, round: i, rounds: s.order.length, seconds: s.seconds, teller: s.order[i], letters: [...s.words[i].ar].length, category: s.words[i].hint, hints: s.hints, guesses: s.guesses, solvedBy: s.solvedBy, word: s.phase === 'hint' ? null : { ar: s.words[i].ar, en: s.words[i].en }, scores: s.scores, out: s.out }; },
  secret: (s, user) => (s.phase === 'hint' && s.order[s.round] === user ? { word: { ar: s.words[s.round].ar, en: s.words[s.round].en } } : null),
  result: (s) => (s.phase === 'over' ? rank(Object.entries(s.scores).map(([user, score]) => ({ user, score }))) : null),
};
