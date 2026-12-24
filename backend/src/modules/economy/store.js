import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { sameId } from '../../lib/infra.js';
import { containsWord, escapeRegex, hasLink, parseDisplayName } from '../../lib/names.js';
import { getSettings } from '../settings/settings.js';
import { nameFree } from '../users/nameClaims.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { Media, provider } from '../media/media.service.js';
import { CHAT_SLOTS, Catalog, Item, RARITIES, SLOTS, available, englishOnly, stylize, view } from '../catalog/catalog.js';
import { Equipped, UserBadge, live } from '../engagement/appearance.js';
import { giveBadge } from '../engagement/engagement.js';
import { notify } from '../notifications/notifications.service.js';
import { Entitlement, benefitsOf } from './subscriptions.js';
import { Ledger, ensureWallet, idempotencyKey, once, pushWallet, spend } from './wallet.js';

const { Schema } = mongoose;
const ref = (name) => ({ type: Schema.Types.ObjectId, ref: name, required: true });

const inventorySchema = new Schema({ user: ref('User'), product: ref('StoreProduct'), kind: String, quantity: { type: Number, default: 1 }, expiresAt: { type: Date, default: null } }, { timestamps: true, collection: 'user_inventory' });
inventorySchema.index({ user: 1, product: 1 }, { unique: true });
inventorySchema.index({ expiresAt: 1 });
export const Inventory = mongoose.model('UserInventory', inventorySchema);

const purchaseSchema = new Schema({ user: ref('User'), product: ref('StoreProduct'), nameAr: String, nameEn: String, price: Number, ledger: Schema.Types.ObjectId }, { timestamps: true, collection: 'store_purchases' });
purchaseSchema.index({ user: 1, _id: -1 });
purchaseSchema.index({ product: 1, createdAt: -1 });
export const Purchase = mongoose.model('StorePurchase', purchaseSchema);

const wishSchema = new Schema({ user: ref('User'), product: ref('StoreProduct') }, { timestamps: true, collection: 'wishlists' });
wishSchema.index({ user: 1, product: 1 }, { unique: true });
const Wish = mongoose.model('Wishlist', wishSchema);

const onSale = (p, now = new Date()) => p.salePrice != null && (!p.saleStartsAt || p.saleStartsAt <= now) && (!p.saleEndsAt || p.saleEndsAt > now);
/** The only place a price is decided. The phone never sends one. */
export function priceOf(p, discountPercent = 0) {
  const base = onSale(p) ? Math.min(p.price, p.salePrice) : p.price;
  return Math.max(0, Math.floor((base * (100 - discountPercent)) / 100));
}

/** A badge product shows the badge itself. */
async function withIcons(rows) {
  const badges = new Map((await Catalog.badges.find({ _id: { $in: rows.map((p) => p.badge).filter(Boolean) } }).lean()).map((b) => [String(b._id), b]));
  return rows.map((p) => { const b = badges.get(String(p.badge)); return b ? { ...p, icon: b.icon, emblem: b.emblem ?? '', colors: b.colors ?? [], imageUrl: p.imageUrl || b.imageUrl } : p; });
}
const Product = z.looseObject({ id: z.string(), finalPrice: z.number(), onSale: z.boolean(), owned: z.boolean(), wished: z.boolean() });
async function toProducts(user, rows) {
  const ids = rows.map((p) => p._id);
  const [benefits, owned, wished] = await Promise.all([benefitsOf(user), Inventory.find({ user, product: { $in: ids }, ...live() }).distinct('product'), Wish.find({ user, product: { $in: ids } }).distinct('product')]);
  const [o, w] = [new Set(owned.map(String)), new Set(wished.map(String))];
  return (await withIcons(rows)).map((p) => ({ ...view(p), finalPrice: priceOf(p, benefits.storeDiscountPercent), onSale: onSale(p), owned: o.has(String(p._id)), wished: w.has(String(p._id)) }));
}

