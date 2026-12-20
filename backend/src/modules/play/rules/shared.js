/**
 * The rules of each game, as plain functions over a plain object: no database, no sockets, no clock of their own.
 *
 *   start(players, options, ctx)      → state
 *   act(state, user, action, ctx)     → changes the state, or throws Rule(code)
 *   tick(state, ctx)                  → the time for a step is over
 *   view(state)                       → what everyone may see
 *   secret(state, user)               → what only this player may see (optional)
 *   result(state)                     → null while it runs, then [{ user, score, place }]
 *
 * ctx = { now, int(max), pick(list, n), deck } — `int` is a cryptographic random number made on the server.
 * state.due is when tick must run. state.last describes the last move, with a number that grows, so that a phone
 * can play its animation exactly once.
 */
export class Rule extends Error {}
export const bad = (code = 'NOT_ALLOWED') => { throw new Rule(code); };
export const need = (ok, code) => { if (!ok) bad(code); };
export const move = (state, kind, data) => { state.last = { n: (state.last?.n ?? 0) + 1, kind, ...data }; };
export const shuffle = (list, ctx) => {
  const out = [...list];
  for (let i = out.length - 1; i > 0; i -= 1) { const j = ctx.int(i + 1); [out[i], out[j]] = [out[j], out[i]]; }
  return out;
};
/** Equal scores share a place: 1, 2, 2, 4. */
export const rank = (rows) => {
  const sorted = [...rows].sort((a, b) => b.score - a.score);
  return sorted.map((r) => ({ ...r, place: sorted.findIndex((x) => x.score === r.score) + 1 }));
};
/** Someone who misses this many turns in a row has left the table. */
export const MISSES = 3;
