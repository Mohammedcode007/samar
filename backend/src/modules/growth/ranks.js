import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { redis, sameId, logger } from '../../lib/infra.js';
import { env } from '../../config/env.js';
import { nameKey } from '../../lib/names.js';
import { Catalog, RESOURCES } from '../catalog/catalog.js';
import { afterMessage, answerAs, deleteMessages } from '../chats/chat.service.js';
import { credit, ensureWallet, once, pushWallet, Wallet } from '../economy/wallet.js';
import { audit } from '../admin/admin.service.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { claimNames } from '../users/nameClaims.js';
import { UserCard, publicCards } from '../users/users.dto.js';

/**
 * Ranks are made in the dashboard (catalog → ranks), each with a moving Lottie symbol shown on the profile.
 * A rank that may transfer coins makes its holder an agent: they write to the «إدارة سمر» account
 *   تحويل 500 @username 1234
 * where 1234 is the code the team gave them. The server checks the code and the rank's daily limit, credits
 * through the ledger once per message, answers with a receipt, and keeps every transfer for the dashboard.
 */

const { Schema } = mongoose;
const transferSchema = new Schema({
  agent: { type: Schema.Types.ObjectId, index: true }, receiver: { type: Schema.Types.ObjectId, index: true },
  rank: Schema.Types.ObjectId, rankName: String, coins: Number, day: { type: String, index: true },
  key: { type: String, unique: true }, ref: String,
}, { timestamps: { createdAt: true, updatedAt: false }, collection: 'agent_transfers' });
transferSchema.index({ createdAt: -1 });
export const AgentTransfer = mongoose.model('AgentTransfer', transferSchema);

// ---------- Ranks ----------
export const RankView = z.object({ id: z.string(), key: z.string(), nameAr: z.string(), nameEn: z.string(), animationUrl: z.string(), imageUrl: z.string(), color: z.string() });
const toRank = (r) => r && { id: String(r._id), key: r.key, nameAr: r.nameAr, nameEn: r.nameEn, animationUrl: r.animationUrl ?? '', imageUrl: r.imageUrl ?? '', color: r.color ?? '#F5AD4B' };
export async function rankOf(userId) {
  const u = await User.findById(userId).select('rank').lean();
  if (!u?.rank) return null;
  const r = await Catalog.ranks.findOne({ _id: u.rank, archived: false, active: true }).lean();
  return toRank(r) ?? null;
}

const cairoDay = (d = new Date()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d);
const hashPin = (pin, salt = crypto.randomBytes(16).toString('base64url')) => `${salt}:${crypto.scryptSync(pin, salt, 32).toString('base64url')}`;
const samePin = (pin, stored) => {
  if (!stored) return false;
  const [salt, hash] = stored.split(':');
  const a = Buffer.from(hashPin(pin, salt).split(':')[1]);
  const b = Buffer.from(hash ?? '');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
};
async function usedToday(agentId, day = cairoDay()) {
  const [row] = await AgentTransfer.aggregate([{ $match: { agent: new mongoose.Types.ObjectId(String(agentId)), day } }, { $group: { _id: null, coins: { $sum: '$coins' }, n: { $sum: 1 } } }]);
  return { coins: row?.coins ?? 0, count: row?.n ?? 0 };
}

