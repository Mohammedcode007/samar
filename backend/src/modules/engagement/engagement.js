import { z } from 'zod';
import mongoose from 'mongoose';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { isDuplicate, logger } from '../../lib/infra.js';
import { Catalog, Item, view } from '../catalog/catalog.js';
import { getSettings } from '../settings/settings.js';
import { audit } from '../admin/admin.service.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { BadgeView, UserBadge, UserStat, levelOf, live, toBadge } from './appearance.js';

const { Schema } = mongoose;
const awardSchema = new Schema({
  user: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  achievement: { type: Schema.Types.ObjectId, ref: 'Achievement', required: true },
}, { timestamps: true, collection: 'user_achievements' });
awardSchema.index({ user: 1, achievement: 1 }, { unique: true });
export const UserAchievement = mongoose.model('UserAchievement', awardSchema);

/** Points for one of each action. The busy ones are set in the dashboard. */
const points = (g) => ({ friends: 10, roomsJoined: 5, groupsCreated: 10, tweets: 5, stories: 3, messages: g.xpMessage, roomMessages: g.xpRoomMessage, giftsSent: g.xpGift, giftsReceived: g.xpGift, audioMinutes: g.xpMinute, gamesPlayed: g.xpGame, gamesWon: g.xpWin, daysOpen: g.xpOpen, chatStreak: g.xpStreak });
/** These can be repeated all day, so together they stop at the daily cap. */
const CAPPED = new Set(['messages', 'roomMessages', 'giftsSent', 'giftsReceived', 'audioMinutes', 'gamesPlayed', 'gamesWon']);
export const cairoDay = (d = new Date()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d);
/** Steps of other modules after each counted action: ({ user, metric, n, gained, before, after }) — points before and after. */
export const onProgress = [];
/** What can make points worth more for a while, such as a season. */
export const boosts = [];

export async function giveBadge({ user, badge, source, scope = 'global', by = null, days }, session) {
  const def = await Catalog.badges.findById(badge).session(session ?? null).lean();
  if (!def) throw new AppError('NOT_FOUND');
  const length = days ?? def.expiresDays;
  await UserBadge.updateOne({ user, badge, scope }, { $set: { source, by, expiresAt: length ? new Date(Date.now() + length * 864e5) : null } }, { upsert: true, session });
  return def;
}

/**
 * Counts an action, and gives points, streak and achievements. It never fails the action that caused it:
 * a lost point is better than a lost message.
 */
export async function track(user, metric, n = 1) {
  try {
    const today = cairoDay();
    const { growth } = await getSettings();
    const before = await UserStat.findOneAndUpdate({ user }, { $inc: { [`c.${metric}`]: n }, $set: { day: today } }, { upsert: true, returnDocument: 'before' }).lean();
    let streak = before?.c?.streak ?? 0;
    const fresh = before?.day !== today;
    if (fresh) streak = before?.day === cairoDay(new Date(Date.now() - 864e5)) ? streak + 1 : 1;
    let gained = (points(growth)[metric] ?? 0) * n;
    for (const boost of boosts) gained = Math.round(gained * await boost());
    const used = fresh ? 0 : before?.dayXp ?? 0;
    const capped = CAPPED.has(metric) && growth.dailyCap;
    if (capped) gained = Math.max(0, Math.min(gained, growth.dailyCap - used));
    const after = await UserStat.findOneAndUpdate({ user }, { $inc: { points: gained, ...(!fresh && capped && { dayXp: gained }) }, ...(fresh && { $set: { 'c.streak': streak, dayXp: capped ? gained : 0 } }) }, { returnDocument: 'after' }).lean();
    for (const step of onProgress) await step({ user, metric, n, gained, before: (after?.points ?? gained) - gained, after: after?.points ?? 0 });
    const value = (before?.c?.[metric] ?? 0) + n;
    const reached = await Catalog.achievements.find({ active: true, archived: false, $or: [{ metric, threshold: { $lte: value } }, { metric: 'streak', threshold: { $lte: streak } }] }).lean();
    for (const a of reached) {
      try {
        await UserAchievement.create({ user, achievement: a._id });
      } catch (err) {
        if (isDuplicate(err)) continue; // already has it
        throw err;
      }
      const more = await UserStat.findOneAndUpdate({ user }, { $inc: { points: a.points } }, { returnDocument: 'after' }).lean();
      for (const step of onProgress) await step({ user, metric: 'achievement', n: 1, gained: a.points, before: more.points - a.points, after: more.points });
      if (a.badge) await giveBadge({ user, badge: a.badge, source: 'earned' });
      await notify({ user, kind: 'badge', data: { event: 'achievement', nameAr: a.nameAr, nameEn: a.nameEn, icon: a.icon } });
    }
  } catch (err) {
    logger.error({ err, metric }, 'tracking failed');
  }
}

