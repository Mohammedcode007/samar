import { MISSES, move, need, rank } from './shared.js';

export const COLS = 7;
export const ROWS = 6;
const TURN = 20_000;
const at = (s, c, r) => s.board[c]?.[r];
function four(s, col, row, who) {
  for (const [dc, dr] of [[1, 0], [0, 1], [1, 1], [1, -1]]) {
    const cells = [[col, row]];
    for (const way of [1, -1]) for (let k = 1; at(s, col + dc * k * way, row + dr * k * way) === who; k += 1) cells.push([col + dc * k * way, row + dr * k * way]);
    if (cells.length >= 4) return cells;
  }
  return null;
}
const over = (s, winner, line = null) => Object.assign(s, { phase: 'over', due: null, winner, line });
function drop(s, col, ctx) {
  const who = s.turn;
  const row = s.board[col].length;
  s.board[col].push(who);
  const line = four(s, col, row, who);
  move(s, 'drop', { seat: who, col, row });
  if (line) return over(s, who, line);
  if (s.board.every((c) => c.length === ROWS)) return over(s, null);
  return Object.assign(s, { turn: 1 - who, due: ctx.now + TURN });
}
export default {
  key: 'connect4', min: 2, max: 2, options: {}, defaults: {},
  start: (players, _o, ctx) => ({ players: players.map((user) => ({ user, misses: 0 })), board: Array.from({ length: COLS }, () => []), turn: ctx.int(2), phase: 'play', winner: null, line: null, due: ctx.now + TURN, last: { n: 1, kind: 'go' } }),
  act(s, user, a, ctx) {
    need(s.phase === 'play' && s.players[s.turn].user === user, 'NOT_YOUR_TURN');
    need(a.type === 'drop' && Number.isInteger(a.col) && s.board[a.col]?.length < ROWS);
    s.players[s.turn].misses = 0;
    return drop(s, a.col, ctx);
  },
  tick(s, ctx) {
    const p = s.players[s.turn];
    p.misses += 1;
    if (p.misses >= MISSES) return over(s, 1 - s.turn);
    const free = s.board.map((c, i) => (c.length < ROWS ? i : -1)).filter((i) => i >= 0);
    return drop(s, free[ctx.int(free.length)], ctx);
  },
  leave(s, user) { const seat = s.players.findIndex((p) => p.user === user); return seat < 0 || s.phase === 'over' ? s : over(s, 1 - seat); },
  view: (s) => ({ phase: s.phase, turn: s.turn, board: s.board, winner: s.winner, line: s.line, players: s.players.map((p) => ({ user: p.user })) }),
  result: (s) => (s.phase === 'over' ? rank(s.players.map((p, i) => ({ user: p.user, score: s.winner === null ? 50 : s.winner === i ? 100 : 0 }))) : null),
};
