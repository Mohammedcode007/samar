import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { logger } from '../../lib/infra.js';
import { env } from '../../config/env.js';
import { getSettings } from '../settings/settings.js';
import { credit, ensureWallet, idempotencyKey, once, pushWallet, spend } from '../economy/wallet.js';
import { notify } from '../notifications/notifications.service.js';
import { onGameEnd } from './games.js';
import { CARD, CARDS, DECK_SIZE, MAX_LEVEL, RARITY, STARTERS, valueAt } from './rules/arena-cards.js';

/**
 * The cards people own for «ساحة سمر», and what coins do here:
 *   - buy one chosen card at its fixed price, or level a card up at a fixed price (never a random prize);
 *   - chests are free: one a day, and a key for each win (a few a day); a card already owned becomes shards,
 *     which level cards up like coins do;
 *   - the winner of a match gets coins from Samar, up to a daily limit. Nothing a player pays goes to another.
 */
const { Schema } = mongoose;
const collectionSchema = new Schema({
  user: { type: Schema.Types.ObjectId, required: true, unique: true },
  cards: { type: Map, of: Number, default: () => Object.fromEntries(STARTERS.map((k) => [k, 1])) }, // key → level
  deck: { type: [String], default: () => [...STARTERS] },
  shards: { type: Number, default: 0 },
  keys: { type: Number, default: 0 },
  freeDay: { type: String, default: '' }, // the Cairo day of the last free chest
  day: { type: String, default: '' }, // the day the counters below are for
  coinsToday: { type: Number, default: 0 },
  keysToday: { type: Number, default: 0 },
  wins: { type: Number, default: 0 },
  played: { type: Number, default: 0 },
  chests: { type: Number, default: 0 },
}, { timestamps: true, collection: 'arena_collections' });
export const ArenaCollection = mongoose.model('ArenaCollection', collectionSchema);

const cairoDay = (d = new Date()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d);
const art = (key) => `${env.APP_BASE_URL.replace(/\/+$/, '')}/art/arena/${key}.json`;
async function mine(user) {
  return ArenaCollection.findOneAndUpdate({ user }, { $setOnInsert: { user } }, { upsert: true, returnDocument: 'after' }).lean();
}
const level = (col, key) => (col.cards instanceof Map ? col.cards.get(key) : col.cards?.[key]) ?? 0;

/** The decks for a match: five owned cards each, with their levels. */
export async function decksOf(userIds) {
  const rows = await ArenaCollection.find({ user: { $in: userIds } }).lean();
  const byUser = new Map(rows.map((r) => [String(r.user), r]));
  return Object.fromEntries(userIds.map((u) => {
    const col = byUser.get(String(u));
    const keys = (col?.deck?.length === DECK_SIZE ? col.deck : STARTERS).filter((k) => CARD[k]);
    return [String(u), keys.map((key) => ({ key, level: Math.max(1, col ? level(col, key) : 1) }))];
  }));
}

const priceOf = async (card) => Math.round(RARITY[card.rarity].price * (await getSettings()).arena.priceFactor);
const upgradeOf = async (card, lvl) => Math.round(RARITY[card.rarity].upgrade * lvl * (await getSettings()).arena.priceFactor);
const shardsFor = (lvl) => 30 * lvl;

// ---------- What phones see ----------
const CardDto = z.object({
  key: z.string(), nameAr: z.string(), nameEn: z.string(), rarity: z.string(), kind: z.string(), color: z.string(), type: z.string(),
  art: z.string(), level: z.number().describe('0: not owned'), value: z.number(), nextValue: z.number().nullable(),
  price: z.number().nullable().describe('coins to buy it; null when owned'), upgrade: z.number().nullable().describe('coins for the next level; null at the top'), upgradeShards: z.number().nullable(),
});
const CollectionDto = z.object({
  cards: z.array(CardDto), deck: z.array(z.string()), shards: z.number(), keys: z.number(), freeChest: z.boolean(),
  wins: z.number(), played: z.number(), coinsToday: z.number(), coinCap: z.number(), winCoins: z.number(), deckSize: z.number(), maxLevel: z.number(),
});
async function toCollection(col) {
  const { arena } = await getSettings();
  const today = cairoDay();
  const cards = await Promise.all(CARDS.map(async (c) => {
    const lvl = level(col, c.key);
    return {
      key: c.key, nameAr: c.ar, nameEn: c.en, rarity: c.rarity, kind: c.kind, color: c.color, type: c.type, art: art(c.key), level: lvl,
      value: valueAt(c, Math.max(1, lvl)), nextValue: lvl && lvl < MAX_LEVEL ? valueAt(c, lvl + 1) : null,
      price: lvl ? null : await priceOf(c), upgrade: lvl && lvl < MAX_LEVEL ? await upgradeOf(c, lvl) : null, upgradeShards: lvl && lvl < MAX_LEVEL ? shardsFor(lvl) : null,
    };
  }));
  return {
    cards, deck: col.deck, shards: col.shards, keys: col.keys, freeChest: col.freeDay !== today, wins: col.wins, played: col.played,
    coinsToday: col.day === today ? col.coinsToday : 0, coinCap: arena.dailyCoinCap, winCoins: arena.winCoins, deckSize: DECK_SIZE, maxLevel: MAX_LEVEL,
  };
}