/** Gives what was paid for. Shared by coin purchases and verified real-money purchases. */
export async function deliver(session, user, product) {
  const existing = await Inventory.findOne({ user, product: product._id }).session(session).lean();
  const alive = existing && (!existing.expiresAt || existing.expiresAt > new Date());
  if (product.ownership === 'permanent' && alive) throw new AppError('ALREADY_OWNED');
  const expiresAt = product.ownership === 'timed' ? new Date((alive ? +existing.expiresAt : Date.now()) + product.durationDays * 864e5) : null;
  const item = await Inventory.findOneAndUpdate({ user, product: product._id }, { $set: { kind: product.kind, expiresAt }, ...(product.ownership === 'consumable' && { $inc: { quantity: 1 } }) }, { upsert: true, returnDocument: 'after', session }).lean();
  await Equipped.updateMany({ item: item._id }, { expiresAt }, { session });
  if (product.kind === 'badge') await giveBadge({ user, badge: product.badge, source: 'purchased', days: product.durationDays }, session);
  if (product.kind === 'publisher') await Entitlement.updateOne({ user, source: `product:${product._id}` }, { tier: product.render.tier, expiresAt }, { upsert: true, session });
  return item;
}

/** The team takes a product back: it is taken off, with whatever right it gave. */
export async function takeItem(user, product) {
  const item = await Inventory.findOneAndDelete({ user, product: product._id }).lean();
  if (!item) throw new AppError('NOT_FOUND');
  await Equipped.deleteMany({ item: item._id });
  if (product.kind === 'badge') await UserBadge.deleteMany({ user, badge: product.badge, source: 'purchased' });
  if (product.kind === 'publisher') await Entitlement.deleteMany({ user, source: `product:${product._id}` });
  if (product.kind === 'gif_avatar') await stillAvatar(user);
}

export async function purchase(user, productId, clientKey) {
  await ensureWallet(user);
  const key = `store:${user}:${clientKey}`;
  const { storeDiscountPercent, tier } = await benefitsOf(user);
  const load = () => Inventory.findOne({ user, product: productId }).lean();
  const item = await once(key, load, async (session) => {
    const product = await Catalog.products.findOne({ _id: productId, ...available() }).session(session).lean();
    if (!product || (product.vipOnly && !tier)) throw new AppError('NOT_AVAILABLE');
    const price = priceOf(product, storeDiscountPercent);
    // Paying first locks this wallet, so the limit below cannot be passed by two taps at once.
    const entry = await spend(session, { user, amount: price, type: 'store_purchase', key, to: 'platform:store', ref: { kind: 'product', id: product._id } });
    if (product.limitPerUser && await Purchase.countDocuments({ user, product: product._id }).session(session) >= product.limitPerUser) throw new AppError('LIMIT_REACHED');
    if (product.stock !== null) {
      const left = await Catalog.products.updateOne({ _id: product._id, stock: { $gt: 0 } }, { $inc: { stock: -1 } }, { session });
      if (!left.modifiedCount) throw new AppError('NOT_AVAILABLE');
    }
    const owned = await deliver(session, user, product);
    await Purchase.create([{ user, product: product._id, nameAr: product.nameAr, nameEn: product.nameEn, price, ledger: entry._id }], { session });
    return owned;
  });
  await pushWallet(user);
  return item;
}

export const ownsKind = (user, kind) => Inventory.exists({ $and: [{ user, kind, quantity: { $gt: 0 } }, live()] });
const mayWriteEntry = async (user) => Boolean((await benefitsOf(user)).tier || await ownsKind(user, 'entry_message'));
/** The words that announce this person in a room, or null when they did not write any or the right ended. */
export async function entryMessageOf(user) {
  const { text, color } = user.entryMessage ?? {};
  return text && await mayWriteEntry(user._id) ? { text, color } : null;
}

/** Places outside this module where an item can be in use (a room's look), so "take it off" reaches them too. */
export const usedElsewhere = { worn: [], off: [] };

const InventoryDto = z.object({ id: z.string(), product: Item, quantity: z.number(), expiresAt: z.string().nullable(), equipped: z.array(z.string()).describe('scopes where it is worn') });
async function toInventory(user, rows) {
  const [products, worn] = await Promise.all([Catalog.products.find({ _id: { $in: rows.map((r) => r.product) } }).lean(), Equipped.find({ user, item: { $in: rows.map((r) => r._id) } }).lean()]);
  const byId = new Map((await withIcons(products)).map((p) => [String(p._id), p]));
  for (const find of usedElsewhere.worn) worn.push(...await find(user, rows.map((r) => r._id)));
  return rows.filter((r) => byId.has(String(r.product))).map((r) => ({ id: r._id, product: view(byId.get(String(r.product))), quantity: r.quantity, expiresAt: r.expiresAt, equipped: worn.filter((w) => sameId(w.item, r._id)).map((w) => w.scope) }));
}

const api = createApi('Store', '/api/v1/store');
export default api;