// ---------- Ready-made ranks ----------
// Moving symbols made for Samar live in src/art and are served at /art. Each one is added once: a rank the
// team edits or deletes stays as the team left it.
export const DEFAULT_RANKS = [
  { key: 'merchant', nameAr: 'مارشنت', nameEn: 'Merchant', color: '#1BB5A3', transferCoins: true, dailyLimit: 100_000 },
  { key: 'agent', nameAr: 'وكيل شحن', nameEn: 'Top-up agent', color: '#FF9F2E', transferCoins: true, dailyLimit: 20_000 },
  { key: 'admin', nameAr: 'أدمن سمر', nameEn: 'Samar Admin', color: '#E8434F', transferCoins: false, dailyLimit: 0 },
  { key: 'supervisor', nameAr: 'مشرف عام', nameEn: 'Supervisor', color: '#2FBF6A', transferCoins: false, dailyLimit: 0 },
  { key: 'support', nameAr: 'الدعم الفني', nameEn: 'Support', color: '#3D8BFF', transferCoins: false, dailyLimit: 0 },
  { key: 'vip', nameAr: 'كبار الشخصيات', nameEn: 'VIP', color: '#9B5CFF', transferCoins: false, dailyLimit: 0 },
  { key: 'star', nameAr: 'نجم سمر', nameEn: 'Samar Star', color: '#F5C451', transferCoins: false, dailyLimit: 0 },
];
const art = (folder, name) => `${env.APP_BASE_URL.replace(/\/+$/, '')}/art/${folder}/${name}.json`;
export async function ensureRanks() {
  let added = 0;
  for (const [order, r] of DEFAULT_RANKS.entries()) {
    if (await Catalog.ranks.exists({ key: r.key })) continue;
    await Catalog.ranks.create({ ...r, animationUrl: art('ranks', r.key), imageUrl: '', active: true, order: order + 1 }).then(() => { added += 1; }, () => {});
  }
  for (const [order, place] of ['first', 'second', 'third', 'header'].entries()) {
    if (await Catalog['ranking-art'].exists({ place })) continue;
    await Catalog['ranking-art'].create({ place, animationUrl: art('top', place), active: true, order }).then(() => { added += 1; }, () => {});
  }
  added += await ensureVipSet();
  added += await ensureBubbles();
  return added;
}

