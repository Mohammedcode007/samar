import { AIMED, CARD, DECK_SIZE, STARTERS, valueAt } from './arena-cards.js';
import { MISSES, move, need, rank, shuffle } from './shared.js';

/**
 * «ساحة سمر»: 2 to 6 players, each with the five cards of their deck. Three in the hand; play one a turn.
 * The last one standing wins; after 12 rounds, the most life wins. Nothing is staked: the cards are owned,
 * and the coins a winner gets come from Samar (see ../arena.js).
 */
export const LIFE = 40;
export const ROUNDS = 12;
const TURN = 25_000;
const HAND = 3;

const alive = (s) => s.players.filter((p) => !p.out);
const seatOf = (s, user) => s.players.findIndex((p) => p.user === user);

function draw(p, ctx) {
  while (p.hand.length < HAND) {
    if (!p.pile.length) p.pile = shuffle(p.deck, ctx);
    const c = p.pile.pop();
    p.serial += 1;
    p.hand.push({ id: p.serial, key: c.key, level: c.level });
  }
}

/** Damage to one player, through reflect, shield and the phoenix. Returns what happened, for the animation. */
function hurt(s, from, to, amount, { pierce = false, bounce = true } = {}) {
  const t = s.players[to];
  if (t.out || amount <= 0) return [];
  if (t.reflect && bounce && from !== to) {
    t.reflect = false;
    return [{ seat: to, kind: 'reflect' }, ...hurt(s, to, from, amount, { pierce, bounce: false })];
  }
  let left = amount;
  let blocked = 0;
  if (!pierce && t.shield > 0) {
    blocked = Math.min(t.shield, left);
    t.shield -= blocked;
    left -= blocked;
  }
  t.hp -= left;
  const out = [{ seat: to, kind: 'damage', amount: left, blocked }];
  if (t.hp <= 0) {
    if (t.phoenix > 0) {
      t.hp = t.phoenix;
      t.phoenix = 0;
      out.push({ seat: to, kind: 'rise', amount: t.hp });
    } else {
      t.hp = 0;
      t.out = true;
      s.fallen.push(t.user);
      out.push({ seat: to, kind: 'fall' });
    }
  }
  return out;
}

function over(s) {
  return Object.assign(s, { phase: 'over', due: null });
}
function finished(s) {
  return alive(s).length <= 1 || s.round > ROUNDS;
}

/** The next player who can play; poison bites at the start of a turn, and the frozen skip one. */
function next(s, ctx) {
  for (let guard = 0; guard < s.players.length * 3; guard += 1) {
    if (finished(s)) return over(s);
    let k = s.turn;
    do {
      k = (k + 1) % s.players.length;
      if (k === 0) s.round += 1;
    } while (s.players[k].out);
    if (s.round > ROUNDS) return over(s);
    s.turn = k;
    const p = s.players[k];
    const ticks = [];
    if (p.poison?.turns > 0) {
      ticks.push(...hurt(s, k, k, p.poison.amount, { pierce: true, bounce: false }).map((e) => ({ ...e, kind: e.kind === 'damage' ? 'poison' : e.kind })));
      p.poison.turns -= 1;
      if (!p.poison.turns) p.poison = null;
    }
    if (ticks.length) s.ticks = ticks;
    if (p.out) continue;
    if (p.frozen) {
      p.frozen = false;
      s.skipped = p.user;
      continue;
    }
    s.due = ctx.now + TURN;
    return s;
  }
  return over(s);
}