api.route({
  method: 'get', path: '/home', summary: 'Store front', response: z.object({ categories: z.array(Item), sections: z.array(z.object({ key: z.string(), items: z.array(Product) })) }),
  handler: async ({ user }) => {
    const list = (extra, sort = { order: 1, _id: -1 }) => Catalog.products.find({ ...available(), ...extra }).sort(sort).limit(12).lean();
    const now = new Date();
    const best = (await Purchase.aggregate([{ $match: { createdAt: { $gt: new Date(now - 30 * 864e5) } } }, { $group: { _id: '$product', n: { $sum: 1 } } }, { $sort: { n: -1 } }, { $limit: 12 }])).map((b) => b._id);
    const [categories, ...lists] = await Promise.all([
      Catalog['store-categories'].find({ active: true, archived: false }).sort({ order: 1 }).lean(),
      list({ featured: true }), list({ salePrice: { $ne: null } }), list({ _id: { $in: best } }), list({}, { _id: -1 }), list({ exclusive: true }), list({ seasonal: true }), list({ endsAt: { $gt: now } }, { endsAt: 1 }),
    ]);
    const keys = ['featured', 'offers', 'best', 'new', 'exclusive', 'seasonal', 'limited'];
    const sections = await Promise.all(lists.map(async (rows, i) => ({ key: keys[i], items: (await toProducts(user._id, rows)).filter((p) => keys[i] !== 'offers' || p.onSale) })));
    return { categories: categories.map(view), sections: sections.filter((s) => s.items.length) };
  },
});
api.route({
  method: 'get', path: '/products', summary: 'Search and filter products', response: page(Product),
  query: pageQuery().extend({ q: z.string().trim().max(60).optional(), category: z.string().max(40).optional(), rarity: z.enum(RARITIES).optional(), kind: z.enum(Object.keys(SLOTS)).optional(), wishlist: z.enum(['true']).optional() }),
  handler: async ({ user, query }) => {
    const and = [cursorFilter(query.cursor, '_id')];
    if (query.q) { const re = { $regex: escapeRegex(query.q), $options: 'i' }; and.push({ $or: [{ nameAr: re }, { nameEn: re }] }); }
    if (query.wishlist) and.push({ _id: { $in: await Wish.find({ user: user._id }).distinct('product') } });
    const base = available();
    const rows = await Catalog.products.find({ ...base, $and: [...base.$and, ...and], ...(query.category && { category: query.category }), ...(query.rarity && { rarity: query.rarity }), ...(query.kind && { kind: query.kind }) }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toProducts(user._id, items), nextCursor };
  },
});
api.route({
  method: 'get', path: '/products/:id', summary: 'One product', params: z.object({ id }), response: Product,
  handler: async ({ user, params }) => {
    const p = await Catalog.products.findOne({ _id: params.id, ...available() }).lean();
    if (!p) throw new AppError('NOT_FOUND');
    return (await toProducts(user._id, [p]))[0];
  },
});
api.route({
  method: 'post', path: '/products/:id/purchase', summary: 'Buy with coins', limit: [30, 60], params: z.object({ id }), body: z.object({ idempotencyKey }), response: InventoryDto,
  handler: async ({ user, params, body }) => (await toInventory(user._id, [await purchase(user._id, params.id, body.idempotencyKey)]))[0],
});
for (const [method, on] of [['put', true], ['delete', false]]) {
  api.route({
    method, path: '/wishlist/:id', summary: `${on ? 'Add to' : 'Remove from'} wishlist`, params: z.object({ id }), response: ok,
    handler: async ({ user, params }) => {
      if (on) await Wish.updateOne({ user: user._id, product: params.id }, {}, { upsert: true });
      else await Wish.deleteOne({ user: user._id, product: params.id });
      return OK;
    },
  });
}
api.route({
  method: 'get', path: '/inventory', summary: 'What I own', query: pageQuery().extend({ kind: z.enum(Object.keys(SLOTS)).optional(), expiring: z.enum(['true']).optional() }), response: page(InventoryDto),
  handler: async ({ user, query }) => {
    const when = query.expiring ? { expiresAt: { $gt: new Date(), $lt: new Date(Date.now() + 7 * 864e5) } } : live();
    const rows = await Inventory.find({ $and: [{ user: user._id }, when, cursorFilter(query.cursor, '_id'), query.kind ? { kind: query.kind } : {}] }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toInventory(user._id, items), nextCursor };
  },
});
api.route({
  method: 'get', path: '/purchases', summary: 'Purchase history', query: pageQuery(), response: page(z.object({ id: z.string(), nameAr: z.string(), nameEn: z.string(), price: z.number(), createdAt: z.string() })),
  handler: async ({ user, query }) => {
    const rows = await Purchase.find({ user: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { nextCursor, items: items.map((p) => ({ id: p._id, nameAr: p.nameAr, nameEn: p.nameEn, price: p.price, createdAt: p.createdAt })) };
  },
});

async function ownedItem(user, itemId) {
  const item = await Inventory.findOne({ $and: [{ _id: itemId, user, quantity: { $gt: 0 } }, live()] }).lean();
  if (!item) throw new AppError('NOT_OWNED');
  return { item, product: await Catalog.products.findById(item.product).lean() };
}
api.route({
  method: 'put', path: '/inventory/:id/equip', summary: 'Wear an item, everywhere or in one chat', params: z.object({ id }), response: ok,
  description: 'For `name_style` send the English text and `confirm: true`; the registered name is kept, and the styled one is shown above it.',
  body: z.object({ conversationId: id.optional(), text: z.string().trim().max(120).optional(), confirm: z.boolean().default(false) }),
  handler: async ({ user, params, body }) => {
    const { item, product } = await ownedItem(user._id, params.id);
    const slot = SLOTS[product.kind];
    if (!slot || slot.startsWith('room:')) throw new AppError('NOT_AVAILABLE');
    if (body.conversationId && !CHAT_SLOTS.includes(product.kind)) throw new AppError('NOT_AVAILABLE');
    if (body.conversationId && !await mongoose.model('PrivateConversation').exists({ _id: body.conversationId, 'members.user': user._id })) throw new AppError('NOT_FOUND');
    const render = { ...product.render };
    // What the team uploaded goes with it, so showing a person needs nothing more.
    if (product.artUrl) render.art = product.artUrl;
    if (product.soundUrl) render.sound = product.soundUrl;
    if (product.kind === 'name_style') {
      if (!body.text || !englishOnly(body.text)) throw new AppError('NAME_ENGLISH_ONLY');
      const { name } = parseDisplayName(body.text, (await getSettings()).registration);
      // A styled name is still a name: it may be my own name in English letters, never someone else's.
      if (!await nameFree(name, user._id)) throw new AppError('NAME_TAKEN');
      if (!body.confirm) throw new AppError('CONFIRM_REQUIRED', { preview: stylize(name, render.style) });
      render.text = stylize(name, render.style);
    }
    await Equipped.updateOne({ user: user._id, slot, scope: body.conversationId ? `chat:${body.conversationId}` : 'global' }, { item: item._id, product: product._id, render, expiresAt: item.expiresAt }, { upsert: true });
    return OK;
  },
});
api.route({
  method: 'delete', path: '/inventory/:id/equip', summary: 'Stop using an item: everywhere, or in one chat. It stays mine; nothing is refunded.', params: z.object({ id }), query: z.object({ conversationId: id.optional() }), response: ok,
  handler: async ({ user, params, query }) => {
    await Equipped.deleteMany({ user: user._id, item: params.id, ...(query.conversationId && { scope: `chat:${query.conversationId}` }) });
    if (!query.conversationId && await Inventory.exists({ _id: params.id, user: user._id })) for (const off of usedElsewhere.off) await off(user._id, params.id);
    return OK;
  },
});
api.route({
  method: 'get', path: '/looks', summary: 'My items, or the look of one conversation', query: z.object({ conversationId: id }), response: z.record(z.string(), z.any()),
  handler: async ({ user, query }) => {
    const rows = await Equipped.find({ $and: [{ user: user._id, slot: { $in: CHAT_SLOTS }, scope: { $in: ['global', `chat:${query.conversationId}`] } }, live()] }).sort({ scope: -1 }).lean();
    return Object.fromEntries(rows.map((r) => [r.slot, r.render])); // "global" sorts before "chat:" here, so the chat's own look wins
  },
});
const Pack = Item.extend({ stickers: z.array(z.string()) });
api.route({
  method: 'get', path: '/stickers', summary: 'Sticker packs I can use', response: z.array(Pack),
  handler: async ({ user }) => (await Catalog['sticker-packs'].find({ active: true, archived: false, $or: [{ free: true }, { _id: { $in: await ownedPacks(user._id) } }] }).sort({ order: 1 }).lean()).map(view),
});
export async function ownedPacks(user) {
  const products = await Inventory.find({ $and: [{ user, kind: 'sticker_pack' }, live()] }).distinct('product');
  return Catalog.products.find({ _id: { $in: products } }).distinct('stickerPack');
}

/** When the pass ends the picture stays, but stops moving. */
async function stillAvatar(user) {
  const { avatarMedia } = await User.findById(user).select('avatarMedia').lean() ?? {};
  const media = avatarMedia && await Media.findOne({ _id: avatarMedia, animated: true }).lean();
  if (media) await User.updateOne({ _id: user, avatarMedia }, { avatarUrl: provider.url(media.publicId, { format: 'png', transformation: [{ page: 1, width: 640, height: 640, crop: 'limit' }] }) });
}

const Entry = z.object({ allowed: z.boolean(), text: z.string(), color: z.string() });
const toEntry = async (user) => ({ allowed: await mayWriteEntry(user._id), text: user.entryMessage?.text ?? '', color: user.entryMessage?.color ?? '#F2D79B' });
api.route({ method: 'get', path: '/entry-message', summary: 'My words when I enter a room', response: Entry, handler: ({ user }) => toEntry(user) });
api.route({
  method: 'put', path: '/entry-message', summary: 'Write my entry message and choose its color', limit: [20, 3600], response: Entry,
  description: 'For VIP members, and for owners of the entry message pass. Empty text removes it.',
  body: z.object({ text: z.string().trim().max(80), color: z.string().regex(/^#[0-9a-fA-F]{6}$/) }),
  handler: async ({ user, body }) => {
    if (!await mayWriteEntry(user._id)) throw new AppError('ENTRY_REQUIRED');
    const { registration } = await getSettings();
    // Everyone in the room sees it, so the rules of public names apply: no insults, no pretending to be the team, no advertising.
    if (hasLink(body.text) || containsWord(body.text, [...registration.bannedWords, ...registration.reservedWords])) throw new AppError('CONTENT_RESTRICTED');
    return toEntry(await User.findByIdAndUpdate(user._id, { entryMessage: body }, { returnDocument: 'after' }).lean());
  },
});

const SPENDING = { store: ['store_purchase'], gifts: ['gift_send'], all: ['store_purchase', 'gift_send', 'boost', 'subscription'] };
api.route({
  method: 'get', path: '/top', summary: 'Who spent the most coins', description: 'Read from the ledger. People can leave the list in their privacy settings.',
  query: z.object({ by: z.enum(['all', 'store', 'gifts']).default('all'), days: z.coerce.number().int().min(1).max(365).default(30) }),
  response: z.object({ items: z.array(z.object({ user: UserCard, total: z.number(), count: z.number() })), me: z.object({ total: z.number(), rank: z.number().nullable() }) }),
  handler: async ({ user, query }) => {
    const rows = await Ledger.aggregate([
      { $match: { type: { $in: SPENDING[query.by] }, createdAt: { $gt: new Date(Date.now() - query.days * 864e5) }, amount: { $lt: 0 } } },
      { $group: { _id: '$user', total: { $sum: { $multiply: ['$amount', -1] } }, count: { $sum: 1 } } }, { $sort: { total: -1, _id: 1 } }, { $limit: 300 },
    ]);
    const open = new Set((await User.find({ _id: { $in: rows.map((r) => r._id) }, status: 'active', 'privacy.spending': { $nin: ['friends', 'nobody'] } }).distinct('_id')).map(String));
    const list = rows.filter((r) => open.has(String(r._id)));
    const at = list.findIndex((r) => sameId(r._id, user._id));
    const cards = await cardMap(user._id, list.slice(0, 50).map((r) => r._id));
    return {
      items: list.slice(0, 50).filter((r) => cards.has(String(r._id))).map((r) => ({ user: cards.get(String(r._id)), total: r.total, count: r.count })),
      me: { total: rows.find((r) => sameId(r._id, user._id))?.total ?? 0, rank: at < 0 ? null : at + 1 },
    };
  },
});

/** Takes expired items off and tells their owners, once. */
export async function expireItems(now = new Date()) {
  const rows = await Inventory.find({ expiresAt: { $lte: now } }).limit(1000).lean();
  for (const r of rows) {
    await Equipped.deleteMany({ item: r._id });
    if (r.kind === 'gif_avatar') await stillAvatar(r.user);
    if ((await Inventory.deleteOne({ _id: r._id, expiresAt: { $lte: now } })).deletedCount) await notify({ user: r.user, kind: 'store', data: { event: 'item_expired', route: '/inventory' } });
  }
  return rows.length;
}
export { ownedItem };
