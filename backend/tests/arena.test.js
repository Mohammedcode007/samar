import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import arena, { LIFE } from '../src/modules/play/rules/arena.js';
import { CARD, CARDS, STARTERS, valueAt } from '../src/modules/play/rules/arena-cards.js';
import { ArenaCollection } from '../src/modules/play/arena.js';
import { Ledger, reconcile } from '../src/modules/economy/wallet.js';
import { newAdmin, newUser, raw, reset, start, stop, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
const key = () => crypto.randomUUID();

// ---------- The rules, alone ----------
const ctx = (over = {}) => ({ now: 1000, int: () => 0, ...over });
function table(decks) {
  const people = Object.keys(decks);
  const s = arena.start(people, {}, ctx({ decks: Object.fromEntries(people.map((u) => [u, decks[u].map((k) => ({ key: k, level: 1 }))])) }));
  s.turn = 0;
  return s;
}
/** Puts a card in the hand of the player whose turn it is and plays it. */
function playCard(s, cardKey, target, level = 1) {
  const p = s.players[s.turn];
  p.serial += 1;
  p.hand.unshift({ id: p.serial, key: cardKey, level });
  return arena.act(s, p.user, { type: 'play', choice: p.serial, target }, ctx());
}

describe('arena rules', () => {
  it('hits, shields, heals and passes the turn', () => {
    const s = table({ a: STARTERS, b: STARTERS });
    playCard(s, 'sapphire_blade', 'b');
    expect(s.players[1].hp).toBe(LIFE - 6);
    expect(s.turn).toBe(1);
    playCard(s, 'frost_shield');
    expect(s.players[1].shield).toBe(6);
    playCard(s, 'sapphire_blade', 'b', 5);
    expect(s.players[1]).toMatchObject({ shield: 0, hp: LIFE - 6 - (valueAt(CARD.sapphire_blade, 5) - 6) });
    playCard(s, 'dew_flower');
    expect(s.players[1].hp).toBe(Math.min(LIFE, LIFE - 6 - (valueAt(CARD.sapphire_blade, 5) - 6) + 5));
    expect(s.last.kind).toBe('play');
  });
  it('pierces the shield, poisons over turns, and the frozen lose a turn', () => {
    const s = table({ a: STARTERS, b: STARTERS, c: STARTERS });
    s.players[1].shield = 20;
    playCard(s, 'spark_dagger', 'b');
    expect(s.players[1]).toMatchObject({ shield: 20, hp: LIFE - 4 });
    playCard(s, 'emerald_wings', 'c'); // b poisons c
    expect(s.turn).toBe(2);
    expect(s.players[2].hp).toBe(LIFE - 4); // 2 at once, 2 more when c's turn began
    playCard(s, 'sand_clock', 'a'); // c freezes a
    expect(s.turn).toBe(1); // a was skipped
    expect(s.skipped).toBe('a');
  });
  it('reflects, steals, storms, and the phoenix rises once', () => {
    const s = table({ a: STARTERS, b: STARTERS });
    playCard(s, 'moon_mirror');
    playCard(s, 'sapphire_blade', 'a'); // b hits a, it comes back
    expect(s.players[0].hp).toBe(LIFE);
    expect(s.players[1].hp).toBe(LIFE - 6);
    const before = s.players[1].hand.length;
    playCard(s, 'void_magnet', 'b');
    expect(s.players[1].hand.length).toBe(before);
    expect(s.players[0].hand.length).toBe(4); // three drawn back, one taken
    playCard(s, 'phoenix_heart'); // b
    s.players[1].hp = 3;
    playCard(s, 'ember_meteor', 'b'); // a storms
    expect(s.players[1].out).toBe(false);
    expect(s.players[1].hp).toBe(valueAt(CARD.phoenix_heart, 1) * 3);
    expect(s.last.fx.map((f) => f.kind)).toContain('rise');
  });
  it('drains life from the target into mine, without what the shield stopped', () => {
    const s = table({ a: STARTERS, b: STARTERS });
    s.players[0].hp = 20;
    s.players[1].shield = 1;
    playCard(s, 'vampire_fang', 'b');
    expect(s.players[1]).toMatchObject({ shield: 0, hp: LIFE - 3 });
    expect(s.players[0].hp).toBe(23);
  });
  it('ends with the last one standing first, and with the most life after the last round', () => {
    const s = table({ a: STARTERS, b: STARTERS, c: STARTERS });
    s.players[1].hp = 2; s.players[2].hp = 2;
    playCard(s, 'ember_meteor', 'b');
    expect(s.phase).toBe('over');
    const r = arena.result(s);
    expect(r[0]).toMatchObject({ user: 'a', place: 1 });
    expect(r.find((x) => x.user === 'c').place).toBe(2); // c fell after b
    expect(r.find((x) => x.user === 'b').place).toBe(3);
    const t = table({ a: STARTERS, b: STARTERS });
    t.round = 12; t.turn = 1; t.players[0].hp = 30;
    playCard(t, 'frost_shield'); // b plays the last turn of the last round
    expect(t.phase).toBe('over');
    expect(arena.result(t)[0].user).toBe('b');
  });
  it('plays for whoever runs out of time, and removes someone who misses three times', () => {
    const s = table({ a: STARTERS, b: STARTERS });
    arena.tick(s, ctx());
    expect(s.turn).toBe(1);
    for (let i = 0; i < 3; i += 1) { s.turn = 1; s.players[1].misses = i; arena.tick(s, ctx()); }
    expect(s.players[1].out).toBe(true);
    expect(s.phase).toBe('over');
  });
  it('rejects cards that are not in the hand, and aiming at myself', () => {
    const s = table({ a: STARTERS, b: STARTERS });
    expect(() => arena.act(s, 'a', { type: 'play', choice: 999, target: 'b' }, ctx())).toThrow('NO_SUCH_CARD');
    const card = s.players[0].hand.find((c) => CARD[c.key].kind === 'hit' || CARD[c.key].kind === 'pierce' || CARD[c.key].kind === 'focus');
    if (card) expect(() => arena.act(s, 'a', { type: 'play', choice: card.id, target: 'a' }, ctx())).toThrow('BAD_TARGET');
    expect(() => arena.act(s, 'b', { type: 'play', choice: 1 }, ctx())).toThrow('NOT_YOUR_TURN');
  });
});

// ---------- Through the API ----------
describe('arena collection and matches', () => {
  let a; let b; let boss; let owner; let room;
  beforeEach(async () => {
    await reset();
    [owner, a, b, boss] = [await newUser('صاحب'), await newUser('علي'), await newUser('منى'), await newAdmin()];
    room = (await owner.as('post', '/rooms', { name: 'ساحة الكروت' })).data;
    await a.as('post', `/rooms/${room.id}/join`);
    await b.as('post', `/rooms/${room.id}/join`);
  });
  const coins = (who, n) => boss.as('post', '/admin/wallet/adjust', { userId: who.id, amount: n, reason: 'اختبار', idempotencyKey: key() });

  it('starts everyone with five cards, sells chosen cards and levels at fixed prices', async () => {
    const col = (await a.as('get', '/arena')).data;
    expect(col.deck).toEqual(STARTERS);
    expect(col.cards.filter((c) => c.level > 0).map((c) => c.key).sort()).toEqual([...STARTERS].sort());
    expect(col.cards).toHaveLength(CARDS.length);
    const rifle = col.cards.find((c) => c.key === 'storm_rifle');
    expect(rifle).toMatchObject({ level: 0, price: 1500 });
    expect(rifle.art).toMatch(/\/art\/arena\/storm_rifle\.json$/);
    expect((await a.as('post', '/arena/cards/storm_rifle/buy', { idempotencyKey: key() })).error.code).toBe('INSUFFICIENT_COINS');
    await coins(a, 3000);
    const k = key();
    expect((await a.as('post', '/arena/cards/storm_rifle/buy', { idempotencyKey: k })).data.cards.find((c) => c.key === 'storm_rifle').level).toBe(1);
    expect((await a.as('post', '/arena/cards/storm_rifle/buy', { idempotencyKey: k })).status).toBe(200); // the same tap again: once
    expect((await a.as('post', '/arena/cards/storm_rifle/buy', { idempotencyKey: key() })).error.code).toBe('ALREADY_OWNED');
    const up = (await a.as('post', '/arena/cards/storm_rifle/upgrade', { idempotencyKey: key() })).data;
    expect(up.cards.find((c) => c.key === 'storm_rifle')).toMatchObject({ level: 2, upgrade: 1400 });
    expect((await a.as('get', '/wallet')).data.balance).toBe(3000 - 1500 - 700);
    expect(await Ledger.countDocuments({ type: 'store_purchase' })).toBe(2);
    expect((await a.as('put', '/arena/deck', { deck: ['storm_rifle', ...STARTERS.slice(1)] })).data.deck[0]).toBe('storm_rifle');
    expect((await a.as('put', '/arena/deck', { deck: ['sun_crown', ...STARTERS.slice(1)] })).error.code).toBe('VALIDATION_ERROR');
    expect((await reconcile()).ok ?? true).toBeTruthy();
  });

  it('opens one free chest a day, then needs a key; owned cards become shards that level up', async () => {
    const first = (await a.as('post', '/arena/chest')).data;
    expect(CARDS.map((c) => c.key)).toContain(first.card.key);
    expect((await a.as('post', '/arena/chest')).error.code).toBe('NO_CHEST');
    await ArenaCollection.updateOne({ user: a.id }, { keys: 25, shards: 0 });
    let shards = 0;
    for (let i = 0; i < 25; i += 1) {
      const got = (await a.as('post', '/arena/chest')).data;
      if (got.duplicate) shards += got.shards;
    }
    expect((await a.as('get', '/arena')).data).toMatchObject({ keys: 0, shards });
    await ArenaCollection.updateOne({ user: a.id }, { shards: 30 });
    const up = (await a.as('post', '/arena/cards/sapphire_blade/upgrade', { idempotencyKey: key(), pay: 'shards' })).data;
    expect(up).toMatchObject({ shards: 0 });
    expect(up.cards.find((c) => c.key === 'sapphire_blade').level).toBe(2);
    expect(await Ledger.countDocuments()).toBe(0); // chests never touch coins
  });

  it('plays a match in a room; the winner gets coins from Samar and a key, within the daily limit', async () => {
    await updateSettings({ arena: { winCoins: 25, dailyCoinCap: 30 } });
    const g = (await a.as('post', `/games/room/${room.id}`, { game: 'arena', options: {} })).data;
    await b.as('post', `/games/${g.id}/join`);
    let now = (await a.as('post', `/games/${g.id}/start`)).data;
    const who = { [a.id]: a, [b.id]: b };
    for (let i = 0; i < 80 && now.status === 'live'; i += 1) {
      const p = now.view.players[now.view.turn];
      const me = who[p.user];
      const mine = (await me.as('get', `/games/${g.id}`)).data.mine;
      const rival = now.view.players.find((q) => q.user !== p.user).user;
      // Always the strongest hit in the hand, so the match ends.
      const card = mine.hand.find((c) => ['hit', 'pierce', 'double', 'storm'].includes(CARD[c.key].kind)) ?? mine.hand[0];
      now = (await me.as('post', `/games/${g.id}/act`, { type: 'play', choice: card.id, target: rival })).data;
    }
    expect(now.status).toBe('ended');
    const winner = who[now.result[0].userId];
    const loser = winner === a ? b : a;
    expect((await winner.as('get', '/wallet')).data.balance).toBe(25);
    expect((await loser.as('get', '/wallet')).data.balance).toBe(0);
    expect((await winner.as('get', '/arena')).data).toMatchObject({ keys: 1, wins: 1, played: 1, coinsToday: 25 });
    expect(await Ledger.countDocuments({ type: 'reward' })).toBe(1);
    expect((await reconcile()).ok ?? true).toBeTruthy();
  });

  it('serves the moving art of every card and of the chest', async () => {
    for (const name of [...CARDS.map((c) => c.key), 'chest']) {
      const res = await raw(`/art/arena/${name}.json`);
      expect(res.status).toBe(200);
      expect(res.body.layers.length).toBeGreaterThan(3);
    }
  });
});
