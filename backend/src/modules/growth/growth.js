import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, logger, pairKey, redis } from '../../lib/infra.js';
import { emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { Catalog, Item, view } from '../catalog/catalog.js';
import { UserStat, levelOf } from '../engagement/appearance.js';
import { boosts, cairoDay, giveBadge, onProgress, track } from '../engagement/engagement.js';
import { credit, ensureWallet, pushWallet } from '../economy/wallet.js';
import { deliver } from '../economy/store.js';
import { notify } from '../notifications/notifications.service.js';
import { afterMessage } from '../chats/chat.service.js';
import { UserCard, cardMap } from '../users/users.dto.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;

/** What one person did on one day. Missions are counted from here. */
const daySchema = new Schema({ user: { type: oid, required: true }, day: { type: String, required: true }, c: { type: Schema.Types.Mixed, default: {} }, points: { type: Number, default: 0 }, at: { type: Date, default: Date.now, expires: 40 * 86400 } }, { collection: 'user_days', minimize: false });
daySchema.index({ user: 1, day: 1 }, { unique: true });
export const UserDay = mongoose.model('UserDay', daySchema);
/** Every reward is written here once, so it can never be taken twice. */
const claimSchema = new Schema({ user: { type: oid, required: true }, key: { type: String, required: true }, coins: Number }, { timestamps: true, collection: 'reward_claims' });
claimSchema.index({ user: 1, key: 1 }, { unique: true });
export const Claim = mongoose.model('RewardClaim', claimSchema);
const seasonPointSchema = new Schema({ season: { type: oid, required: true }, user: { type: oid, required: true }, points: { type: Number, default: 0 } }, { collection: 'season_points' });
seasonPointSchema.index({ season: 1, user: 1 }, { unique: true });
seasonPointSchema.index({ season: 1, points: -1 });
const SeasonPoint = mongoose.model('SeasonPoint', seasonPointSchema);
/** Two people who both write to each other on the same day, day after day. */
const streakSchema = new Schema({ pair: { type: String, required: true, unique: true }, users: [oid], wrote: { type: Schema.Types.Mixed, default: {} }, day: String, count: { type: Number, default: 0 }, best: { type: Number, default: 0 } }, { timestamps: true, collection: 'chat_streaks', minimize: false });
streakSchema.index({ users: 1, day: 1 });
export const ChatStreak = mongoose.model('ChatStreak', streakSchema);

export const dayBefore = (n = 1, from = Date.now()) => cairoDay(new Date(from - n * 864e5));
/** The week starts on Saturday. */
export const weekStart = (now = Date.now()) => { const today = cairoDay(new Date(now)); const back = (new Date(`${today}T12:00:00Z`).getUTCDay() + 1) % 7; return cairoDay(new Date(Date.parse(`${today}T12:00:00Z`) - back * 864e5)); };

/** Gives coins, a badge and a product once. Returns false for a repeat. */
export async function reward(user, key, { coins = 0, badge = null, product = null, type = 'reward', note }) {
  if (coins) await ensureWallet(user);
  try {
    await inTransaction(async (session) => {
      await Claim.create([{ user, key, coins }], { session });
      if (coins) await credit(session, { user, promo: coins, type, key: `claim:${user}:${key}`, from: 'platform:promo', note: note ?? key });
      if (badge && await Catalog.badges.exists({ _id: badge }).session(session)) await giveBadge({ user, badge, source: 'earned' }, session);
      const item = product && await Catalog.products.findById(product).session(session).lean();
      if (item) try { await deliver(session, user, item); } catch (err) { if (!(err instanceof AppError)) throw err; } // already has it for good
    });
  } catch (err) { if (isDuplicate(err)) return false; throw err; }
  if (coins) await pushWallet(user);
  return true;
}

// ---------- Seasons ----------
let season = { at: 0, value: null };
export const forgetSeason = () => { season.at = 0; };
export async function currentSeason() {
  if (Date.now() - season.at > 10_000) {
    const now = new Date();
    season = { at: Date.now(), value: await Catalog.seasons.findOne({ active: true, archived: false, startsAt: { $lte: now }, endsAt: { $gt: now } }).sort({ order: 1, startsAt: -1 }).lean() };
  }
  return season.value;
}
boosts.push(async () => ((await currentSeason())?.pointsPercent ?? 100) / 100);

// ---------- After everything a person does ----------
onProgress.push(async ({ user, metric, n, gained, before, after }) => {
  if (metric !== 'achievement') await UserDay.updateOne({ user, day: cairoDay() }, { $inc: { [`c.${metric}`]: n, points: gained } }, { upsert: true });
  const now = gained > 0 && await currentSeason();
  if (now) await SeasonPoint.updateOne({ season: now._id, user }, { $inc: { points: gained } }, { upsert: true });
  const [from, to] = [levelOf(before), levelOf(after)];
  if (to <= from) return;
  const { growth } = await getSettings();
  const gifts = new Map((await Catalog['level-rewards'].find({ active: true, archived: false, level: { $gt: from, $lte: to } }).lean()).map((r) => [r.level, r]));
  for (let level = from + 1; level <= to; level += 1) {
    const r = gifts.get(level);
    const coins = growth.levelCoins + (r?.coins ?? 0);
    if (await reward(user, `level:${level}`, { coins, badge: r?.badge, product: r?.product }) && level === to) {
      emitToUser(user, 'level:up', { level, coins, reward: r ? { nameAr: r.nameAr, nameEn: r.nameEn } : null });
      await notify({ user, kind: 'growth', data: { event: 'level_up', level, coins, route: '/growth' } });
    }
  }
});

/** The first time the app is opened on a day. */
export async function opened(user) {
  const today = cairoDay();
  try {
    const { growth } = await getSettings();
    const first = await UserStat.updateOne({ user, openDay: { $ne: today } }, { openDay: today }, { upsert: true }).then((r) => r.modifiedCount + r.upsertedCount, (err) => { if (isDuplicate(err)) return 0; throw err; });
    if (!first) return;
    await track(user, 'daysOpen');
    const stat = await UserStat.findOne({ user }).lean();
    emitToUser(user, 'growth:open', { points: growth.xpOpen, days: stat.c?.streak ?? 1, level: levelOf(stat.points) });
  } catch (err) { logger.error({ err }, 'opening was not counted'); }
}

// ---------- Days of talking ----------
afterMessage.push(async ({ user, peerId, conv }) => {
  const today = cairoDay();
  const pair = pairKey(user._id, peerId);
  if (!await redis.set(`streak:${pair}:${user._id}:${today}`, '1', 'EX', 90_000, 'NX')) return;
  const s = await ChatStreak.findOneAndUpdate({ pair }, { $set: { users: conv.members.map((m) => m.user), [`wrote.${user._id}`]: today } }, { upsert: true, returnDocument: 'after' }).lean();
  if (s.wrote[String(peerId)] !== today || s.day === today) return;
  const count = s.day === dayBefore() ? s.count + 1 : 1;
  const done = await ChatStreak.updateOne({ _id: s._id, day: s.day ?? null }, { $set: { day: today, count }, $max: { best: count } });
  if (!done.modifiedCount) return;
  for (const [me, other] of [[user._id, peerId], [peerId, user._id]]) {
    await track(me, 'chatStreak');
    emitToUser(me, 'streak:update', { userId: String(other), count, done: true });
  }
});

// ---------- Endpoints ----------
const api = createApi('Levels, missions and seasons', '/api/v1/growth');
export default api;
const floorOf = (level) => 50 * (level - 1) ** 2;
const Mission = Item.extend({ progress: z.number(), claimed: z.boolean(), ready: z.boolean() });
const SeasonDto = z.object({ season: Item, points: z.number(), place: z.number(), rewards: z.array(Item.extend({ claimed: z.boolean(), ready: z.boolean() })) });
async function missionsOf(user) {
  const today = cairoDay(); const week = weekStart();
  const [missions, days] = await Promise.all([Catalog.missions.find({ active: true, archived: false }).sort({ period: 1, order: 1 }).lean(), UserDay.find({ user, day: { $gte: week } }).lean()]);
  const claimed = new Set(await Claim.find({ user, key: { $in: missions.map((m) => missionKey(m, today, week)) } }).distinct('key'));
  return missions.map((m) => {
    const all = (m.period === 'daily' ? days.filter((d) => d.day === today) : days).reduce((n, d) => n + (d.c?.[m.metric] ?? 0), 0);
    const done = claimed.has(missionKey(m, today, week));
    return { ...view(m), progress: Math.min(m.target, all), claimed: done, ready: !done && all >= m.target };
  });
}
const missionKey = (m, today, week) => `mission:${m._id}:${m.period === 'daily' ? today : week}`;
async function seasonOf(user) {
  const s = await currentSeason();
  if (!s) return null;
  const [mine, rewards] = await Promise.all([SeasonPoint.findOne({ season: s._id, user }).lean(), Catalog['season-rewards'].find({ season: s._id, active: true, archived: false }).sort({ points: 1 }).lean()]);
  const points = mine?.points ?? 0;
  const claimed = new Set(await Claim.find({ user, key: { $in: rewards.map((r) => `season:${r._id}`) } }).distinct('key'));
  return { season: view(s), points, place: points ? await SeasonPoint.countDocuments({ season: s._id, points: { $gt: points } }) + 1 : 0, rewards: rewards.map((r) => ({ ...view(r), claimed: claimed.has(`season:${r._id}`), ready: points >= r.points && !claimed.has(`season:${r._id}`) })) };
}
const Growth = z.object({ level: z.number(), points: z.number(), from: z.number(), to: z.number(), days: z.number(), today: z.number(), cap: z.number(), nextReward: Item.nullable(), missions: z.array(Mission), season: SeasonDto.nullable() });
async function growthOf(user) {
  const { growth } = await getSettings();
  const stat = await UserStat.findOne({ user }).lean();
  const level = levelOf(stat?.points);
  const next = await Catalog['level-rewards'].findOne({ active: true, archived: false, level: { $gt: level } }).sort({ level: 1 }).lean();
  return { level, points: stat?.points ?? 0, from: floorOf(level), to: floorOf(level + 1), days: stat?.c?.streak ?? 0, today: stat?.day === cairoDay() ? stat.dayXp ?? 0 : 0, cap: growth.dailyCap, nextReward: next && view(next), missions: await missionsOf(user), season: await seasonOf(user) };
}
api.route({ method: 'get', path: '/', summary: 'My level, missions and season', response: Growth, handler: ({ user }) => growthOf(user._id) });
api.route({
  method: 'post', path: '/missions/:id/claim', summary: 'Take the reward of a finished mission', limit: [60, 60], params: z.object({ id }), response: Growth,
  handler: async ({ user, params }) => {
    const m = (await missionsOf(user._id)).find((x) => x.id === params.id);
    if (!m) throw new AppError('NOT_FOUND');
    if (!m.ready) throw new AppError(m.claimed ? 'CONFLICT' : 'NOT_AVAILABLE');
    if (!await reward(user._id, missionKey({ _id: m.id, period: m.period }, cairoDay(), weekStart()), { coins: m.coins, note: m.nameAr })) throw new AppError('CONFLICT');
    if (m.points) await addPoints(user._id, m.points);
    return growthOf(user._id);
  },
});
/** Points that do not come from a counted action. */
async function addPoints(user, n) {
  const after = await UserStat.findOneAndUpdate({ user }, { $inc: { points: n } }, { upsert: true, returnDocument: 'after' }).lean();
  for (const step of onProgress) await step({ user, metric: 'achievement', n: 1, gained: n, before: after.points - n, after: after.points });
}
api.route({
  method: 'post', path: '/season/:id/claim', summary: 'Take a season reward', limit: [60, 60], params: z.object({ id }), response: Growth,
  handler: async ({ user, params }) => {
    const r = (await seasonOf(user._id))?.rewards.find((x) => x.id === params.id);
    if (!r) throw new AppError('NOT_FOUND');
    if (!r.ready) throw new AppError(r.claimed ? 'CONFLICT' : 'NOT_AVAILABLE');
    if (!await reward(user._id, `season:${r.id}`, { coins: r.coins, badge: r.badge, product: r.product, note: r.nameAr })) throw new AppError('CONFLICT');
    return growthOf(user._id);
  },
});
api.route({
  method: 'get', path: '/season/leaders', summary: 'Best of the season', response: z.array(z.object({ user: UserCard, points: z.number() })),
  handler: async ({ user }) => {
    const s = await currentSeason();
    if (!s) return [];
    const rows = await SeasonPoint.find({ season: s._id }).sort({ points: -1 }).limit(50).lean();
    const cards = await cardMap(user._id, rows.map((r) => r.user));
    return rows.filter((r) => cards.has(String(r.user))).map((r) => ({ user: cards.get(String(r.user)), points: r.points }));
  },
});
api.route({
  method: 'get', path: '/streaks', summary: 'Days in a row with each person', response: z.array(z.object({ userId: z.string(), count: z.number(), best: z.number(), done: z.boolean().describe('both wrote today') })),
  handler: async ({ user }) => {
    const today = cairoDay();
    const rows = await ChatStreak.find({ users: user._id, day: { $gte: dayBefore() } }).sort({ count: -1 }).limit(500).lean();
    return rows.map((s) => ({ userId: s.users.find((u) => !u.equals(user._id)), count: s.count, best: s.best, done: s.day === today }));
  },
});