const api = createApi('Badges and achievements', '/api/v1/engagement');
export default api;

const Owned = BadgeView.extend({ source: z.string(), shown: z.boolean(), expiresAt: z.string().nullable(), awardedAt: z.string() });
api.route({
  method: 'get', path: '/users/:id', summary: 'Level, statistics, badges and achievements of a person', params: z.object({ id }),
  response: z.object({ level: z.number(), points: z.number(), counters: z.record(z.string(), z.number()), badges: z.array(Owned), achievements: z.array(Item) }),
  handler: async ({ params }) => {
    const [stat, badges, awards, all] = await Promise.all([
      UserStat.findOne({ user: params.id }).lean(), UserBadge.find({ user: params.id, scope: 'global', ...live() }).populate('badge').sort({ _id: -1 }).limit(200).lean(),
      UserAchievement.find({ user: params.id }).lean(), Catalog.achievements.find({ active: true, archived: false }).sort({ metric: 1, threshold: 1 }).lean(),
    ]);
    const done = new Map(awards.map((a) => [String(a.achievement), a.createdAt]));
    return {
      level: levelOf(stat?.points), points: stat?.points ?? 0, counters: stat?.c ?? {},
      badges: badges.filter((b) => b.badge).map((b) => ({ ...toBadge(b.badge), source: b.source, shown: b.shown, expiresAt: b.expiresAt, awardedAt: b.createdAt })),
      achievements: all.map((a) => ({ ...view(a), progress: Math.min(a.threshold, stat?.c?.[a.metric] ?? 0), unlockedAt: done.get(String(a._id)) ?? null })),
    };
  },
});
api.route({
  method: 'put', path: '/badges/:id/shown', summary: 'Show or hide one of my badges', params: z.object({ id }), body: z.object({ shown: z.boolean() }), response: ok,
  handler: async ({ user, params, body }) => {
    const res = await UserBadge.updateOne({ user: user._id, badge: params.id, scope: 'global' }, { shown: body.shown });
    if (!res.matchedCount) throw new AppError('NOT_FOUND');
    return OK;
  },
});

const admin = createApi('Admin badges', '/api/v1/admin/user-badges');
export { admin as adminBadges };
admin.route({
  method: 'post', path: '/', auth: 'admin', permission: 'badges.assign', summary: 'Give a badge to a user', response: ok,
  body: z.object({ userId: id, badgeId: id, days: z.number().int().min(0).max(3650).optional(), reason: z.string().trim().min(3).max(300) }),
  handler: async (ctx) => {
    if (!await User.exists({ _id: ctx.body.userId })) throw new AppError('USER_NOT_FOUND');
    await giveBadge({ user: ctx.body.userId, badge: ctx.body.badgeId, source: 'assigned', by: ctx.admin._id, days: ctx.body.days });
    await audit(ctx, 'badge.assign', { targetType: 'user', targetId: ctx.body.userId, reason: ctx.body.reason, after: { badge: ctx.body.badgeId } });
    await notify({ user: ctx.body.userId, kind: 'badge', data: { event: 'badge' } });
    return OK;
  },
});
admin.route({
  method: 'post', path: '/revoke', auth: 'admin', permission: 'badges.assign', summary: 'Take a badge back', response: ok,
  body: z.object({ userId: id, badgeId: id, reason: z.string().trim().min(3).max(300) }),
  handler: async (ctx) => {
    const res = await UserBadge.deleteMany({ user: ctx.body.userId, badge: ctx.body.badgeId });
    if (!res.deletedCount) throw new AppError('NOT_FOUND');
    await audit(ctx, 'badge.revoke', { targetType: 'user', targetId: ctx.body.userId, reason: ctx.body.reason, before: { badge: ctx.body.badgeId } });
    return OK;
  },
});