/** VIP 1 to 5 in the store, six moving pieces each. */
export const VIP_SET = [
  { n: 1, ar: 'زمردي', en: 'Emerald', crest: 2_000, frame: 1_500, m: 1, rarity: 'rare', colors: ['#1FA88E', '#0A4A45'] },
  { n: 2, ar: 'ياقوت أزرق', en: 'Sapphire', crest: 4_000, frame: 3_000, m: 2, rarity: 'epic', colors: ['#2F7BEA', '#0E2C70'] },
  { n: 3, ar: 'ياقوت أحمر', en: 'Ruby', crest: 8_000, frame: 6_000, m: 4, rarity: 'epic', colors: ['#D93A4E', '#5E0B1C'] },
  { n: 4, ar: 'جمشت', en: 'Amethyst', crest: 15_000, frame: 12_000, m: 7, rarity: 'legendary', colors: ['#8E4FE8', '#33116E'] },
  { n: 5, ar: 'أسود ملكي', en: 'Royal onyx', crest: 30_000, frame: 25_000, m: 14, rarity: 'mythic', colors: ['#3A3A44', '#0B0B10'] },
];
/** Every piece of one tier: crest, frame, the mark by the name, chat bubble, room entrance, profile effect. */
export const vipPieces = (v) => [
  { nameAr: `رتبة VIP ${v.n} · ${v.ar}`, nameEn: `VIP ${v.n} crest · ${v.en}`, kind: 'rank_badge', price: v.crest, art: 'crest',
    descriptionAr: `شعار VIP ${v.n} متحرك بيظهر كبير في بروفايلك. البسه من مقتنياتك.`, descriptionEn: `A moving VIP ${v.n} crest, shown large on your profile.` },
  { nameAr: `إطار VIP ${v.n} · ${v.ar}`, nameEn: `VIP ${v.n} frame · ${v.en}`, kind: 'frame', price: v.frame, art: 'frame',
    descriptionAr: `إطار صورة متحرك بتاج وجناحين ولوحة VIP ${v.n}.`, descriptionEn: `A moving picture frame with a crown, wings and a VIP ${v.n} plate.` },
  { nameAr: `علامة VIP ${v.n} جنب الاسم`, nameEn: `VIP ${v.n} name mark · ${v.en}`, kind: 'name_pet', price: 600 * v.m, art: 'mini',
    descriptionAr: `درع صغير متحرك برقم ${v.n} بيظهر جنب اسمك في كل حتة.`, descriptionEn: `A small moving shield with ${v.n}, beside your name everywhere.` },
  { nameAr: `فقاعة شات VIP ${v.n}`, nameEn: `VIP ${v.n} chat bubble · ${v.en}`, kind: 'bubble', price: 1_000 * v.m, art: 'mini',
    render: { type: 'gradient', colors: v.colors, border: '#F3C75A' },
    descriptionAr: `رسايلك بلون ${v.ar} وحرف دهب، وعليها درع VIP ${v.n} متحرك.`, descriptionEn: `Your messages in ${v.en} with a gold edge and a moving VIP ${v.n} shield.` },
  { nameAr: `دخلة VIP ${v.n} للغرف`, nameEn: `VIP ${v.n} room entrance · ${v.en}`, kind: 'entrance', price: 2_500 * v.m, art: 'entrance',
    render: { display: 'large', seconds: 5 },
    descriptionAr: `لما تدخل غرفة تظهر لوحة VIP ${v.n} بجناحين وتاج للكل.`, descriptionEn: `Entering a room shows a VIP ${v.n} plate with wings and a crown to everyone.` },
  { nameAr: `ترحيب VIP ${v.n} في البروفايل`, nameEn: `VIP ${v.n} profile welcome · ${v.en}`, kind: 'profile_effect', price: 2_000 * v.m, art: 'effect',
    render: { effect: 'stars' },
    descriptionAr: `أي حد يفتح بروفايلك تنزل عليه نجوم دهب وأضواء ${v.ar}.`, descriptionEn: `Visitors to your profile get falling gold stars and ${v.en} lights.` },
];
async function ensureVipSet() {
  let added = 0;
  if (!await Catalog['store-categories'].exists({ key: 'vip' })) {
    await Catalog['store-categories'].create(RESOURCES['store-categories'].schema.parse({ key: 'vip', nameAr: 'رتب VIP', nameEn: 'VIP ranks', icon: '👑', order: -1 })).catch(() => {});
  }
  const Product = Catalog.products;
  for (const v of VIP_SET) {
    for (const [i, { art: piece, ...p }] of vipPieces(v).entries()) {
      if (await Product.exists({ nameEn: p.nameEn })) continue;
      const value = RESOURCES.products.schema.parse({ ...p, category: 'vip', rarity: v.rarity, featured: v.n === 1 && i < 2, order: v.n * 10 + i });
      await Product.create({ ...value, artUrl: art('vip', `vip${v.n}-${piece}`) }).then(() => { added += 1; }, () => {});
    }
  }
  return added;
}

// ---------- The «إدارة سمر» account ----------
let deskId = null;
export async function ensureDesk() {
  const found = await User.findOne({ botRole: 'desk' }).select('_id').lean();
  if (found) { deskId = found._id; return found._id; }
  const _id = new mongoose.Types.ObjectId();
  const username = await User.exists({ username: 'samar_admin' }) ? `samar_desk${crypto.randomInt(100, 999)}` : 'samar_admin';
  const displayName = 'إدارة سمر';
  await claimNames(_id, [[username, 'USERNAME_TAKEN'], [displayName, 'NAME_TAKEN']]).catch(() => {});
  await User.create({ _id, publicId: String(crypto.randomInt(100_000_000, 1_000_000_000)), username, displayName, nameKey: nameKey(displayName), verified: true, botRole: 'desk', bio: 'حساب إدارة سمر الرسمي', privacy: { messages: 'everyone' } });
  deskId = _id;
  return _id;
}
export const forgetDesk = () => { deskId = null; };