function play(s, seat, cardId, targetUser, ctx) {
  const me = s.players[seat];
  const at = me.hand.findIndex((c) => c.id === cardId);
  need(at >= 0, 'NO_SUCH_CARD');
  const card = me.hand[at];
  const def = CARD[card.key];
  const v = valueAt(def, card.level);
  let target = seat;
  if (AIMED.has(def.kind)) {
    target = seatOf(s, targetUser);
    need(target >= 0 && target !== seat && !s.players[target].out, 'BAD_TARGET');
  }
  me.hand.splice(at, 1);
  s.ticks = null;
  s.skipped = null;
  const fx = [];
  // A focus (from the owl eye) doubles the next hit, then it is used.
  const boost = (n) => {
    if (!me.focus) return n;
    me.focus = false;
    return n * 2;
  };
  switch (def.kind) {
    case 'hit': fx.push(...hurt(s, seat, target, boost(v))); break;
    case 'pierce': fx.push(...hurt(s, seat, target, boost(v), { pierce: true })); break;
    case 'double': fx.push(...hurt(s, seat, target, boost(v)), ...hurt(s, seat, target, v)); break;
    case 'poison':
      fx.push(...hurt(s, seat, target, boost(v)));
      if (!s.players[target].out) s.players[target].poison = { amount: v, turns: 3 };
      fx.push({ seat: target, kind: 'poisoned', amount: v });
      break;
    case 'freeze':
      fx.push(...hurt(s, seat, target, boost(v)));
      if (!s.players[target].out) s.players[target].frozen = true;
      fx.push({ seat: target, kind: 'frozen' });
      break;
    case 'steal': {
      fx.push(...hurt(s, seat, target, boost(v)));
      const them = s.players[target];
      if (them.hand.length) {
        const [taken] = them.hand.splice(ctx.int(them.hand.length), 1);
        me.serial += 1;
        me.hand.push({ ...taken, id: me.serial });
        fx.push({ seat: target, kind: 'stolen', card: taken.key });
        draw(them, ctx);
      }
      break;
    }
    case 'focus':
      fx.push(...hurt(s, seat, target, v));
      me.focus = true;
      fx.push({ seat, kind: 'focus' });
      break;
    case 'drain': {
      const hits = hurt(s, seat, target, boost(v));
      fx.push(...hits);
      const took = hits.filter((h) => h.kind === 'damage' && h.seat === target).reduce((n, h) => n + h.amount, 0);
      if (took > 0 && !me.out) {
        me.hp = Math.min(me.max, me.hp + took);
        fx.push({ seat, kind: 'heal', amount: took });
      }
      break;
    }
    case 'storm':
      for (const [k, p] of s.players.entries()) if (k !== seat && !p.out) fx.push(...hurt(s, seat, k, boost(v)));
      break;
    case 'shield':
      me.shield = Math.min(30, me.shield + v);
      fx.push({ seat, kind: 'shield', amount: v });
      break;
    case 'heal':
      me.hp = Math.min(me.max, me.hp + v);
      me.poison = null;
      fx.push({ seat, kind: 'heal', amount: v });
      break;
    case 'reflect':
      me.reflect = true;
      fx.push({ seat, kind: 'reflect_on' });
      break;
    case 'phoenix':
      me.hp = Math.min(me.max, me.hp + v);
      me.phoenix = v * 3;
      fx.push({ seat, kind: 'heal', amount: v }, { seat, kind: 'phoenix' });
      break;
    default: break;
  }
  draw(me, ctx);
  move(s, 'play', { seat, card: card.key, level: card.level, target, fx });
  return next(s, ctx);
}

export default {
  key: 'arena', min: 2, max: 6, options: {}, defaults: {},
  /** The decks are read from the database before the game starts (see games.js). */
  async prepare(people) {
    const { decksOf } = await import('../arena.js');
    return { decks: await decksOf(people) };
  },
  start(people, _o, ctx) {
    const players = people.map((user) => {
      const deck = (ctx.decks?.[user] ?? STARTERS.map((key) => ({ key, level: 1 }))).slice(0, DECK_SIZE);
      const p = { user, hp: LIFE, max: LIFE, shield: 0, poison: null, frozen: false, reflect: false, focus: false, phoenix: 0, out: false, misses: 0, deck, pile: [], hand: [], serial: 0 };
      draw(p, ctx);
      return p;
    });
    return { players, turn: ctx.int(players.length), round: 1, phase: 'play', fallen: [], ticks: null, skipped: null, due: ctx.now + TURN, last: { n: 1, kind: 'go' } };
  },
  act(s, user, a, ctx) {
    const seat = seatOf(s, user);
    need(s.phase === 'play' && seat === s.turn, 'NOT_YOUR_TURN');
    need(a.type === 'play' && Number.isInteger(a.choice), 'NOT_ALLOWED');
    s.players[seat].misses = 0;
    return play(s, seat, a.choice, a.target, ctx);
  },
  tick(s, ctx) {
    const seat = s.turn;
    const p = s.players[seat];
    p.misses += 1;
    if (p.misses >= MISSES) {
      p.out = true;
      p.hp = 0;
      s.fallen.push(p.user);
      move(s, 'left', { seat });
      return next(s, ctx);
    }
    // Time is up: the first card goes to a random rival.
    const card = p.hand[0];
    const rivals = s.players.map((q, k) => (k !== seat && !q.out ? q.user : null)).filter(Boolean);
    return play(s, seat, card.id, rivals[ctx.int(rivals.length)], ctx);
  },
  leave(s, user, ctx) {
    const seat = seatOf(s, user);
    if (seat < 0 || s.phase === 'over' || s.players[seat].out) return s;
    s.players[seat].out = true;
    s.players[seat].hp = 0;
    s.fallen.push(user);
    move(s, 'left', { seat });
    if (seat === s.turn) return next(s, ctx);
    if (finished(s)) return over(s);
    return s;
  },
  view: (s) => ({
    phase: s.phase, turn: s.turn, round: s.round, rounds: ROUNDS, life: LIFE, ticks: s.ticks, skipped: s.skipped,
    players: s.players.map((p) => ({ user: p.user, hp: p.hp, max: p.max, shield: p.shield, poison: p.poison?.turns ?? 0, frozen: p.frozen, reflect: p.reflect, focus: p.focus, phoenix: p.phoenix > 0, out: p.out, cards: p.hand.length })),
  }),
  secret: (s, user) => {
    const p = s.players.find((q) => q.user === user);
    return p ? { hand: p.hand, deck: p.deck.map((c) => c.key) } : null;
  },
  /** Places: the last standing first; then by life; those who fell earlier come after those who fell later. */
  result: (s) => {
    if (s.phase !== 'over') return null;
    const fell = (u) => s.fallen.indexOf(u);
    return rank(s.players.map((p) => ({ user: p.user, score: p.out ? 10 + fell(p.user) : 100 + p.hp })));
  },
};
