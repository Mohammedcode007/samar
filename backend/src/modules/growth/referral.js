import crypto from 'node:crypto';
import { createReadStream } from 'node:fs';
import { stat } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Router } from 'express';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError, langOf } from '../../config/errors.js';
import { env } from '../../config/env.js';
import { isDuplicate, logger } from '../../lib/infra.js';
import { getSettings } from '../settings/settings.js';
import { audit } from '../admin/admin.service.js';
import { Session } from '../auth/auth.models.js';
import { UserStat } from '../engagement/appearance.js';
import { onProgress } from '../engagement/engagement.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { Claim, reward } from './growth.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const Link = mongoose.model('ReferralLink', new Schema({ user: { type: oid, required: true, unique: true }, code: { type: String, required: true, unique: true }, visits: { type: Number, default: 0 }, downloads: { type: Number, default: 0 } }, { timestamps: true, collection: 'referral_links' }));
/** Kept for two days, to recognise someone who just came from a link. */
const clickSchema = new Schema({ code: String, ip: String, at: { type: Date, default: Date.now, expires: 2 * 86400 } }, { collection: 'referral_clicks' });
clickSchema.index({ ip: 1, at: -1 });
const Click = mongoose.model('ReferralClick', clickSchema);
const schema = new Schema({
  inviter: { type: oid, required: true }, friend: { type: oid, required: true, unique: true }, ip: String,
  status: { type: String, enum: ['joined', 'active', 'review', 'rejected'], default: 'joined' }, why: { type: String, default: null }, coins: { type: Number, default: 0 },
}, { timestamps: true, collection: 'referrals' });
schema.index({ inviter: 1, _id: -1 }); schema.index({ status: 1, _id: -1 });
export const Referral = mongoose.model('Referral', schema);

const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // nothing that looks like something else
const clean = (c) => String(c).toUpperCase().replace(/[^A-Z0-9]/g, '');
async function linkOf(user) {
  for (;;) {
    const known = await Link.findOne({ user }).lean();
    if (known) return known;
    try { await Link.create({ user, code: Array.from(crypto.randomBytes(7), (b) => ALPHABET[b % ALPHABET.length]).join('') }); } catch (err) { if (!isDuplicate(err)) throw err; }
  }
}
const urlOf = (code, site) => `${(site || env.APP_BASE_URL).replace(/\/+$/, '')}/i/${code}`;

/** The link behind a code, or an error that the sign-up screen can show. */
export async function findLink(code) {
  const { referral } = await getSettings();
  const link = referral.enabled && await Link.findOne({ code: clean(code) }).lean();
  if (!link || !await User.exists({ _id: link.user, status: 'active' })) throw new AppError('INVITE_CODE');
  return link;
}
async function pay(r, step, coins) {
  if (!coins || !await reward(r.inviter, `referral:${step}:${r.friend}`, { coins, type: 'referral', note: 'referral' })) return;
  await Referral.updateOne({ _id: r._id }, { $inc: { coins } });
  await notify({ user: r.inviter, kind: 'growth', actor: r.friend, data: { event: `referral_${step}`, coins, route: '/invite' } });
}
/** A new account came from a link. It never fails the sign-up. */
export async function joinedWith(link, friend, ip) {
  try {
    const { referral } = await getSettings();
    const day = new Date(Date.now() - 864e5);
    const [near, many] = await Promise.all([referral.reviewSameNetwork && Session.exists({ user: link.user, ip }), Referral.countDocuments({ inviter: link.user, createdAt: { $gt: day } })]);
    const why = near ? 'same_network' : many >= referral.maxPerDay ? 'too_many' : null;
    const r = (await Referral.create({ inviter: link.user, friend: friend._id, ip, status: why ? 'review' : 'joined', why })).toObject();
    if (referral.coinsForFriend && !why) await reward(friend._id, 'referral:welcome', { coins: referral.coinsForFriend, type: 'referral', note: 'referral' });
    if (!why) await pay(r, 'joined', referral.coinsOnSignup);
  } catch (err) { if (!isDuplicate(err)) logger.error({ err }, 'an invitation was not counted'); }
}
/** The friend really uses the app now. */
async function check(user) {
  const r = await Referral.findOne({ friend: user, status: 'joined' }).lean();
  if (!r) return;
  const { referral } = await getSettings();
  const c = (await UserStat.findOne({ user }).lean())?.c ?? {};
  if ((c.daysOpen ?? 0) < referral.activeDays || (c.messages ?? 0) + (c.roomMessages ?? 0) < referral.activeMessages) return;
  if ((await Referral.updateOne({ _id: r._id, status: 'joined' }, { status: 'active' })).modifiedCount) await pay(r, 'active', referral.coinsWhenActive);
}
onProgress.push(({ user, metric }) => (['daysOpen', 'messages', 'roomMessages'].includes(metric) ? check(user) : null));