const digits = (t) => t.replace(/[٠-٩]/g, (d) => String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/[۰-۹]/g, (d) => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d)));
const fmt = (n) => Number(n).toLocaleString('en-US');
const timeOf = (d) => new Intl.DateTimeFormat('ar-EG', { timeZone: 'Africa/Cairo', dateStyle: 'medium', timeStyle: 'short' }).format(d);
const MENU = (rank, limit, used) => `أهلاً بيك في إدارة سمر 👋
رتبتك: ${rank.nameAr}
حدك اليومي: ${fmt(limit)} كوينز · اتحوّل النهارده: ${fmt(used)} · فاضل: ${fmt(Math.max(0, limit - used))}

للتحويل ابعت:
تحويل <العدد> @<اسم المستخدم> <كودك>
مثال: تحويل 500 @ahmed 1234

وكمان:
• «حدي» — اللي فاضل النهارده
• «تقرير» — تحويلات النهارده
🔒 رسالتك اللي فيها الكود بتتمسح لوحدها بعد التحويل.`;

/** Returns the answer to send, or null. Exported for the tests. */
export async function deskAnswer(user, text, message, conv) {
  const t = digits(String(text ?? '')).trim();
  const agent = await User.findById(user._id).select('+transferPinHash rank').lean();
  const rank = agent?.rank ? await Catalog.ranks.findOne({ _id: agent.rank, archived: false, active: true }).lean() : null;
  if (!rank?.transferCoins || !rank.dailyLimit) return 'الشات ده لحسابات الإدارة والوكلاء بس. لو محتاج مساعدة كلّم خدمة العملاء أو ابعت help للبوت 🤍';
  const today = await usedToday(user._id);
  const m = t.match(/^(?:تحويل|حول|حوّل|send|transfer)\s+(\d{1,9})\s+@?([A-Za-z0-9_.]{2,40})\s+(\d{4,8})$/i);
  if (!m) {
    if (/^(حدي|حدى|رصيدي|رصيدى|limit)$/i.test(t)) return `حدك اليومي ${fmt(rank.dailyLimit)} كوينز\nاتحوّل النهارده ${fmt(today.coins)} في ${today.count} تحويل\nفاضل ${fmt(Math.max(0, rank.dailyLimit - today.coins))} كوينز`;
    if (/^(تقرير|report)$/i.test(t)) {
      const rows = await AgentTransfer.find({ agent: user._id, day: cairoDay() }).sort({ createdAt: -1 }).limit(15).lean();
      if (!rows.length) return 'مفيش تحويلات النهارده لسه.';
      const people = new Map((await User.find({ _id: { $in: rows.map((r) => r.receiver) } }).select('username').lean()).map((u) => [String(u._id), u.username]));
      return `تحويلات النهارده (${today.count}) — الإجمالي ${fmt(today.coins)} كوينز\n${rows.map((r) => `• ${fmt(r.coins)} ← @${people.get(String(r.receiver)) ?? '؟'} · ${timeOf(r.createdAt)}`).join('\n')}`;
    }
    return MENU(rank, rank.dailyLimit, today.coins);
  }
  // The message carries the code, so it goes away whatever the answer.
  await deleteMessages(user, String(conv._id), [String(message._id)], 'everyone').catch(() => {});
  const [, amountText, name, pin] = m;
  const coins = Number(amountText);
  // Wrong codes lock the account for an hour after five tries.
  const tries = `deskpin:${user._id}`;
  if (Number(await redis.get(tries) ?? 0) >= 5) return '⛔ اتقفل التحويل ساعة بسبب كود غلط أكتر من مرة. كلّم الإدارة لو محتاج.';
  if (!samePin(pin, agent.transferPinHash)) {
    const n = await redis.incr(tries);
    if (n === 1) await redis.expire(tries, 3600);
    return `❌ الكود غلط (${n} من 5).`;
  }
  await redis.del(tries);
  if (coins < 1) return 'العدد لازم يكون أكبر من صفر.';
  const left = rank.dailyLimit - today.coins;
  if (coins > left) return `❌ مينفعش: فاضلك النهارده ${fmt(Math.max(0, left))} كوينز بس من حدك ${fmt(rank.dailyLimit)}.`;
  const receiver = await User.findOne({ $or: [{ username: name.toLowerCase() }, { publicId: name }], status: 'active', botRole: null }).lean();
  if (!receiver) return `❌ مفيش حساب باسم @${name}.`;
  if (sameId(receiver._id, user._id)) return '❌ مينفعش تحوّل لنفسك.';
  await ensureWallet(receiver._id);
  const key = `agent:${message._id}`;
  const ref = crypto.randomBytes(5).toString('hex').toUpperCase();
  const fresh = await once(key, () => false, async (session) => {
    await credit(session, { user: receiver._id, purchased: coins, type: 'charge', key, from: `platform:agent:${user._id}`, ref, note: `تحويل وكيل @${user.username}` });
    await AgentTransfer.create([{ agent: user._id, receiver: receiver._id, rank: rank._id, rankName: rank.nameAr, coins, day: cairoDay(), key, ref }], { session });
    return true;
  });
  if (!fresh) return null;
  await notify({ user: receiver._id, kind: 'coins', data: { event: 'coins_added', coins, route: '/wallet' } });
  await pushWallet(receiver._id);
  const after = await Wallet.findOne({ user: receiver._id }).lean();
  return `✅ تم التحويل
━━━━━━━━━━━━
المبلغ: ${fmt(coins)} كوينز
إلى: ${receiver.displayName} (@${receiver.username})
رقم الحساب: ${receiver.publicId}
رقم العملية: ${ref}
الوقت: ${timeOf(new Date())}
━━━━━━━━━━━━
اتحوّل النهارده: ${fmt(today.coins + coins)} من ${fmt(rank.dailyLimit)}
فاضل: ${fmt(left - coins)} كوينز
رصيد المستلم الحالي: ${fmt((after?.purchased ?? 0) + (after?.promo ?? 0))}`;
}

