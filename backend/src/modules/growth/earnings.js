import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate } from '../../lib/infra.js';
import { getSettings } from '../settings/settings.js';
import { audit } from '../admin/admin.service.js';
import { inGift } from '../economy/gifts.js';
import { credit, ensureWallet, idempotencyKey, pushWallet } from '../economy/wallet.js';
import { notify } from '../notifications/notifications.service.js';
import { rooms } from '../spaces/rooms.js';
import { User } from '../users/user.model.js';

/**
 * What room creators earn from gifts in their rooms. It is kept apart from coins: the entries are written once and
 * never changed, and only the part of a gift that was paid with bought coins counts, so free coins never become money.
 */
const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const Account = mongoose.model('EarningAccount', new Schema({ user: { type: oid, required: true, unique: true }, balance: { type: Number, default: 0, min: 0 }, total: { type: Number, default: 0 } }, { collection: 'earning_accounts' }));
const entrySchema = new Schema({ key: { type: String, required: true, unique: true }, user: { type: oid, required: true }, type: { type: String, enum: ['gift', 'to_coins', 'payout', 'returned'], required: true }, amount: { type: Number, required: true }, room: oid, balanceAfter: Number }, { timestamps: { createdAt: true, updatedAt: false }, collection: 'earning_entries' });
entrySchema.index({ user: 1, _id: -1 });
for (const op of ['updateOne', 'updateMany', 'findOneAndUpdate', 'replaceOne', 'deleteOne', 'deleteMany', 'findOneAndDelete']) entrySchema.pre(op, () => { throw new Error('earning_entries is append-only'); });
const Entry = mongoose.model('EarningEntry', entrySchema);
const payoutSchema = new Schema({ user: { type: oid, required: true }, coins: Number, amountMinor: Number, currency: String, method: String, details: { type: String, default: '' }, status: { type: String, enum: ['pending', 'paid', 'rejected'], default: 'pending' }, note: { type: String, default: '' }, by: oid, key: { type: String, unique: true } }, { timestamps: true, collection: 'payouts' });
payoutSchema.index({ status: 1, _id: -1 }); payoutSchema.index({ user: 1, _id: -1 });
const Payout = mongoose.model('Payout', payoutSchema);

async function post(session, { user, amount, type, key, room }) {
  await Account.updateOne({ user }, {}, { upsert: true, session });
  const after = await Account.findOneAndUpdate({ user, balance: { $gte: -amount } }, { $inc: { balance: amount, ...(type === 'gift' && { total: amount }) } }, { session, returnDocument: 'after' }).lean();
  if (!after) throw new AppError('LIMIT_REACHED');
  await Entry.create([{ key, user, type, amount, room, balanceAfter: after.balance }], { session });
}
inGift.push(async ({ session, row, entry }) => {
  if (row.place?.kind !== 'room') return;
  const { earnings } = await getSettings();
  if (!earnings.enabled || !earnings.percent) return;
  const bought = -(entry.lines.find((l) => l.account.endsWith(':purchased'))?.amount ?? 0);
  const coins = Math.floor((bought * earnings.percent) / 100);
  if (coins <= 0) return;
  const room = await rooms.Space.findById(row.place.id).select('owner').session(session).lean();
  if (room) await post(session, { user: room.owner, amount: coins, type: 'gift', key: `gift:${row._id}`, room: room._id });
});

