import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { sameId } from '../../lib/infra.js';
import { getSettings } from '../settings/settings.js';
import { Catalog, Item, available, view } from '../catalog/catalog.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { allows, relationTo } from '../social/relations.js';
import { notify } from '../notifications/notifications.service.js';
import { track } from '../engagement/engagement.js';
import { benefitsOf } from './subscriptions.js';
import { credit, ensureWallet, idempotencyKey, once, pushWallet, spend } from './wallet.js';

const { Schema } = mongoose;
const schema = new Schema({
  from: { type: Schema.Types.ObjectId, required: true }, to: { type: Schema.Types.ObjectId, required: true }, gift: { type: Schema.Types.ObjectId, required: true },
  snapshot: Schema.Types.Mixed, quantity: Number, total: Number, place: { kind: String, id: Schema.Types.ObjectId }, key: { type: String, unique: true },
}, { timestamps: true, collection: 'gift_transactions' });
schema.index({ to: 1, _id: -1 });
schema.index({ from: 1, _id: -1 });
schema.index({ createdAt: -1 });
schema.index({ 'place.id': 1, createdAt: -1 });
export const GiftTransaction = mongoose.model('GiftTransaction', schema);

/** place kind → function that checks both people may be there, and one that shows the gift there. */
/** Steps inside the same transaction as the gift: ({ session, row, entry }) — `entry` tells which coins paid for it. */
export const inGift = [];
export const giftPlaces = { profile: { check: async () => {}, show: async () => {} } };

const api = createApi('Gifts', '/api/v1/gifts');
export default api;

api.route({ method: 'get', path: '/', summary: 'Gifts on sale', response: z.array(Item), handler: async () => (await Catalog.gifts.find(available()).sort({ order: 1, price: 1 }).lean()).map(view) });

const Sent = z.object({ id: z.string(), gift: Item, quantity: z.number(), total: z.number(), from: UserCard.nullable(), to: UserCard.nullable(), createdAt: z.string() });
async function toSent(viewer, rows) {
  const cards = await cardMap(viewer, rows.flatMap((r) => [r.from, r.to]));
  return rows.map((r) => ({ id: r._id, gift: r.snapshot, quantity: r.quantity, total: r.total, from: cards.get(String(r.from)) ?? null, to: cards.get(String(r.to)) ?? null, createdAt: r.createdAt }));
}

export { toSent };
export const SendBody = z.object({ giftId: id, toUserId: id, quantity: z.number().int().min(1).max(99).default(1), place: z.object({ kind: z.enum(['profile', 'chat', 'room']), id: id.optional() }).default({ kind: 'profile' }), idempotencyKey });
/** One gift from `user`. `quiet`: no message nor effect in the place (a gift to every microphone shows once, for all). */
export async function sendGift(user, body, { quiet = false } = {}) {
  const { toUserId, quantity, place } = body;
  if (sameId(user._id, toUserId)) throw new AppError('CANNOT_TARGET_SELF');
  const key = `gift:${user._id}:${body.idempotencyKey}`;
  const before = await GiftTransaction.findOne({ key }).lean();
  if (before) return { row: before, target: null, fresh: false };
  const target = await User.findOne({ _id: toUserId, status: 'active' }).lean();
  if (!target) throw new AppError('USER_NOT_FOUND');
  if (target?.botRole === 'member') throw new AppError('PRIVACY_RESTRICTED'); // coins are never spent on the room's accounts
  if (!allows(target, 'gifts', await relationTo(user._id, toUserId))) throw new AppError('PRIVACY_RESTRICTED');
  if (place.kind !== 'profile' && !place.id) throw new AppError('VALIDATION_ERROR');
  await giftPlaces[place.kind].check(user, target, place.id);
  const { giftRewardPercent } = (await getSettings()).economy;
  const { tier } = await benefitsOf(user._id);
  await Promise.all([ensureWallet(user._id), ensureWallet(toUserId)]);
  let fresh = false;
  const row = await once(key, () => GiftTransaction.findOne({ key }).lean(), async (session) => {
    const gift = await Catalog.gifts.findOne({ _id: body.giftId, ...available() }).session(session).lean();
    if (!gift || !gift.places.includes(place.kind) || (gift.category === 'vip' && !tier)) throw new AppError('NOT_AVAILABLE');
    const total = gift.price * quantity;
    const entry = await spend(session, { user: user._id, amount: total, type: 'gift_send', key, to: 'platform:gifts', ref: { kind: 'gift', id: gift._id } });
    if (gift.limitPerDay) {
      const [today] = await GiftTransaction.aggregate([{ $match: { from: user._id, gift: gift._id, createdAt: { $gt: new Date(Date.now() - 864e5) } } }, { $group: { _id: null, n: { $sum: '$quantity' } } }]).session(session);
      if ((today?.n ?? 0) + quantity > gift.limitPerDay) throw new AppError('LIMIT_REACHED');
    }
    const reward = Math.floor((total * giftRewardPercent) / 100);
    if (reward) await credit(session, { user: target._id, promo: reward, type: 'gift_reward', key: `${key}:reward`, from: 'platform:gifts', ref: { kind: 'gift', id: gift._id } });
    const { price, limitPerDay, places, ...snapshot } = view(gift);
    const [doc] = await GiftTransaction.create([{ from: user._id, to: target._id, gift: gift._id, snapshot: { ...snapshot, price }, quantity, total, place, key }], { session });
    for (const step of inGift) await step({ session, row: doc, entry });
    fresh = true;
    return doc.toObject();
  });
  if (fresh) {
    if (quiet) await giftPlaces[place.kind].quiet?.(user, target, row, place.id);
    else await giftPlaces[place.kind].show(user, target, row, place.id);
    await notify({ user: target._id, kind: 'gift', actor: user._id, data: { event: 'gift', icon: row.snapshot.icon, quantity } });
    await Promise.all([pushWallet(user._id), pushWallet(target._id), track(user._id, 'giftsSent', quantity), track(target._id, 'giftsReceived', quantity)]);
  }
  return { row, target, fresh };
}