afterMessage.push(async ({ user, peerId, conv, message }) => {
  if (message.type !== 'text' || !deskId || !sameId(peerId, deskId)) return;
  const answer = await deskAnswer(user, message.text, message, conv).catch((err) => { logger.error({ err }, 'desk answer failed'); return 'حصلت مشكلة، جرّب تاني.'; });
  if (answer) await answerAs(peerId, conv, answer, `desk-${message._id}`);
});

// ---------- Public ----------
const api = createApi('Ranks', '/api/v1/ranks');
export default api;
const ArtView = z.object({ place: z.string(), animationUrl: z.string() });
api.route({
  method: 'get', path: '/top-art', summary: 'The moving art of the leaderboard page: first, second, third and the header', response: z.object({ items: z.array(ArtView) }),
  handler: async () => ({ items: (await Catalog['ranking-art'].find({ archived: false, active: true }).sort({ order: 1 }).lean()).map((a) => ({ place: a.place, animationUrl: a.animationUrl ?? '' })) }),
});
api.route({
  method: 'get', path: '/agents/top', summary: 'Agents by coins transferred', query: z.object({ days: z.coerce.number().int().min(1).max(90).default(30) }),
  response: z.object({ items: z.array(z.object({ user: UserCard, total: z.number(), count: z.number() })) }),
  handler: async ({ query }) => {
    const rows = await AgentTransfer.aggregate([{ $match: { createdAt: { $gte: new Date(Date.now() - query.days * 864e5) } } }, { $group: { _id: '$agent', coins: { $sum: '$coins' }, count: { $sum: 1 } } }, { $sort: { coins: -1 } }, { $limit: 50 }]);
    const cards = await publicCards(rows.map((r) => r._id));
    return { items: rows.filter((r) => cards.has(String(r._id))).map((r) => ({ user: cards.get(String(r._id)), total: r.coins, count: r.count })) };
  },
});