const api = createApi('Earnings', '/api/v1/earnings');
export default api;
const PayoutDto = z.object({ id: z.string(), coins: z.number(), amountMinor: z.number(), currency: z.string(), method: z.string(), status: z.string(), note: z.string(), createdAt: z.string() });
const toPayout = (p) => ({ id: p._id, coins: p.coins, amountMinor: p.amountMinor, currency: p.currency, method: p.method, status: p.status, note: p.note, createdAt: p.createdAt });
const Dto = z.object({ enabled: z.boolean(), percent: z.number(), balance: z.number(), total: z.number(), minCoins: z.number(), coinsPerUnit: z.number(), currency: z.string(), cashOut: z.boolean(), entries: z.array(z.object({ id: z.string(), type: z.string(), amount: z.number(), createdAt: z.string() })), payouts: z.array(PayoutDto) });
async function earningsOf(user) {
  const [{ earnings: s }, a, entries, payouts] = await Promise.all([getSettings(), Account.findOne({ user }).lean(), Entry.find({ user }).sort({ _id: -1 }).limit(30).lean(), Payout.find({ user }).sort({ _id: -1 }).limit(20).lean()]);
  return { enabled: s.enabled, percent: s.percent, balance: a?.balance ?? 0, total: a?.total ?? 0, minCoins: s.minCoins, coinsPerUnit: s.coinsPerUnit, currency: s.currency, cashOut: s.cashOut, entries: entries.map((e) => ({ id: e._id, type: e.type, amount: e.amount, createdAt: e.createdAt })), payouts: payouts.map(toPayout) };
}
const onlyOnce = async (run) => { try { await inTransaction(run); } catch (err) { if (!isDuplicate(err)) throw err; } };
api.route({ method: 'get', path: '/', summary: 'What my rooms earned', response: Dto, handler: ({ user }) => earningsOf(user._id) });
api.route({
  method: 'post', path: '/to-coins', summary: 'Turn earnings into coins to spend', limit: [20, 60], body: z.object({ coins: z.number().int().min(1).max(10_000_000), idempotencyKey }), response: Dto,
  handler: async ({ user, body }) => {
    await ensureWallet(user._id);
    const key = `earn:${user._id}:${body.idempotencyKey}`;
    await onlyOnce(async (session) => { await post(session, { user: user._id, amount: -body.coins, type: 'to_coins', key }); await credit(session, { user: user._id, promo: body.coins, type: 'earning', key, from: 'platform:earnings' }); });
    await pushWallet(user._id);
    return earningsOf(user._id);
  },
});
api.route({
  method: 'post', path: '/payout', summary: 'Ask for money; the team pays outside the app', limit: [10, 3600], body: z.object({ coins: z.number().int().min(1).max(10_000_000), method: z.string().trim().min(2).max(40), details: z.string().trim().min(3).max(200).describe('where to send it; only the finance team sees this'), idempotencyKey }), response: Dto,
  handler: async ({ user, body }) => {
    const { earnings: s } = await getSettings();
    if (!s.cashOut) throw new AppError('NOT_AVAILABLE');
    if (body.coins < s.minCoins) throw new AppError('LIMIT_REACHED', { min: s.minCoins });
    const key = `payout:${user._id}:${body.idempotencyKey}`;
    await onlyOnce(async (session) => { await post(session, { user: user._id, amount: -body.coins, type: 'payout', key }); await Payout.create([{ key, user: user._id, coins: body.coins, amountMinor: Math.floor((body.coins / s.coinsPerUnit) * 100), currency: s.currency, method: body.method, details: body.details }], { session }); });
    return earningsOf(user._id);
  },
});

const admin = createApi('Admin earnings', '/api/v1/admin/earnings');
export { admin as adminEarnings };
const AdminPayout = PayoutDto.extend({ details: z.string(), user: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable() });
admin.route({
  method: 'get', path: '/payouts', auth: 'admin', permission: 'wallet.adjust', summary: 'Requests for money', query: pageQuery(100).extend({ status: z.enum(['pending', 'paid', 'rejected']).default('pending') }), response: page(AdminPayout).extend({ owed: z.number().describe('earnings of everyone that are not spent yet') }),
  handler: async ({ query }) => {
    const p = paginate(await Payout.find({ status: query.status, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id');
    const [users, owed] = await Promise.all([User.find({ _id: { $in: p.items.map((x) => x.user) } }).select('displayName publicId').lean(), Account.aggregate([{ $group: { _id: null, n: { $sum: '$balance' } } }])]);
    const who = new Map(users.map((u) => [String(u._id), { id: u._id, displayName: u.displayName, publicId: u.publicId }]));
    return { nextCursor: p.nextCursor, owed: owed[0]?.n ?? 0, items: p.items.map((x) => ({ ...toPayout(x), details: x.details, user: who.get(String(x.user)) ?? null })) };
  },
});
admin.route({
  method: 'post', path: '/payouts/:id', auth: 'admin', permission: 'wallet.adjust', summary: 'Mark a request as paid, or refuse it and give the earnings back', params: z.object({ id }), body: z.object({ paid: z.boolean(), note: z.string().trim().min(3).max(300) }), response: PayoutDto,
  handler: async (ctx) => {
    let p;
    await inTransaction(async (session) => {
      // Where the money went is needed no longer once the request is closed.
      p = await Payout.findOneAndUpdate({ _id: ctx.params.id, status: 'pending' }, { status: ctx.body.paid ? 'paid' : 'rejected', note: ctx.body.note, by: ctx.admin._id, details: '' }, { session, returnDocument: 'after' }).lean();
      if (!p) throw new AppError('CONFLICT');
      if (!ctx.body.paid) await post(session, { user: p.user, amount: p.coins, type: 'returned', key: `return:${p._id}` });
    });
    await audit(ctx, ctx.body.paid ? 'payout.paid' : 'payout.reject', { targetType: 'user', targetId: String(p.user), reason: ctx.body.note, after: { coins: p.coins, amountMinor: p.amountMinor, currency: p.currency } });
    await notify({ user: p.user, kind: 'coins', data: { event: ctx.body.paid ? 'withdraw_paid' : 'withdraw_rejected', route: '/earnings' } });
    return toPayout(p);
  },
});
