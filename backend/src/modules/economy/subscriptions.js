import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok, page, pageQuery, cursorFilter, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, logger } from '../../lib/infra.js';
import { Catalog, Item, view } from '../catalog/catalog.js';
import { audit } from '../admin/admin.service.js';
import { notify } from '../notifications/notifications.service.js';
import { Subscription, live } from '../engagement/appearance.js';
import { giveBadge } from '../engagement/engagement.js';
import { credit, ensureWallet, idempotencyKey, once, pushWallet, spend } from './wallet.js';

const { Schema } = mongoose;
const eventSchema = new Schema({ user: Schema.Types.ObjectId, event: String, plan: Schema.Types.ObjectId, source: String, expiresAt: Date }, { timestamps: { createdAt: true, updatedAt: false }, collection: 'subscription_events' });
eventSchema.index({ user: 1, _id: -1 });
export const SubscriptionEvent = mongoose.model('SubscriptionEvent', eventSchema);

const entitlementSchema = new Schema({ user: { type: Schema.Types.ObjectId, required: true }, tier: String, source: String, expiresAt: { type: Date, default: null }, suspended: { type: Boolean, default: false } }, { timestamps: true, collection: 'publishing_entitlements' });
entitlementSchema.index({ user: 1, source: 1 }, { unique: true });
export const Entitlement = mongoose.model('PublishingEntitlement', entitlementSchema);

/** The plan benefits that count right now; {} without a subscription. Never includes anything about moderation. */
export async function benefitsOf(user) {
  const sub = await Subscription.findOne({ user, status: { $ne: 'expired' }, graceUntil: { $gt: new Date() } }).lean();
  const plan = sub && await Catalog.plans.findById(sub.plan).lean();
  return { tier: sub?.tier ?? null, ...plan?.benefits };
}

/** null when the user may not publish. A suspension from the team wins over every paid right. */
export async function publisherTier(user) {
  const rows = await Entitlement.find({ user, ...live() }).lean();
  if (rows.some((r) => r.suspended)) return null;
  return rows.find((r) => r.tier)?.tier ?? ((await benefitsOf(user)).publisherTier || null);
}

/** Starts or extends a subscription inside the caller's transaction. */
export async function activate(session, { user, plan, source, autoRenew = false, expiresAt }) {
  const now = new Date();
  const current = await Subscription.findOne({ user }).session(session).lean();
  const same = current && String(current.plan) === String(plan._id) && current.status !== 'expired' && current.expiresAt > now;
  const end = expiresAt ?? new Date((same ? +current.expiresAt : +now) + plan.days * 864e5);
  const doc = await Subscription.findOneAndUpdate({ user }, {
    plan: plan._id, tier: plan.tier, nameAr: plan.nameAr, nameEn: plan.nameEn, status: 'active', source, autoRenew,
    startedAt: same ? current.startedAt : now, expiresAt: end, graceUntil: new Date(+end + plan.graceDays * 864e5),
  }, { upsert: true, returnDocument: 'after', session }).lean();
  await SubscriptionEvent.create([{ user, event: same ? 'renewed' : 'started', plan: plan._id, source, expiresAt: end }], { session });
  if (plan.badge) await giveBadge({ user, badge: plan.badge, source: 'purchased', days: Math.ceil((+doc.graceUntil - now) / 864e5) }, session);
  return doc;
}

async function payWithCoins(user, plan, key, autoRenew) {
  await ensureWallet(user);
  const doc = await once(key, () => Subscription.findOne({ user }).lean(), async (session) => {
    await spend(session, { user, amount: plan.price, type: 'subscription', key, to: 'platform:subscriptions', ref: { kind: 'plan', id: plan._id } });
    const sub = await activate(session, { user, plan, source: 'coins', autoRenew });
    const bonus = plan.benefits?.monthlyCoins ?? 0;
    if (bonus) await credit(session, { user, promo: bonus, type: 'promo', key: `${key}:bonus`, from: 'platform:promo', ref: { kind: 'plan', id: plan._id } });
    return sub;
  });
  await pushWallet(user);
  return doc;
}

const SubDto = z.object({ tier: z.string(), nameAr: z.string(), nameEn: z.string(), planId: z.string(), status: z.string(), source: z.string(), autoRenew: z.boolean(), startedAt: z.string(), expiresAt: z.string(), graceUntil: z.string() });
const toSub = (s) => s && ({ tier: s.tier, nameAr: s.nameAr, nameEn: s.nameEn, planId: s.plan, status: s.status, source: s.source, autoRenew: s.autoRenew, startedAt: s.startedAt, expiresAt: s.expiresAt, graceUntil: s.graceUntil });