// ---------- Dashboard ----------
const admin = createApi('Admin ranks', '/api/v1/admin/ranks');
export { admin as adminRanks };
admin.route({
  method: 'put', path: '/users/:userId', auth: 'admin', permission: 'wallet.adjust', summary: 'Give a rank (or null to take it away), and the transfer code', limit: [60, 60],
  params: z.object({ userId: id }),
  body: z.object({ rankId: id.nullable(), pin: z.string().regex(/^\d{4,8}$/).optional().describe('the code the agent types; leave it out to keep the old one') }),
  response: z.object({ rank: RankView.nullable(), hasPin: z.boolean() }),
  handler: async (ctx) => {
    const { params, body } = ctx;
    const user = await User.findById(params.userId).select('+transferPinHash').lean();
    if (!user || user.botRole) throw new AppError('USER_NOT_FOUND');
    const rank = body.rankId ? await Catalog.ranks.findOne({ _id: body.rankId, archived: false }).lean() : null;
    if (body.rankId && !rank) throw new AppError('NOT_FOUND');
    const set = { rank: rank?._id ?? null, ...(body.pin && { transferPinHash: hashPin(body.pin) }), ...(!rank && { transferPinHash: null }) };
    await User.updateOne({ _id: user._id }, set);
    if (body.pin) await redis.del(`deskpin:${user._id}`);
    await audit(ctx, 'user.rank', { targetType: 'user', targetId: String(user._id), after: { rank: rank?.key ?? null, pinChanged: Boolean(body.pin) } });
    if (rank) await notify({ user: user._id, kind: 'badge', data: { event: 'rank_given', name: rank.nameAr, route: `/users/${user._id}` } }).catch(() => {});
    return { rank: toRank(rank) ?? null, hasPin: Boolean(body.pin ? true : rank && user.transferPinHash) };
  },
});
admin.route({
  method: 'get', path: '/users/:userId', auth: 'admin', permission: 'users.read', summary: 'A user\'s rank', params: z.object({ userId: id }),
  response: z.object({ rank: RankView.nullable(), hasPin: z.boolean(), today: z.object({ coins: z.number(), count: z.number() }) }),
  handler: async ({ params }) => {
    const user = await User.findById(params.userId).select('+transferPinHash rank').lean();
    if (!user) throw new AppError('USER_NOT_FOUND');
    return { rank: await rankOf(user._id), hasPin: Boolean(user.transferPinHash), today: await usedToday(user._id) };
  },
});
const TransferView = z.object({ id: z.string(), coins: z.number(), rankName: z.string(), ref: z.string(), createdAt: z.string(), agent: z.object({ id: z.string(), username: z.string(), displayName: z.string() }).nullable(), receiver: z.object({ id: z.string(), username: z.string(), displayName: z.string() }).nullable() });
admin.route({
  method: 'get', path: '/transfers', auth: 'admin', permission: 'wallet.read', summary: 'Agent transfers, newest first, with totals',
  query: z.object({ agent: z.string().trim().max(40).optional(), days: z.coerce.number().int().min(1).max(365).default(7), limit: z.coerce.number().int().min(1).max(200).default(100) }),
  response: z.object({ items: z.array(TransferView), total: z.object({ coins: z.number(), count: z.number() }), agents: z.array(z.object({ id: z.string(), username: z.string(), coins: z.number(), count: z.number() })) }),
  handler: async ({ query }) => {
    const match = { createdAt: { $gte: new Date(Date.now() - query.days * 864e5) } };
    if (query.agent) {
      const a = await User.findOne({ $or: [{ username: query.agent.replace(/^@/, '').toLowerCase() }, { publicId: query.agent }] }).select('_id').lean();
      match.agent = a?._id ?? new mongoose.Types.ObjectId();
    }
    const [rows, sum, by] = await Promise.all([
      AgentTransfer.find(match).sort({ createdAt: -1 }).limit(query.limit).lean(),
      AgentTransfer.aggregate([{ $match: match }, { $group: { _id: null, coins: { $sum: '$coins' }, count: { $sum: 1 } } }]),
      AgentTransfer.aggregate([{ $match: match }, { $group: { _id: '$agent', coins: { $sum: '$coins' }, count: { $sum: 1 } } }, { $sort: { coins: -1 } }, { $limit: 50 }]),
    ]);
    const ids = [...rows.flatMap((r) => [r.agent, r.receiver]), ...by.map((b) => b._id)];
    const people = new Map((await User.find({ _id: { $in: ids } }).select('username displayName').lean()).map((u) => [String(u._id), { id: String(u._id), username: u.username, displayName: u.displayName }]));
    return {
      items: rows.map((r) => ({ id: String(r._id), coins: r.coins, rankName: r.rankName ?? '', ref: r.ref ?? '', createdAt: r.createdAt.toISOString(), agent: people.get(String(r.agent)) ?? null, receiver: people.get(String(r.receiver)) ?? null })),
      total: { coins: sum[0]?.coins ?? 0, count: sum[0]?.count ?? 0 },
      agents: by.map((b) => ({ id: String(b._id), username: people.get(String(b._id))?.username ?? '', coins: b.coins, count: b.count })),
    };
  },
});