api.route({
  method: 'post', path: '/send', summary: 'Send a gift on a profile, in a chat or in a room', limit: [60, 60], response: Sent,
  body: SendBody,
  handler: async ({ user, body }) => {
    const { row } = await sendGift(user, body);
    return (await toSent(user._id, [row]))[0];
  },
});
api.route({
  method: 'get', path: '/history', summary: 'Gifts I sent or received', query: pageQuery().extend({ box: z.enum(['received', 'sent']).default('received') }), response: page(Sent),
  handler: async ({ user, query }) => {
    const rows = await GiftTransaction.find({ [query.box === 'sent' ? 'from' : 'to']: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toSent(user._id, items), nextCursor };
  },
});
api.route({
  method: 'get', path: '/users/:id', summary: 'Gift gallery of a profile', params: z.object({ id }), response: z.array(z.object({ gift: Item, count: z.number() })),
  handler: async ({ user, params }) => {
    const owner = await User.findById(params.id).lean();
    if (!owner || !allows(owner, 'profile', await relationTo(user._id, params.id))) throw new AppError('PRIVACY_RESTRICTED');
    const rows = await GiftTransaction.aggregate([{ $match: { to: owner._id } }, { $sort: { _id: -1 } }, { $group: { _id: '$gift', count: { $sum: '$quantity' }, gift: { $first: '$snapshot' } } }, { $sort: { 'gift.price': -1 } }, { $limit: 100 }]);
    return rows.map((r) => ({ gift: r.gift, count: r.count }));
  },
});
api.route({
  method: 'get', path: '/leaderboard', summary: 'Top senders or receivers', query: z.object({ by: z.enum(['sent', 'received']).default('sent'), days: z.coerce.number().int().min(1).max(90).default(7), roomId: id.optional() }), response: z.array(z.object({ user: UserCard, total: z.number() })),
  handler: async ({ user, query }) => {
    const rows = await GiftTransaction.aggregate([{ $match: { createdAt: { $gt: new Date(Date.now() - query.days * 864e5) }, ...(query.roomId && { 'place.kind': 'room', 'place.id': new mongoose.Types.ObjectId(query.roomId) }) } }, { $group: { _id: query.by === 'sent' ? '$from' : '$to', total: { $sum: '$total' } } }, { $sort: { total: -1 } }, { $limit: 50 }]);
    const cards = await cardMap(user._id, rows.map((r) => r._id));
    return rows.filter((r) => cards.has(String(r._id))).map((r) => ({ user: cards.get(String(r._id)), total: r.total }));
  },
});