const api = createApi('Subscriptions', '/api/v1/subscription');
export default api;
api.route({
  method: 'get', path: '/', summary: 'Plans, my subscription and its history', response: z.object({ current: SubDto.nullable(), plans: z.array(Item), history: z.array(z.object({ event: z.string(), source: z.string(), expiresAt: z.string().nullable(), createdAt: z.string() })) }),
  handler: async ({ user }) => {
    const [sub, plans, history] = await Promise.all([Subscription.findOne({ user: user._id }).lean(), Catalog.plans.find({ active: true, archived: false }).sort({ order: 1 }).lean(), SubscriptionEvent.find({ user: user._id }).sort({ _id: -1 }).limit(30).lean()]);
    return { current: toSub(sub) ?? null, plans: plans.map(view), history: history.map((h) => ({ event: h.event, source: h.source, expiresAt: h.expiresAt ?? null, createdAt: h.createdAt })) };
  },
});
api.route({
  method: 'post', path: '/', summary: 'Subscribe or renew with coins', limit: [10, 60], body: z.object({ planId: id, autoRenew: z.boolean().default(false), idempotencyKey }), response: SubDto,
  handler: async ({ user, body }) => {
    const plan = await Catalog.plans.findOne({ _id: body.planId, active: true, archived: false }).lean();
    if (!plan) throw new AppError('NOT_AVAILABLE');
    return toSub(await payWithCoins(user._id, plan, `sub:${user._id}:${body.idempotencyKey}`, body.autoRenew));
  },
});
api.route({
  method: 'post', path: '/cancel', summary: 'Stop renewing; benefits stay until the end date', description: 'Subscriptions bought in Google Play or the App Store are cancelled there.', response: ok,
  handler: async ({ user }) => {
    const sub = await Subscription.findOneAndUpdate({ user: user._id, source: 'coins', autoRenew: true }, { autoRenew: false });
    if (!sub) throw new AppError('NOT_FOUND');
    await SubscriptionEvent.create({ user: user._id, event: 'cancelled', plan: sub.plan, source: sub.source, expiresAt: sub.expiresAt });
    return OK;
  },
});

/** Renews coin subscriptions, then moves unpaid ones to grace and finally to expired. */
export async function renewSubscriptions(now = new Date()) {
  let changed = 0;
  for (const sub of await Subscription.find({ status: { $ne: 'expired' }, expiresAt: { $lte: now } }).limit(500).lean()) {
    if (sub.source === 'coins' && sub.autoRenew) {
      const plan = await Catalog.plans.findOne({ _id: sub.plan, active: true, archived: false }).lean();
      try {
        if (plan) { await payWithCoins(sub.user, plan, `renew:${sub._id}:${+sub.expiresAt}`, true); changed += 1; continue; }
      } catch (err) {
        if (!(err instanceof AppError)) { logger.error({ err }, 'renewal failed'); continue; }
      }
    }
    const status = sub.graceUntil > now ? 'grace' : 'expired';
    if (status === sub.status) continue;
    await Subscription.updateOne({ _id: sub._id }, { status });
    await SubscriptionEvent.create({ user: sub.user, event: status, plan: sub.plan, source: sub.source, expiresAt: sub.expiresAt });
    await notify({ user: sub.user, kind: 'store', data: { event: 'subscription', route: '/vip' } });
    changed += 1;
  }
  return changed;
}

const admin = createApi('Admin subscriptions', '/api/v1/admin/subscriptions');
export { admin as adminSubscriptions };
admin.route({
  method: 'get', path: '/', auth: 'admin', permission: 'subscriptions.manage', summary: 'Subscriptions', query: pageQuery(100).extend({ status: z.enum(['active', 'grace', 'expired']).default('active') }),
  response: page(SubDto.extend({ user: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable() })),
  handler: async ({ query }) => {
    const rows = await Subscription.find({ status: query.status, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).populate('user', 'displayName publicId').lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { nextCursor, items: items.map((s) => ({ ...toSub(s), user: s.user && { id: s.user._id, displayName: s.user.displayName, publicId: s.user.publicId } })) };
  },
});
admin.route({
  method: 'post', path: '/grant', auth: 'admin', permission: 'subscriptions.manage', summary: 'Give a plan, or end a subscription (planId null)', body: z.object({ userId: id, planId: id.nullable(), reason: z.string().trim().min(3).max(300) }), response: ok,
  handler: async (ctx) => {
    if (ctx.body.planId) {
      const plan = await Catalog.plans.findById(ctx.body.planId).lean();
      if (!plan) throw new AppError('NOT_FOUND');
      await inTransaction((session) => activate(session, { user: ctx.body.userId, plan, source: 'admin' }));
    } else await Subscription.updateOne({ user: ctx.body.userId }, { status: 'expired', autoRenew: false, graceUntil: new Date(0) });
    await audit(ctx, ctx.body.planId ? 'subscription.grant' : 'subscription.end', { targetType: 'user', targetId: ctx.body.userId, reason: ctx.body.reason });
    return OK;
  },
});
admin.route({
  method: 'post', path: '/publishing', auth: 'admin', permission: 'content.moderate', summary: 'Give, remove or suspend the right to publish posts',
  body: z.object({ userId: id, tier: z.enum(['standard', 'premium', 'vip', 'verified', 'creator']).nullable(), suspended: z.boolean().default(false), days: z.number().int().min(0).max(3650).default(0), reason: z.string().trim().min(3).max(300) }), response: ok,
  handler: async (ctx) => {
    const { userId, tier, suspended, days, reason } = ctx.body;
    await Entitlement.updateOne({ user: userId, source: 'admin' }, { tier, suspended, expiresAt: days ? new Date(Date.now() + days * 864e5) : null }, { upsert: true });
    await audit(ctx, suspended ? 'publishing.suspend' : 'publishing.set', { targetType: 'user', targetId: userId, reason, after: { tier, suspended, days } });
    return OK;
  },
});