/** Chat bubbles that are drawn in the app (a shape and a moving pattern), not a single color. */
export const FANCY_BUBBLES = [
  { ar: 'سحابة وردي', en: 'Pink cloud', price: 800, rarity: 'rare', render: { shape: 'cloud', colors: ['#C2457E', '#7A2FB8'], pattern: 'bubbles' } },
  { ar: 'تذكرة دهب', en: 'Golden ticket', price: 1_200, rarity: 'epic', render: { shape: 'ticket', colors: ['#5A3A0C', '#2E1E06'], border: '#F3C75A', pattern: 'shine' } },
  { ar: 'ورقة زمرد', en: 'Emerald leaf', price: 900, rarity: 'rare', render: { shape: 'leaf', colors: ['#0E8C78', '#0A3F4A'], border: '#7FF0D8', pattern: 'shine' } },
  { ar: 'نيون', en: 'Neon', price: 1_500, rarity: 'epic', render: { shape: 'pill', colors: ['#12002E', '#2B0A57'], border: '#00E5FF', neon: true, pattern: 'stars', accent: '#9CF6FF' } },
  { ar: 'حلاوة', en: 'Candy', price: 700, rarity: 'uncommon', render: { shape: 'tail', colors: ['#D83A5E', '#C2602E'], pattern: 'stripes' } },
  { ar: 'مجرة', en: 'Galaxy', price: 1_800, rarity: 'legendary', render: { shape: 'tail', colors: ['#0B1033', '#3B1C7A'], border: '#8E7BFF', pattern: 'stars' } },
  { ar: 'قلوب', en: 'Hearts', price: 1_000, rarity: 'epic', render: { shape: 'cloud', colors: ['#B3264E', '#6E0F33'], pattern: 'hearts', accent: '#FFC2D4' } },
  { ar: 'ملكي', en: 'Royal', price: 2_500, rarity: 'legendary', render: { shape: 'royal', colors: ['#4A0E18', '#1F0509'], border: '#F3C75A', pattern: 'shine' } },
  { ar: 'موج البحر', en: 'Sea waves', price: 900, rarity: 'rare', render: { shape: 'pill', colors: ['#0369A1', '#0C4A6E'], pattern: 'waves', accent: '#BAE6FD' } },
  { ar: 'زجاج ليلي', en: 'Night glass', price: 600, rarity: 'uncommon', render: { shape: 'leaf', colors: ['#334155', '#0F172A'], border: '#94A3B8', pattern: 'shine' } },
];
async function ensureBubbles() {
  let added = 0;
  for (const [i, b] of FANCY_BUBBLES.entries()) {
    const nameEn = `${b.en} bubble`;
    if (await Catalog.products.exists({ nameEn })) continue;
    const value = RESOURCES.products.schema.parse({
      nameAr: `فقاعة ${b.ar}`, nameEn, kind: 'bubble', category: 'chat', price: b.price, rarity: b.rarity, render: b.render, order: 100 + i,
      descriptionAr: 'فقاعة رسايل مرسومة بشكل خاص وفيها حركة خفيفة. رسايلك بتظهر بيها في الخاص والغرف والمجموعات.',
      descriptionEn: 'A drawn chat bubble with a gentle moving pattern, for your messages everywhere.',
    });
    await Catalog.products.create(value).then(() => { added += 1; }, () => {});
  }
  return added;
}