const api = createApi('Arena', '/api/v1/arena');
export default api;
const byKey = z.object({ key: z.enum(CARDS.map((c) => c.key)) });

api.route({ method: 'get', path: '/', summary: 'My cards, my deck, my chests', response: CollectionDto, handler: async ({ user }) => toCollection(await mine(user._id)) });

api.route({
  method: 'put', path: '/deck', summary: 'Choose the five cards I play with', limit: [60, 60],
  body: z.object({ deck: z.array(z.string()).length(DECK_SIZE) }), response: CollectionDto,
  handler: async ({ user, body }) => {
    const col = await mine(user._id);
    const keys = [...new Set(body.deck)];
    if (keys.length !== DECK_SIZE || keys.some((k) => !CARD[k] || !level(col, k))) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'deck', message: 'five different cards you own' }] });
    return toCollection(await ArenaCollection.findOneAndUpdate({ _id: col._id }, { deck: keys }, { returnDocument: 'after' }).lean());
  },
});

api.route({
  method: 'post', path: '/cards/:key/buy', summary: 'Buy one chosen card at its fixed price', limit: [30, 60],
  params: byKey, body: z.object({ idempotencyKey }), response: CollectionDto,
  handler: async ({ user, params, body }) => {
    const card = CARD[params.key];
    await ensureWallet(user._id);
    await mine(user._id);
    const key = `arena:buy:${user._id}:${body.idempotencyKey}`;
    await once(key, () => null, async (session) => {
      const col = await ArenaCollection.findOne({ user: user._id }).session(session).lean();
      if (level(col, card.key)) throw new AppError('ALREADY_OWNED');
      await spend(session, { user: user._id, amount: await priceOf(card), type: 'store_purchase', key, to: 'platform:arena', ref: { kind: 'arena_card', id: col._id }, note: `ساحة سمر: ${card.ar}` });
      await ArenaCollection.updateOne({ _id: col._id }, { $set: { [`cards.${card.key}`]: 1 } }, { session });
    });
    await pushWallet(user._id);
    return toCollection(await mine(user._id));
  },
});

api.route({
  method: 'post', path: '/cards/:key/upgrade', summary: 'Level a card up, with coins or shards (fixed prices)', limit: [60, 60],
  params: byKey, body: z.object({ idempotencyKey, pay: z.enum(['coins', 'shards']).default('coins') }), response: CollectionDto,
  handler: async ({ user, params, body }) => {
    const card = CARD[params.key];
    await ensureWallet(user._id);
    await mine(user._id);
    const key = `arena:up:${user._id}:${body.idempotencyKey}`;
    if (body.pay === 'shards') {
      const col = await mine(user._id);
      const lvl = level(col, card.key);
      if (!lvl) throw new AppError('NOT_AVAILABLE');
      if (lvl >= MAX_LEVEL) throw new AppError('LIMIT_REACHED');
      const need = shardsFor(lvl);
      const done = await ArenaCollection.updateOne({ _id: col._id, shards: { $gte: need }, [`cards.${card.key}`]: lvl }, { $inc: { shards: -need, [`cards.${card.key}`]: 1 } });
      if (!done.modifiedCount) throw new AppError('INSUFFICIENT_SHARDS', { missing: Math.max(0, need - col.shards) });
      return toCollection(await mine(user._id));
    }
    await once(key, () => null, async (session) => {
      const col = await ArenaCollection.findOne({ user: user._id }).session(session).lean();
      const lvl = level(col, card.key);
      if (!lvl) throw new AppError('NOT_AVAILABLE');
      if (lvl >= MAX_LEVEL) throw new AppError('LIMIT_REACHED');
      await spend(session, { user: user._id, amount: await upgradeOf(card, lvl), type: 'store_purchase', key, to: 'platform:arena', ref: { kind: 'arena_upgrade', id: col._id }, note: `ساحة سمر: ${card.ar} ← ${lvl + 1}` });
      await ArenaCollection.updateOne({ _id: col._id }, { $set: { [`cards.${card.key}`]: lvl + 1 } }, { session });
    });
    await pushWallet(user._id);
    return toCollection(await mine(user._id));
  },
});