// ---------- For the app ----------
const api = createApi('Invitations', '/api/v1/invite');
export default api;
const Row = z.object({ user: UserCard.nullable(), status: z.string(), coins: z.number(), createdAt: z.string() });
api.route({
  method: 'get', path: '/', summary: 'My link and what it brought', response: z.object({ enabled: z.boolean(), code: z.string(), url: z.string(), shareAr: z.string(), shareEn: z.string(), visits: z.number(), downloads: z.number(), joined: z.number(), active: z.number(), earned: z.number(), coinsOnSignup: z.number(), coinsWhenActive: z.number(), coinsForFriend: z.number(), activeDays: z.number(), activeMessages: z.number() }),
  handler: async ({ user }) => {
    const [{ referral: r }, link, rows] = await Promise.all([getSettings(), linkOf(user._id), Referral.aggregate([{ $match: { inviter: user._id } }, { $group: { _id: null, joined: { $sum: 1 }, active: { $sum: { $cond: [{ $eq: ['$status', 'active'] }, 1, 0] } }, earned: { $sum: '$coins' } } }])]);
    const t = rows[0] ?? { joined: 0, active: 0, earned: 0 };
    return { enabled: r.enabled, code: link.code, url: urlOf(link.code, r.siteUrl), shareAr: r.shareAr, shareEn: r.shareEn, visits: link.visits, downloads: link.downloads, joined: t.joined, active: t.active, earned: t.earned, coinsOnSignup: r.coinsOnSignup, coinsWhenActive: r.coinsWhenActive, coinsForFriend: r.coinsForFriend, activeDays: r.activeDays, activeMessages: r.activeMessages };
  },
});
api.route({
  method: 'get', path: '/friends', summary: 'People who came with my link', query: pageQuery(), response: page(Row),
  handler: async ({ user, query }) => {
    const p = paginate(await Referral.find({ inviter: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id');
    const cards = await cardMap(user._id, p.items.map((r) => r.friend));
    return { nextCursor: p.nextCursor, items: p.items.map((r) => ({ user: cards.get(String(r.friend)) ?? null, status: r.status, coins: r.coins, createdAt: r.createdAt })) };
  },
});
api.route({
  method: 'get', path: '/guess', auth: 'public', limit: [60, 60], summary: 'The link this phone came from, if it just opened one', description: 'For the sign-up screen: the person sees the code and can remove it.', response: z.object({ code: z.string(), name: z.string() }).nullable(),
  handler: async ({ ip }) => {
    const click = await Click.findOne({ ip, at: { $gt: new Date(Date.now() - 6 * 36e5) } }).sort({ at: -1 }).lean();
    const link = click && await Link.findOne({ code: click.code }).lean();
    const owner = link && (await getSettings()).referral.enabled && await User.findOne({ _id: link.user, status: 'active' }).select('displayName').lean();
    return owner ? { code: link.code, name: owner.displayName } : null;
  },
});

// ---------- The public page ----------
const APK = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../downloads/samar.apk');
const apk = () => stat(APK).catch(() => null);
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const SAY = {
  ar: { dir: 'rtl', invites: 'يدعوك إلى', about: 'غرف ومحادثات وألعاب جماعية وهدايا', android: 'تحميل لأندرويد', ios: 'تحميل لآيفون', code: 'رمز الدعوة', how: 'اكتب هذا الرمز عند إنشاء الحساب حتى تصلكما المكافأة.', none: 'رابط التحميل سيُضاف قريبًا.', bad: 'هذا الرابط لم يعد يعمل.' },
  en: { dir: 'ltr', invites: 'invites you to', about: 'Rooms, chats, group games and gifts', android: 'Download for Android', ios: 'Download for iPhone', code: 'Invitation code', how: 'Type this code when you create your account, so you both get the reward.', none: 'The download link will be added soon.', bad: 'This link does not work any more.' },
};
const html = (lang, title, body) => `<!doctype html><html lang="${lang}" dir="${SAY[lang].dir}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>${esc(title)}</title><style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:radial-gradient(circle at 50% 0,#27304f,#0c101c 70%);color:#f3ead8;font:17px/1.7 system-ui,"Segoe UI",Tahoma,sans-serif}
main{width:min(22rem,calc(100% - 2rem));box-sizing:border-box;text-align:center;padding:2rem 1.5rem;background:#161b2c;border:1px solid #3b3a45;border-radius:22px}
.moon{width:64px;height:64px;margin:0 auto 1rem;border-radius:20px;background:#e6c274;display:grid;place-items:center;font-size:32px}h1{font-size:1.35rem;margin:0}p{color:#aeb4c6;margin:.4rem 0 1.2rem}
a{display:block;margin:.6rem 0;padding:.8rem;border-radius:14px;background:#e6c274;color:#1d1a10;font-weight:700;text-decoration:none}a+a{background:#262d45;color:#f3ead8}
.code{font:700 1.7rem/1.4 ui-monospace,monospace;letter-spacing:.18em;color:#e6c274;user-select:all}small{color:#aeb4c6}</style></head><body><main>${body}</main></body></html>`;
export const publicPages = Router();
publicPages.get('/i/:code', async (req, res) => {
  const lang = langOf(req.get('accept-language'));
  const say = SAY[lang];
  const { referral, app } = await getSettings();
  const name = lang === 'en' ? app.nameEn : app.nameAr;
  const link = referral.enabled ? await Link.findOne({ code: clean(req.params.code).slice(0, 20) }).lean() : null;
  const owner = link && await User.findOne({ _id: link.user, status: 'active' }).select('displayName').lean();
  if (!owner) return res.status(404).send(html(lang, name, `<div class="moon">☾</div><h1>${esc(say.bad)}</h1>`));
  if (!await Click.exists({ code: link.code, ip: req.ip })) await Link.updateOne({ _id: link._id }, { $inc: { visits: 1 } });
  await Click.create({ code: link.code, ip: req.ip });
  const android = referral.androidUrl || await apk();
  const buttons = [android && `<a href="/i/${link.code}/android">${esc(say.android)}</a>`, referral.iosUrl && `<a href="/i/${link.code}/ios">${esc(say.ios)}</a>`].filter(Boolean).join('') || `<p>${esc(say.none)}</p>`;
  return res.send(html(lang, name, `<div class="moon">☾</div><h1><bdi>${esc(owner.displayName)}</bdi> ${esc(say.invites)} ${esc(name)}</h1><p>${esc(say.about)}</p>${buttons}<p style="margin-bottom:0">${esc(say.code)}</p><div class="code" dir="ltr">${link.code}</div><small>${esc(say.how)}</small>`));
});
publicPages.get('/i/:code/:system', async (req, res, next) => {
  const { referral } = await getSettings();
  const link = await Link.findOneAndUpdate({ code: clean(req.params.code).slice(0, 20) }, { $inc: { downloads: 1 } }).lean();
  const to = { android: referral.androidUrl || (await apk() ? '/download/samar.apk' : ''), ios: referral.iosUrl }[req.params.system];
  if (!link || !to) return next();
  return res.redirect(302, to);
});
publicPages.get('/download/samar.apk', async (_req, res, next) => {
  const file = await apk();
  if (!file) return next();
  res.set({ 'Content-Type': 'application/vnd.android.package-archive', 'Content-Length': file.size, 'Content-Disposition': 'attachment; filename="samar.apk"' });
  return createReadStream(APK).on('error', next).pipe(res);
});

// ---------- For the team ----------
const admin = createApi('Admin invitations', '/api/v1/admin/referrals');
export { admin as adminReferrals };
const Who = z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable();
const AdminRow = z.object({ id: z.string(), inviter: Who, friend: Who, status: z.string(), why: z.string().nullable(), coins: z.number(), ip: z.string().nullable(), createdAt: z.string() });
admin.route({
  method: 'get', path: '/', auth: 'admin', permission: 'wallet.read', summary: 'Invitations', query: pageQuery(100).extend({ status: z.enum(['joined', 'active', 'review', 'rejected']).optional(), userId: id.optional() }), response: page(AdminRow).extend({ totals: z.object({ visits: z.number(), downloads: z.number(), joined: z.number(), active: z.number(), review: z.number(), coins: z.number() }), apk: z.boolean() }),
  handler: async ({ query }) => {
    const p = paginate(await Referral.find({ ...(query.status && { status: query.status }), ...(query.userId && { inviter: query.userId }), ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id');
    const [users, links, sums] = await Promise.all([User.find({ _id: { $in: p.items.flatMap((r) => [r.inviter, r.friend]) } }).select('displayName publicId').lean(), Link.aggregate([{ $group: { _id: null, visits: { $sum: '$visits' }, downloads: { $sum: '$downloads' } } }]), Referral.aggregate([{ $group: { _id: '$status', n: { $sum: 1 }, coins: { $sum: '$coins' } } }])]);
    const who = new Map(users.map((u) => [String(u._id), { id: u._id, displayName: u.displayName, publicId: u.publicId }]));
    const n = (s) => sums.find((x) => x._id === s)?.n ?? 0;
    return { nextCursor: p.nextCursor, items: p.items.map((r) => ({ id: r._id, inviter: who.get(String(r.inviter)) ?? null, friend: who.get(String(r.friend)) ?? null, status: r.status, why: r.why, coins: r.coins, ip: r.ip ?? null, createdAt: r.createdAt })), totals: { visits: links[0]?.visits ?? 0, downloads: links[0]?.downloads ?? 0, joined: sums.reduce((a, x) => a + x.n, 0), active: n('active'), review: n('review'), coins: sums.reduce((a, x) => a + x.coins, 0) }, apk: Boolean(await apk()) };
  },
});
admin.route({
  method: 'post', path: '/:id', auth: 'admin', permission: 'wallet.adjust', summary: 'Accept or refuse an invitation that waits for review', params: z.object({ id }), body: z.object({ accept: z.boolean(), reason: z.string().trim().min(3).max(300) }), response: z.object({ status: z.string() }),
  handler: async (ctx) => {
    const { referral } = await getSettings();
    const r = await Referral.findOneAndUpdate({ _id: ctx.params.id, status: { $in: ctx.body.accept ? ['review', 'rejected'] : ['review', 'joined'] } }, { status: ctx.body.accept ? 'joined' : 'rejected' }, { returnDocument: 'after' }).lean();
    if (!r) throw new AppError('CONFLICT');
    await audit(ctx, ctx.body.accept ? 'referral.accept' : 'referral.reject', { targetType: 'user', targetId: String(r.inviter), reason: ctx.body.reason, after: { friend: String(r.friend) } });
    if (ctx.body.accept) {
      if (referral.coinsForFriend && !await Claim.exists({ user: r.friend, key: 'referral:welcome' })) await reward(r.friend, 'referral:welcome', { coins: referral.coinsForFriend, type: 'referral', note: 'referral' });
      await pay(r, 'joined', referral.coinsOnSignup);
      await check(r.friend);
    }
    return { status: (await Referral.findById(r._id).lean()).status };
  },
});
