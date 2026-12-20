import crypto from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import express, { Router } from 'express';
import mongoose from 'mongoose';
import { GoogleAuth } from 'google-auth-library';
import { Environment, SignedDataVerifier } from '@apple/app-store-server-library';
import { z } from 'zod';
import { createApi, cursorFilter, id, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { env } from '../../config/env.js';
import { inTransaction, isDuplicate, logger } from '../../lib/infra.js';
import { Catalog, Item, available, view } from '../catalog/catalog.js';
import { notify } from '../notifications/notifications.service.js';
import { audit } from '../admin/admin.service.js';
import { activate } from './subscriptions.js';
import { deliver } from './store.js';
import { Subscription } from '../engagement/appearance.js';
import { Ledger, Wallet, credit, ensureWallet, pushWallet } from './wallet.js';

const { Schema } = mongoose;
const schema = new Schema({
  user: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  provider: { type: String, enum: ['google', 'apple', 'web'], required: true },
  providerId: { type: String, required: true }, // order or transaction id at the provider
  token: String,
  sku: String,
  item: { kind: String, id: Schema.Types.ObjectId },
  amountMinor: Number, currency: String,
  status: { type: String, enum: ['pending', 'completed', 'refunded', 'failed'], default: 'pending' },
  note: String,
}, { timestamps: true, collection: 'payment_transactions' });
// The unique pair is what makes a replayed receipt or webhook harmless.
schema.index({ provider: 1, providerId: 1 }, { unique: true });
schema.index({ user: 1, _id: -1 });
schema.index({ status: 1, _id: -1 });
export const Payment = mongoose.model('PaymentTransaction', schema);

// ---------- Providers. Tests replace these functions; nothing else talks to the outside. ----------
let googleAuth;
async function google(method, url) {
  if (!env.GOOGLE_PLAY_PACKAGE || !env.GOOGLE_PLAY_SERVICE_ACCOUNT) throw new AppError('PAYMENT_NOT_CONFIGURED');
  googleAuth ??= new GoogleAuth({ credentials: JSON.parse(Buffer.from(env.GOOGLE_PLAY_SERVICE_ACCOUNT, 'base64').toString()), scopes: ['https://www.googleapis.com/auth/androidpublisher'] });
  const client = await googleAuth.getClient();
  return (await client.request({ method, url: `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${env.GOOGLE_PLAY_PACKAGE}${url}` })).data;
}
let appleVerifier;
function apple() {
  if (!env.APPLE_BUNDLE_ID || !env.APPLE_ROOT_CERTS_DIR) throw new AppError('PAYMENT_NOT_CONFIGURED');
  appleVerifier ??= new SignedDataVerifier(readdirSync(env.APPLE_ROOT_CERTS_DIR).filter((f) => f.endsWith('.cer')).map((f) => readFileSync(path.join(env.APPLE_ROOT_CERTS_DIR, f))), true, env.APPLE_ENVIRONMENT === 'Production' ? Environment.PRODUCTION : Environment.SANDBOX, env.APPLE_BUNDLE_ID, env.APPLE_APP_ID ? Number(env.APPLE_APP_ID) : undefined);
  return appleVerifier;
}
export const providers = {
  /** → { providerId, sku, account, pending, expiresAt? } */
  async googleProduct(sku, token) {
    const p = await google('GET', `/purchases/products/${encodeURIComponent(sku)}/tokens/${encodeURIComponent(token)}`);
    if (p.purchaseState === 1) throw new AppError('PAYMENT_INVALID');
    return { providerId: p.orderId ?? token, sku, account: p.obfuscatedExternalAccountId, pending: p.purchaseState === 2 };
  },
  async googleSubscription(token) {
    const s = await google('GET', `/purchases/subscriptionsv2/tokens/${encodeURIComponent(token)}`);
    const line = s.lineItems?.[0];
    if (!line || !['SUBSCRIPTION_STATE_ACTIVE', 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD', 'SUBSCRIPTION_STATE_CANCELED'].includes(s.subscriptionState)) throw new AppError('PAYMENT_INVALID');
    return { providerId: s.latestOrderId ?? line.latestSuccessfulOrderId, sku: line.productId, account: s.externalAccountIdentifiers?.obfuscatedExternalAccountId, pending: false, expiresAt: new Date(line.expiryTime) };
  },
  googleFinish: (sku, token, subscription) => google('POST', subscription ? `/purchases/subscriptions/${encodeURIComponent(sku)}/tokens/${encodeURIComponent(token)}:acknowledge` : `/purchases/products/${encodeURIComponent(sku)}/tokens/${encodeURIComponent(token)}:consume`),
  googleVoided: async (since) => (await google('GET', `/purchases/voidedpurchases?startTime=${+since}`)).voidedPurchases ?? [],
  async appleTransaction(jws) {
    const t = await apple().verifyAndDecodeTransaction(jws).catch(() => { throw new AppError('PAYMENT_INVALID'); });
    if (t.revocationDate) throw new AppError('PAYMENT_INVALID');
    return { providerId: t.transactionId, sku: t.productId, account: t.appAccountToken, pending: false, ...(t.expiresDate && { expiresAt: new Date(t.expiresDate) }) };
  },
  async appleNotification(body) {
    const n = await apple().verifyAndDecodeNotification(body).catch(() => { throw new AppError('PAYMENT_INVALID'); });
    return { type: n.notificationType, jws: n.data?.signedTransactionInfo, transaction: n.data?.signedTransactionInfo ? await apple().verifyAndDecodeTransaction(n.data.signedTransactionInfo) : null };
  },
};

/** The app passes this as the account id when buying, so a receipt cannot be moved to another account. */
export const accountToken = (userId) => {
  const h = crypto.createHash('sha256').update(`samar:${userId}`).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;
};

async function findItem(provider, sku) {
  const field = provider === 'google' ? 'skuGoogle' : 'skuApple';
  for (const [kind, key] of [['package', 'coin-packages'], ['plan', 'plans'], ['product', 'products']]) {
    const doc = sku && await Catalog[key].findOne({ [field]: sku }).lean(); // also archived ones: it was paid for
    if (doc) return { kind, doc };
  }
  throw new AppError('PAYMENT_INVALID');
}

/** Delivers a confirmed payment exactly once, in one transaction with its status change. */
export async function fulfil(paymentId, { expiresAt } = {}) {
  const payment = await Payment.findById(paymentId).lean();
  await ensureWallet(payment.user);
  const done = await inTransaction(async (session) => {
    const claimed = await Payment.findOneAndUpdate({ _id: paymentId, status: 'pending' }, { status: 'completed' }, { session }).lean();
    if (!claimed) return false; // another request or webhook already delivered it
    const { user, item } = claimed;
    if (item.kind === 'package') {
      const p = await Catalog['coin-packages'].findById(item.id).session(session).lean();
      await credit(session, { user, purchased: p.coins, promo: p.bonus, type: 'coin_purchase', key: `pay:${paymentId}`, from: 'platform:sales', ref: { kind: 'payment', id: paymentId } });
    } else if (item.kind === 'plan') {
      await activate(session, { user, plan: await Catalog.plans.findById(item.id).session(session).lean(), source: claimed.provider, autoRenew: Boolean(expiresAt), expiresAt });
    } else await deliver(session, user, await Catalog.products.findById(item.id).session(session).lean());
    return true;
  });
  if (done) {
    await notify({ user: payment.user, kind: 'coins', data: { event: payment.item.kind === 'package' ? 'coins_added' : 'purchase', route: '/wallet' } });
    await pushWallet(payment.user);
  }
  return done;
}

async function accept(user, provider, proof, token) {
  if (proof.account && proof.account !== accountToken(user)) throw new AppError('PAYMENT_INVALID');
  const { kind, doc } = await findItem(provider, proof.sku);
  let payment;
  try {
    payment = await Payment.create({ user, provider, providerId: proof.providerId, token, sku: proof.sku, item: { kind, id: doc._id }, amountMinor: doc.priceMinor, currency: doc.currency });
  } catch (err) {
    if (!isDuplicate(err)) throw err;
    payment = await Payment.findOne({ provider, providerId: proof.providerId });
    if (String(payment.user) !== String(user)) throw new AppError('PAYMENT_INVALID');
  }
  if (!proof.pending) await fulfil(payment._id, proof);
  return Payment.findById(payment._id).lean();
}

/** Takes refunded coins back even when they were spent; the wallet then goes below zero and is frozen for review. */
export async function refund(payment, note) {
  const changed = await inTransaction(async (session) => {
    const p = await Payment.findOneAndUpdate({ _id: payment._id, status: 'completed' }, { status: 'refunded', note }, { session }).lean();
    if (!p) return false;
    if (p.item.kind === 'package') {
      const entry = await Ledger.findOne({ idempotencyKey: `pay:${p._id}` }).session(session).lean();
      const part = (name) => entry.lines.find((l) => l.account.endsWith(`:${name}`))?.amount ?? 0;
      const w = await Wallet.findOne({ user: p.user }).session(session).lean();
      const promo = Math.min(w.promo, part('promo'));
      const after = await Wallet.findOneAndUpdate({ user: p.user }, { $inc: { purchased: -part('purchased'), promo: -promo, version: 1 } }, { session, returnDocument: 'after' }).lean();
      if (after.purchased < 0) await Wallet.updateOne({ user: p.user }, { frozen: true, frozenReason: 'refund_after_spending' }, { session });
      await Ledger.create([{ idempotencyKey: `refund:${p._id}`, user: p.user, type: 'refund', amount: -(part('purchased') + promo), balanceAfter: after.purchased + after.promo, ref: { kind: 'payment', id: p._id }, note, lines: [{ account: `user:${p.user}:purchased`, amount: -part('purchased') }, { account: `user:${p.user}:promo`, amount: -promo }, { account: 'platform:refunds', amount: part('purchased') + promo }] }], { session });
    }
    if (p.item.kind === 'plan') await Subscription.updateOne({ user: p.user, source: p.provider }, { status: 'expired', graceUntil: new Date(0) }, { session });
    if (p.item.kind === 'product') await mongoose.model('UserInventory').updateOne({ user: p.user, product: p.item.id }, { expiresAt: new Date() }, { session });
    return true;
  });
  if (changed) await pushWallet(payment.user);
  return changed;
}

/** Google has no refund webhook without Pub/Sub, so ask for voided purchases every hour. */
export async function syncGoogleRefunds() {
  if (!env.GOOGLE_PLAY_SERVICE_ACCOUNT) return 0;
  let n = 0;
  for (const v of await providers.googleVoided(new Date(Date.now() - 3 * 864e5))) {
    const p = await Payment.findOne({ provider: 'google', providerId: v.orderId, status: 'completed' }).lean();
    if (p && await refund(p, 'google voided purchase')) n += 1;
  }
  return n;
}

const PaymentDto = z.object({ id: z.string(), provider: z.string(), status: z.string(), sku: z.string().nullable(), kind: z.string(), amountMinor: z.number().nullable(), currency: z.string().nullable(), createdAt: z.string() });
const toPayment = (p) => ({ id: p._id, provider: p.provider, status: p.status, sku: p.sku ?? null, kind: p.item.kind, amountMinor: p.amountMinor ?? null, currency: p.currency ?? null, createdAt: p.createdAt });

const api = createApi('Payments', '/api/v1/payments');
export default api;
api.route({
  method: 'get', path: '/packages', summary: 'Coin packages, and what the app needs to start a purchase', response: z.object({ items: z.array(Item), accountToken: z.string(), methods: z.object({ google: z.boolean(), apple: z.boolean(), web: z.boolean() }) }),
  handler: async ({ user }) => ({ items: (await Catalog['coin-packages'].find(available()).sort({ order: 1, priceMinor: 1 }).lean()).map(view), accountToken: accountToken(user._id), methods: { google: Boolean(env.GOOGLE_PLAY_SERVICE_ACCOUNT), apple: Boolean(env.APPLE_ROOT_CERTS_DIR), web: Boolean(env.WEB_PAYMENT_SECRET && env.WEB_CHECKOUT_URL) } }),
});
api.route({
  method: 'post', path: '/google/verify', summary: 'Verify a Google Play purchase with Google, then deliver it', limit: [30, 60],
  body: z.object({ sku: z.string().min(1).max(150), purchaseToken: z.string().min(10).max(2000), subscription: z.boolean().default(false) }), response: PaymentDto,
  handler: async ({ user, body }) => {
    const proof = body.subscription ? await providers.googleSubscription(body.purchaseToken) : await providers.googleProduct(body.sku, body.purchaseToken);
    const payment = await accept(user._id, 'google', proof, body.purchaseToken);
    // After delivery, or Google refunds the buyer in three days. A failure here is retried by the app's next check.
    if (payment.status === 'completed') await providers.googleFinish(proof.sku, body.purchaseToken, body.subscription).catch((err) => logger.error({ err }, 'google acknowledge failed'));
    return toPayment(payment);
  },
});
api.route({
  method: 'post', path: '/apple/verify', summary: 'Verify a signed App Store transaction, then deliver it', limit: [30, 60], body: z.object({ signedTransaction: z.string().min(20).max(20000) }), response: PaymentDto,
  handler: async ({ user, body }) => toPayment(await accept(user._id, 'apple', await providers.appleTransaction(body.signedTransaction))),
});
api.route({
  method: 'post', path: '/web/orders', summary: 'Start a web payment; coins arrive only through the signed webhook', limit: [10, 60], body: z.object({ packageId: id }), response: z.object({ orderId: z.string(), checkoutUrl: z.string() }),
  handler: async ({ user, body }) => {
    if (!env.WEB_PAYMENT_SECRET || !env.WEB_CHECKOUT_URL) throw new AppError('PAYMENT_NOT_CONFIGURED');
    const pack = await Catalog['coin-packages'].findOne({ _id: body.packageId, ...available() }).lean();
    if (!pack) throw new AppError('NOT_AVAILABLE');
    const orderId = crypto.randomUUID();
    await Payment.create({ user: user._id, provider: 'web', providerId: orderId, item: { kind: 'package', id: pack._id }, amountMinor: pack.priceMinor, currency: pack.currency });
    return { orderId, checkoutUrl: env.WEB_CHECKOUT_URL.replace('{orderId}', orderId) };
  },
});
api.route({
  method: 'get', path: '/', summary: 'My payments', query: pageQuery(), response: page(PaymentDto),
  handler: async ({ user, query }) => {
    const rows = await Payment.find({ user: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const p = paginate(rows, query.limit, '_id');
    return { ...p, items: p.items.map(toPayment) };
  },
});

const admin = createApi('Admin payments', '/api/v1/admin/payments');
export { admin as adminPayments };
admin.route({
  method: 'get', path: '/', auth: 'admin', permission: 'wallet.read', summary: 'Payments', query: pageQuery(100).extend({ status: z.enum(['pending', 'completed', 'refunded', 'failed']).optional() }),
  response: page(PaymentDto.extend({ providerId: z.string(), user: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable() })),
  handler: async ({ query }) => {
    const rows = await Payment.find({ ...(query.status && { status: query.status }), ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).populate('user', 'displayName publicId').lean();
    const p = paginate(rows, query.limit, '_id');
    return { nextCursor: p.nextCursor, items: p.items.map((x) => ({ ...toPayment(x), providerId: x.providerId, user: x.user && { id: x.user._id, displayName: x.user.displayName, publicId: x.user.publicId } })) };
  },
});
admin.route({
  method: 'post', path: '/:id/refund', auth: 'admin', permission: 'wallet.adjust', summary: 'Record a refund made at the provider and take the coins back', params: z.object({ id }), body: z.object({ reason: z.string().trim().min(3).max(300) }), response: PaymentDto,
  handler: async (ctx) => {
    const payment = await Payment.findById(ctx.params.id).lean();
    if (!payment) throw new AppError('NOT_FOUND');
    if (!await refund(payment, ctx.body.reason)) throw new AppError('CONFLICT');
    await audit(ctx, 'payment.refund', { targetType: 'payment', targetId: ctx.params.id, reason: ctx.body.reason });
    return toPayment(await Payment.findById(payment._id).lean());
  },
});

// ---------- Webhooks: authenticated by signature, over the exact bytes received ----------
export const webhooks = Router();
webhooks.post('/web', express.raw({ type: '*/*', limit: '64kb' }), async (req, res) => {
  if (!env.WEB_PAYMENT_SECRET) throw new AppError('PAYMENT_NOT_CONFIGURED');
  const expected = crypto.createHmac('sha256', env.WEB_PAYMENT_SECRET).update(req.body).digest();
  const given = Buffer.from(req.get('x-signature') ?? '', 'hex');
  if (given.length !== expected.length || !crypto.timingSafeEqual(given, expected)) throw new AppError('FORBIDDEN');
  const parsed = z.object({ orderId: z.string(), status: z.enum(['paid', 'failed', 'refunded']), amountMinor: z.number().int(), currency: z.string() }).safeParse(JSON.parse(req.body.toString()));
  if (!parsed.success) throw new AppError('VALIDATION_ERROR');
  const { orderId, status, amountMinor, currency } = parsed.data;
  const payment = await Payment.findOne({ provider: 'web', providerId: orderId }).lean();
  if (!payment) throw new AppError('NOT_FOUND');
  if (status === 'paid') {
    if (amountMinor !== payment.amountMinor || currency !== payment.currency) throw new AppError('PAYMENT_INVALID');
    await fulfil(payment._id);
  } else if (status === 'refunded') await refund(payment, 'web gateway refund');
  else await Payment.updateOne({ _id: payment._id, status: 'pending' }, { status: 'failed' });
  res.json({ ok: true });
});
webhooks.post('/apple', express.json({ limit: '256kb' }), async (req, res) => {
  const n = await providers.appleNotification(String(req.body?.signedPayload ?? ''));
  const t = n.transaction;
  if (t && ['REFUND', 'REVOKE'].includes(n.type)) {
    const p = await Payment.findOne({ provider: 'apple', providerId: t.transactionId }).lean();
    if (p) await refund(p, `apple ${n.type}`);
  } else if (t && n.type === 'DID_RENEW') {
    const first = await Payment.findOne({ provider: 'apple', providerId: t.originalTransactionId }).lean();
    if (first) await accept(first.user, 'apple', { providerId: t.transactionId, sku: t.productId, pending: false, expiresAt: new Date(t.expiresDate) });
  }
  res.json({ ok: true });
});
