import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate } from '../../lib/infra.js';
import { emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { audit } from '../admin/admin.service.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';

const { Schema } = mongoose;

/** A fast copy of the balance. The truth is the ledger; the nightly job compares both. */
const walletSchema = new Schema({
  user: { type: Schema.Types.ObjectId, ref: 'User', required: true, unique: true },
  purchased: { type: Number, default: 0 }, // below zero only after a refund of coins already spent
  promo: { type: Number, default: 0, min: 0 },
  bought: { type: Number, default: 0 },
  spent: { type: Number, default: 0 },
  rewards: { type: Number, default: 0 },
  frozen: { type: Boolean, default: false },
  frozenReason: { type: String, default: null },
  version: { type: Number, default: 0 },
}, { timestamps: true, collection: 'wallets' });
export const Wallet = mongoose.model('Wallet', walletSchema);

export const LEDGER_TYPES = ['coin_purchase', 'charge', 'store_purchase', 'gift_send', 'gift_reward', 'boost', 'subscription', 'promo', 'adjustment', 'refund', 'reward', 'referral', 'family', 'earning', 'rename'];
const ledgerSchema = new Schema({
  idempotencyKey: { type: String, required: true, unique: true },
  user: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  type: { type: String, enum: LEDGER_TYPES, required: true },
  amount: { type: Number, required: true }, // what the user's balance changed by
  currency: { type: String, default: 'COIN' },
  status: { type: String, default: 'posted' },
  lines: { type: [new Schema({ account: String, amount: Number }, { _id: false })], required: true }, // always sums to zero
  balanceAfter: { type: Number, required: true },
  ref: { kind: String, id: Schema.Types.ObjectId },
  note: String,
  admin: Schema.Types.ObjectId,
}, { timestamps: { createdAt: true, updatedAt: false }, collection: 'wallet_ledger' });
ledgerSchema.index({ user: 1, _id: -1 });
ledgerSchema.index({ type: 1, createdAt: -1 });
const refuse = () => { throw new Error('wallet_ledger is append-only'); };
for (const op of ['updateOne', 'updateMany', 'findOneAndUpdate', 'replaceOne', 'deleteOne', 'deleteMany', 'findOneAndDelete']) ledgerSchema.pre(op, refuse);
export const Ledger = mongoose.model('WalletLedger', ledgerSchema);

export const ensureWallet = async (user) => {
  try { await Wallet.updateOne({ user }, {}, { upsert: true }); } catch (err) { if (!isDuplicate(err)) throw err; }
};

async function record(session, wallet, { user, type, key, lines, ref, note, admin }) {
  const sum = lines.reduce((n, l) => n + l.amount, 0);
  if (sum !== 0) throw new Error(`unbalanced ledger entry ${type}: ${sum}`);
  const mine = lines.filter((l) => l.account.startsWith('user:')).reduce((n, l) => n + l.amount, 0);
  const [entry] = await Ledger.create([{ idempotencyKey: key, user, type, amount: mine, lines: lines.filter((l) => l.amount), balanceAfter: wallet.purchased + wallet.promo, ref, note, admin }], { session });
  return entry.toObject();
}

/**
 * Takes coins inside the caller's transaction: promotional first. Every spend writes the wallet, so two
 * purchases at the same moment conflict, and MongoDB runs the second again with the new balance.
 */
export async function spend(session, { user, amount, type, key, to, ref, note }) {
  const wallet = await Wallet.findOne({ user }).session(session).lean();
  if (!wallet) throw new AppError('INSUFFICIENT_COINS', { missing: amount });
  if (wallet.frozen) throw new AppError('WALLET_FROZEN');
  const balance = wallet.purchased + wallet.promo;
  if (balance < amount) throw new AppError('INSUFFICIENT_COINS', { missing: amount - balance });
  const promo = Math.min(wallet.promo, amount);
  const purchased = amount - promo;
  const after = await Wallet.findOneAndUpdate({ _id: wallet._id, version: wallet.version }, { $inc: { promo: -promo, purchased: -purchased, spent: amount, version: 1 } }, { session, returnDocument: 'after' }).lean();
  if (!after) throw new Error('wallet changed during a transaction');
  return record(session, after, { user, type, key, ref, note, lines: [{ account: `user:${user}:promo`, amount: -promo }, { account: `user:${user}:purchased`, amount: -purchased }, { account: to, amount }] });
}

/** Adds coins inside the caller's transaction. */
export async function credit(session, { user, purchased = 0, promo = 0, type, key, from, ref, note, admin }) {
  const inc = { purchased, promo, version: 1 };
  if (['coin_purchase', 'charge'].includes(type)) inc.bought = purchased;
  if (type === 'gift_reward') inc.rewards = promo;
  const after = await Wallet.findOneAndUpdate({ user }, { $inc: inc }, { session, returnDocument: 'after' }).lean();
  return record(session, after, { user, type, key, ref, note, admin, lines: [{ account: from, amount: -(purchased + promo) }, { account: `user:${user}:purchased`, amount: purchased }, { account: `user:${user}:promo`, amount: promo }] });
}

/**
 * Runs a money operation at most once per key. `previous(entry)` rebuilds the first answer for a repeat,
 * so a phone that lost the reply can safely ask again.
 */
export async function once(key, previous, run) {
  const seen = () => Ledger.findOne({ idempotencyKey: key }).lean();
  const entry = await seen();
  if (entry) return previous(entry);
  try {
    return await inTransaction(run);
  } catch (err) {
    if (isDuplicate(err)) {
      const first = await seen();
      if (first) return previous(first);
    }
    throw err;
  }
}

export const idempotencyKey = z.string().regex(/^[A-Za-z0-9_-]{8,64}$/).describe('Made by the app once per tap; a repeat returns the first result');

const WalletDto = z.object({ balance: z.number(), purchased: z.number(), promo: z.number(), bought: z.number(), spent: z.number(), rewards: z.number(), frozen: z.boolean() });
export const toWallet = (w) => ({ balance: (w?.purchased ?? 0) + (w?.promo ?? 0), purchased: w?.purchased ?? 0, promo: w?.promo ?? 0, bought: w?.bought ?? 0, spent: w?.spent ?? 0, rewards: w?.rewards ?? 0, frozen: w?.frozen ?? false });
export async function pushWallet(user) {
  emitToUser(user, 'wallet:update', toWallet(await Wallet.findOne({ user }).lean()));
}
const Entry = z.object({ id: z.string(), type: z.string(), amount: z.number(), currency: z.string(), status: z.string(), balanceAfter: z.number(), reference: z.object({ kind: z.string(), id: z.string() }).nullable(), note: z.string().nullable(), createdAt: z.string() });
const toEntry = (e) => ({ id: e._id, type: e.type, amount: e.amount, currency: e.currency, status: e.status, balanceAfter: e.balanceAfter, reference: e.ref?.kind ? { kind: e.ref.kind, id: e.ref.id } : null, note: e.note ?? null, createdAt: e.createdAt });
async function entries(filter, query) {
  const rows = await Ledger.find({ ...filter, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
  const { items, nextCursor } = paginate(rows, query.limit, '_id');
  return { items, nextCursor };
}

const api = createApi('Wallet', '/api/v1/wallet');
export default api;
api.route({ method: 'get', path: '/', summary: 'My balance', response: WalletDto, handler: async ({ user }) => toWallet(await Wallet.findOne({ user: user._id }).lean()) });
api.route({
  method: 'get', path: '/transactions', summary: 'My transactions', query: pageQuery().extend({ type: z.enum(LEDGER_TYPES).optional() }), response: page(Entry),
  handler: async ({ user, query }) => { const p = await entries({ user: user._id, ...(query.type && { type: query.type }) }, query); return { ...p, items: p.items.map(toEntry) }; },
});

const dailySchema = new Schema({ user: { type: Schema.Types.ObjectId, required: true, unique: true }, day: String, streak: Number }, { collection: 'daily_rewards' });
const Daily = mongoose.model('DailyReward', dailySchema);
const cairoDay = (d = new Date()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d);
const DailyDto = z.object({ enabled: z.boolean(), claimed: z.boolean(), streak: z.number().describe('days in a row, with today when claimed'), days: z.array(z.number()), next: z.number().describe('what today gives, or tomorrow when claimed') });
async function dailyOf(user) {
  const { dailyCoins: days } = (await getSettings()).economy;
  const last = await Daily.findOne({ user }).lean();
  const claimed = last?.day === cairoDay();
  const streak = claimed || last?.day === cairoDay(new Date(Date.now() - 864e5)) ? last.streak : 0;
  return { enabled: days.some(Boolean), claimed, streak, days, next: days[streak % days.length] };
}
api.route({ method: 'get', path: '/daily', summary: 'Daily gift: what I get and my days in a row', response: DailyDto, handler: ({ user }) => dailyOf(user._id) });
api.route({
  method: 'post', path: '/daily', summary: 'Take the gift of today', limit: [20, 60], response: DailyDto,
  handler: async ({ user }) => {
    const { enabled, claimed, streak, next } = await dailyOf(user._id);
    if (!enabled) throw new AppError('NOT_AVAILABLE');
    if (claimed) throw new AppError('CONFLICT');
    await ensureWallet(user._id);
    const day = cairoDay();
    // The day is part of the key, so a second tap or a second phone gets nothing more.
    const key = `daily:${user._id}:${day}`;
    await once(key, () => null, async (session) => {
      if (next) await credit(session, { user: user._id, promo: next, type: 'promo', key, from: 'platform:promo', note: 'daily' });
      await Daily.updateOne({ user: user._id }, { day, streak: streak + 1 }, { upsert: true, session });
    });
    await pushWallet(user._id);
    return dailyOf(user._id);
  },
});

/** Compares every wallet with its ledger. Returns the ones that differ; the job raises an alert. */
export async function reconcile() {
  const rows = await Ledger.aggregate([{ $group: { _id: '$user', total: { $sum: '$amount' } } }, { $lookup: { from: 'wallets', localField: '_id', foreignField: 'user', as: 'w' } }, { $unwind: '$w' }, { $project: { total: 1, balance: { $add: ['$w.purchased', '$w.promo'] } } }, { $match: { $expr: { $ne: ['$total', '$balance'] } } }]);
  return rows.map((r) => ({ user: String(r._id), ledger: r.total, wallet: r.balance }));
}

const admin = createApi('Admin wallet', '/api/v1/admin/wallet');
export { admin as adminWallet };
const AdminEntry = Entry.extend({ user: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable(), lines: z.array(z.object({ account: z.string(), amount: z.number() })) });
admin.route({
  method: 'get', path: '/transactions', auth: 'admin', permission: 'wallet.read', summary: 'All ledger entries', query: pageQuery(100).extend({ type: z.enum(LEDGER_TYPES).optional(), userId: id.optional() }), response: page(AdminEntry),
  handler: async ({ query }) => {
    const p = await entries({ ...(query.type && { type: query.type }), ...(query.userId && { user: query.userId }) }, query);
    const users = new Map((await User.find({ _id: { $in: p.items.map((e) => e.user) } }).select('displayName publicId').lean()).map((u) => [String(u._id), { id: u._id, displayName: u.displayName, publicId: u.publicId }]));
    return { nextCursor: p.nextCursor, items: p.items.map((e) => ({ ...toEntry(e), user: users.get(String(e.user)) ?? null, lines: e.lines })) };
  },
});
admin.route({ method: 'get', path: '/users/:id', auth: 'admin', permission: 'wallet.read', summary: 'Balance of a user', params: z.object({ id }), response: WalletDto, handler: async ({ params }) => toWallet(await Wallet.findOne({ user: params.id }).lean()) });
admin.route({
  method: 'get', path: '/reconcile', auth: 'admin', permission: 'wallet.read', summary: 'Wallets that do not match the ledger (should be empty)', response: z.array(z.object({ user: z.string(), ledger: z.number(), wallet: z.number() })), handler: () => reconcile(),
});
admin.route({
  method: 'post', path: '/adjust', auth: 'admin', permission: 'wallet.adjust', summary: 'Grant promotional coins, or deduct coins', description: 'Writes a new ledger entry; history is never edited.',
  body: z.object({ userId: id, amount: z.number().int().min(-10_000_000).max(10_000_000).refine((n) => n !== 0), reason: z.string().trim().min(3).max(300), idempotencyKey }), response: WalletDto,
  handler: async (ctx) => {
    const { userId, amount, reason, idempotencyKey: k } = ctx.body;
    if (!await User.exists({ _id: userId })) throw new AppError('USER_NOT_FOUND');
    await ensureWallet(userId);
    const key = `adjust:${ctx.admin._id}:${k}`;
    const fresh = await once(key, () => false, async (session) => {
      if (amount > 0) await credit(session, { user: userId, promo: amount, type: 'promo', key, from: 'platform:promo', note: reason, admin: ctx.admin._id });
      else await spend(session, { user: userId, amount: -amount, type: 'adjustment', key, to: 'platform:adjustments', note: reason });
      return true;
    });
    if (fresh) await audit(ctx, 'wallet.adjust', { targetType: 'user', targetId: userId, reason, after: { amount } });
    await pushWallet(userId);
    return toWallet(await Wallet.findOne({ user: userId }).lean());
  },
});
admin.route({
  method: 'post', path: '/charge', auth: 'admin', permission: 'wallet.adjust', summary: 'Charge coins that were paid for outside the app', limit: [60, 60],
  description: '`account` is a username, an account number or an id. The coins count as purchased, with a ledger entry of their own.',
  body: z.object({ account: z.string().trim().min(3).max(60), coins: z.number().int().min(1).max(10_000_000), note: z.string().trim().min(3).max(300).describe('how it was paid'), idempotencyKey }),
  response: WalletDto.extend({ user: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }) }),
  handler: async (ctx) => {
    const { account, coins, note, idempotencyKey: k } = ctx.body;
    const name = account.replace(/^@/, '').toLowerCase();
    const user = await User.findOne({ $or: [{ username: name }, { publicId: name }, ...(/^[a-f0-9]{24}$/.test(name) ? [{ _id: name }] : [])], status: { $ne: 'deleted' } }).lean();
    if (!user) throw new AppError('USER_NOT_FOUND');
    await ensureWallet(user._id);
    const key = `charge:${ctx.admin._id}:${k}`;
    const fresh = await once(key, () => false, async (session) => { await credit(session, { user: user._id, purchased: coins, type: 'charge', key, from: 'platform:manual_sales', note, admin: ctx.admin._id }); return true; });
    if (fresh) {
      await audit(ctx, 'wallet.charge', { targetType: 'user', targetId: String(user._id), reason: note, after: { coins } });
      await notify({ user: user._id, kind: 'coins', data: { event: 'coins_added', coins, route: '/wallet' } });
      await pushWallet(user._id);
    }
    return { ...toWallet(await Wallet.findOne({ user: user._id }).lean()), user: { id: user._id, displayName: user.displayName, publicId: user.publicId } };
  },
});
admin.route({
  method: 'post', path: '/freeze', auth: 'admin', permission: 'wallet.adjust', summary: 'Freeze or release a wallet', body: z.object({ userId: id, frozen: z.boolean(), reason: z.string().trim().min(3).max(300) }), response: WalletDto,
  handler: async (ctx) => {
    await ensureWallet(ctx.body.userId);
    const w = await Wallet.findOneAndUpdate({ user: ctx.body.userId }, { frozen: ctx.body.frozen, frozenReason: ctx.body.frozen ? ctx.body.reason : null }, { returnDocument: 'after' }).lean();
    await audit(ctx, ctx.body.frozen ? 'wallet.freeze' : 'wallet.unfreeze', { targetType: 'user', targetId: ctx.body.userId, reason: ctx.body.reason });
    return toWallet(w);
  },
});