/** A free chest: today's, or one key. The card is drawn on the server; one already owned turns into shards. */
api.route({
  method: 'post', path: '/chest', summary: 'Open a free chest (the daily one, or with a key earned by winning)', limit: [30, 60],
  response: z.object({ card: CardDto, duplicate: z.boolean(), shards: z.number(), collection: CollectionDto }),
  handler: async ({ user }) => {
    const col = await mine(user._id);
    const today = cairoDay();
    const free = col.freeDay !== today;
    if (!free && col.keys < 1) throw new AppError('NO_CHEST');
    const claimed = await ArenaCollection.updateOne(
      free ? { _id: col._id, freeDay: { $ne: today } } : { _id: col._id, keys: { $gte: 1 } },
      free ? { $set: { freeDay: today }, $inc: { chests: 1 } } : { $inc: { keys: -1, chests: 1 } },
    );
    if (!claimed.modifiedCount) throw new AppError('NO_CHEST');
    const total = CARDS.reduce((n, c) => n + RARITY[c.rarity].weight, 0);
    let roll = crypto.randomInt(total);
    const card = CARDS.find((c) => (roll -= RARITY[c.rarity].weight) < 0);
    const owned = level(col, card.key) > 0;
    const shards = owned ? RARITY[card.rarity].shards : 0;
    await ArenaCollection.updateOne({ _id: col._id }, owned ? { $inc: { shards } } : { $set: { [`cards.${card.key}`]: 1 } });
    const collection = await toCollection(await mine(user._id));
    return { card: collection.cards.find((c) => c.key === card.key), duplicate: owned, shards, collection };
  },
});

// ---------- After a match ----------
onGameEnd.push(async (game) => {
  if (game.game !== 'arena' || game.status !== 'ended' || !game.result || game.result.length < 2) return;
  const { arena } = await getSettings();
  const today = cairoDay();
  const left = new Set(game.players.filter((p) => p.left).map((p) => String(p.user)));
  for (const r of game.result) {
    const user = String(r.user);
    if (left.has(user)) continue;
    const col = await mine(user);
    const fresh = col.day !== today;
    const coinsToday = fresh ? 0 : col.coinsToday;
    const keysToday = fresh ? 0 : col.keysToday;
    const won = r.place === 1;
    const prize = won ? arena.winCoins : r.place === 2 && game.result.length >= 3 ? arena.secondCoins : 0;
    const coins = Math.max(0, Math.min(prize, arena.dailyCoinCap - coinsToday));
    const keys = won ? Math.max(0, Math.min(arena.keysPerWin, arena.dailyKeyCap - keysToday)) : 0;
    await ArenaCollection.updateOne({ _id: col._id }, { $set: { day: today, coinsToday: coinsToday + coins, keysToday: keysToday + keys }, $inc: { keys, played: 1, wins: won ? 1 : 0 } });
    if (coins > 0) {
      try {
        await ensureWallet(user);
        const key = `arena:win:${game._id}:${user}`;
        await once(key, () => null, (session) => credit(session, { user, promo: coins, type: 'reward', key, from: 'platform:games', ref: { kind: 'game', id: game._id }, note: 'ساحة سمر' }));
        await pushWallet(user);
      } catch (err) { logger.error({ err, user }, 'arena prize failed'); }
    }
    if (coins || keys) await notify({ user, kind: 'coins', data: { event: 'arena_prize', coins, keys, route: '/arena' } }).catch(() => {});
  }
});
