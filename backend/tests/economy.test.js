import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { Catalog, englishOnly, stylize } from '../src/modules/catalog/catalog.js';
import { Ledger, Wallet, reconcile } from '../src/modules/economy/wallet.js';
import { Payment, accountToken, providers, syncGoogleRefunds } from '../src/modules/economy/payments.js';
import { Inventory, expireItems } from '../src/modules/economy/store.js';
import { renewSubscriptions } from '../src/modules/economy/subscriptions.js';
import { Subscription } from '../src/modules/engagement/appearance.js';
import { GiftTransaction } from '../src/modules/economy/gifts.js';
import { call, newAdmin, newUser, openChat, reset, start, stop, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let u; let admin;
beforeEach(async () => { await reset(); await seedCatalog(); admin = await newAdmin(); u = await newUser('شاري'); });
const key = () => crypto.randomUUID();
const give = (who, amount) => admin.as('post', '/admin/wallet/adjust', { userId: who.id, amount, reason: 'اختبار', idempotencyKey: key() });
const balance = async (who) => (await who.as('get', '/wallet')).data;
const product = (en) => Catalog.products.findOne({ nameEn: en }).lean();
const buy = async (who, en, k = key()) => who.as('post', `/store/products/${(await product(en))._id}/purchase`, { idempotencyKey: k });
/** Every test ends with the books balanced. */
const audited = async () => {
  expect(await reconcile()).toEqual([]);
  for (const e of await Ledger.find().lean()) expect(e.lines.reduce((n, l) => n + l.amount, 0)).toBe(0);
  expect(await Wallet.countDocuments({ promo: { $lt: 0 } })).toBe(0);
};

describe('wallet', () => {
  it('a grant is applied once per key, and deductions cannot go below zero', async () => {
    const body = { userId: u.id, amount: 100, reason: 'هدية', idempotencyKey: key() };
    await Promise.all([admin.as('post', '/admin/wallet/adjust', body), admin.as('post', '/admin/wallet/adjust', body), admin.as('post', '/admin/wallet/adjust', body)]);
    expect((await balance(u)).balance).toBe(100);
    expect((await give(u, -101)).error.code).toBe('INSUFFICIENT_COINS');
    expect((await give(u, -40)).data.balance).toBe(60);
    await audited();
  });
  it('twenty purchases at the same moment never overspend', async () => {
    await give(u, 100);
    const cheap = await Catalog.products.create({ nameAr: 'x', nameEn: 'x', category: 'chat', kind: 'reaction_pack', price: 30, ownership: 'consumable', limitPerUser: 0, stock: null, active: true });
    const res = await Promise.all(Array.from({ length: 20 }, () => u.as('post', `/store/products/${cheap._id}/purchase`, { idempotencyKey: key() })));
    expect(new Set(res.map((r) => r.error?.code))).toEqual(new Set([undefined, 'INSUFFICIENT_COINS']));
    expect(res.filter((r) => r.status === 200)).toHaveLength(3);
    expect(new Set(res.filter((r) => r.status !== 200).map((r) => r.error.code))).toEqual(new Set(['INSUFFICIENT_COINS']));
    expect((await balance(u)).balance).toBe(10);
    expect((await Inventory.findOne({ product: cheap._id })).quantity).toBe(3);
    await audited();
  });
  it('a frozen wallet cannot spend, and the ledger cannot be edited', async () => {
    await give(u, 1000);
    await admin.as('post', '/admin/wallet/freeze', { userId: u.id, frozen: true, reason: 'مراجعة' });
    expect((await buy(u, 'Moon status')).error.code).toBe('WALLET_FROZEN');
    await expect(Ledger.updateOne({}, { amount: 5 })).rejects.toThrow('append-only');
    await expect(Ledger.deleteMany({})).rejects.toThrow('append-only');
  });
  it('welcome coins follow the setting', async () => {
    await updateSettings({ economy: { signupCoins: 75 } });
    expect(await balance(await newUser('جديد'))).toMatchObject({ balance: 75, promo: 75 });
    await audited();
  });
  it('people cannot adjust their own balance by any endpoint', async () => {
    expect((await u.as('post', '/admin/wallet/adjust', { userId: u.id, amount: 5, reason: 'xxx', idempotencyKey: key() })).status).toBe(403);
    expect((await u.as('patch', '/users/me', { purchased: 99 })).status).toBe(400);
  });
});

describe('store', () => {
  it('a repeated tap charges once; a second purchase of a permanent item is refused without charge', async () => {
    await give(u, 1000);
    const k = key();
    const twice = await Promise.all([buy(u, 'Gold frame', k), buy(u, 'Gold frame', k)]);
    expect(twice.map((r) => r.status)).toEqual([200, 200]);
    expect((await balance(u)).balance).toBe(700);
    expect((await buy(u, 'Gold frame')).error.code).toBe('ALREADY_OWNED');
    expect((await balance(u)).balance).toBe(700);
    await audited();
  });
  it('the last piece in stock and the personal limit hold under parallel taps', async () => {
    const v = await newUser('تاني'); await give(u, 1000); await give(v, 1000);
    const base = { nameAr: 'x', nameEn: 'x', category: 'chat', kind: 'reaction_pack', price: 10, ownership: 'consumable', active: true };
    const rare = await Catalog.products.create({ ...base, stock: 1, limitPerUser: 0 });
    const one = await Catalog.products.create({ ...base, stock: null, limitPerUser: 2 });
    const r1 = await Promise.all([u, v, u, v].map((w) => w.as('post', `/store/products/${rare._id}/purchase`, { idempotencyKey: key() })));
    expect(r1.filter((r) => r.status === 200)).toHaveLength(1);
    const r2 = await Promise.all(Array.from({ length: 6 }, () => u.as('post', `/store/products/${one._id}/purchase`, { idempotencyKey: key() })));
    expect(r2.filter((r) => r.status === 200)).toHaveLength(2);
    await audited();
  });
  it('sale prices and hidden, ended or VIP products follow the server, not the phone', async () => {
    await give(u, 10000);
    const p = await product('Gold frame');
    await admin.as('patch', `/admin/catalog/products/${p._id}`, { salePrice: 100 });
    expect((await u.as('get', `/store/products/${p._id}`)).data).toMatchObject({ finalPrice: 100, onSale: true });
    await buy(u, 'Gold frame');
    expect((await balance(u)).balance).toBe(9900);
    expect((await buy(u, 'VIP frame')).error.code).toBe('NOT_AVAILABLE');
    await admin.as('patch', `/admin/catalog/products/${(await product('Night cover'))._id}`, { endsAt: new Date(Date.now() - 1000).toISOString() });
    expect((await buy(u, 'Night cover')).error.code).toBe('NOT_AVAILABLE');
    expect((await buy(u, 'Sea background')).status).toBe(200);
  });
  it('wearing needs ownership, shows on the card, and ends with the item', async () => {
    await give(u, 5000);
    const { data: item } = await buy(u, 'Gold frame');
    const v = await newUser('تاني');
    expect((await v.as('put', `/store/inventory/${item.id}/equip`, {})).error.code).toBe('NOT_OWNED');
    await u.as('put', `/store/inventory/${item.id}/equip`, {});
    expect((await v.as('get', `/users/${u.id}`)).data.look.items.frame.type).toBe('ring');
    const { data: theme } = await buy(u, 'Sunset room');
    expect((await u.as('put', `/store/inventory/${theme.id}/equip`, {})).error.code).toBe('NOT_AVAILABLE'); // wrong place
    await Inventory.updateOne({ _id: item.id }, { expiresAt: new Date(Date.now() - 1) });
    expect(await expireItems()).toBe(1);
    expect((await v.as('get', `/users/${u.id}`)).data.look.items).toEqual({});
  });
  it('store names are English only, need confirmation, and never replace the registered name', async () => {
    expect([englishOnly('Samar'), englishOnly('𝓢𝓪𝓶𝓪𝓻'), englishOnly('سمر'), englishOnly('Samar سمر'), englishOnly('Самар'), englishOnly('123')]).toEqual([true, true, false, false, false, false]);
    expect(stylize('Ab', 'script')).toBe('𝓐𝓫');
    const bad = await admin.as('post', '/admin/catalog/products', { nameAr: 'x', nameEn: 'خط', category: 'names', kind: 'name_style', price: 1, render: { style: 'bold' } });
    expect(bad.error.code).toBe('NAME_ENGLISH_ONLY');
    await give(u, 1000);
    const { data: item } = await buy(u, 'Script Name');
    const equip = (body) => u.as('put', `/store/inventory/${item.id}/equip`, body);
    expect((await equip({ text: 'محمد', confirm: true })).error.code).toBe('NAME_ENGLISH_ONLY');
    expect((await equip({ text: 'Admin', confirm: true })).error.code).toBe('NAME_RESERVED');
    expect((await equip({ text: 'Nour' })).error).toMatchObject({ code: 'CONFIRM_REQUIRED', details: { preview: '𝓝𝓸𝓾𝓻' } });
    await equip({ text: 'Nour', confirm: true });
    const { data } = await (await newUser('ضيف')).as('get', `/users/${u.id}`);
    expect([data.displayName, data.look.items.name_style.text]).toEqual(['شاري', '𝓝𝓸𝓾𝓻']);
  });
  it('official badges can never be put on sale', async () => {
    const staff = await Catalog.badges.findOne({ official: true }).lean();
    expect((await admin.as('post', '/admin/catalog/products', { nameAr: 'x', nameEn: 'x', category: 'badges', kind: 'badge', badge: String(staff._id), price: 1 })).status).toBe(400);
    expect((await admin.as('patch', `/admin/catalog/badges/${staff._id}`, { purchasable: true })).status).toBe(400);
  });
  it('the store front lists real sections, and the wishlist works', async () => {
    const home = (await u.as('get', '/store/home')).data;
    expect(home.sections.map((s) => s.key)).toEqual(expect.arrayContaining(['featured', 'new', 'exclusive']));
    const p = await product('Gold frame');
    await u.as('put', `/store/wishlist/${p._id}`);
    expect((await u.as('get', '/store/products', undefined, { query: { wishlist: 'true' } })).data.items).toHaveLength(1);
    expect((await u.as('get', '/store/products', undefined, { query: { q: 'إطار', limit: 50 } })).data.items).toHaveLength(26);
  });
});

describe('gifts', () => {
  it('charges once, credits the configured share, and appears in the chat', async () => {
    await updateSettings({ economy: { giftRewardPercent: 50 } });
    const v = await newUser('مستلم'); await give(u, 1000);
    const chat = await openChat(u, v);
    const gift = (await u.as('get', '/gifts')).data.find((g) => g.nameEn === 'Trophy');
    const body = { giftId: gift.id, toUserId: v.id, quantity: 2, place: { kind: 'chat', id: chat.id }, idempotencyKey: key() };
    const res = await Promise.all([u.as('post', '/gifts/send', body), u.as('post', '/gifts/send', body)]);
    expect(res.map((r) => r.status)).toEqual([200, 200]);
    expect(await GiftTransaction.countDocuments()).toBe(1);
    expect([(await balance(u)).balance, (await balance(v)).balance, (await balance(v)).rewards]).toEqual([600, 200, 200]);
    expect((await v.as('get', `/chats/${chat.id}/messages`)).data.items).toMatchObject([{ type: 'gift', gift: { nameEn: 'Trophy', quantity: 2 } }]);
    expect((await u.as('get', `/gifts/users/${v.id}`)).data).toMatchObject([{ count: 2 }]);
    expect((await u.as('get', '/gifts/leaderboard')).data[0]).toMatchObject({ total: 400, user: { id: u.id } });
    await audited();
  });
  it('respects privacy and places', async () => {
    const [v, w] = [await newUser('vv'), await newUser('ww')]; await give(u, 1000);
    const gift = (await u.as('get', '/gifts')).data[0];
    const send = (to, place) => u.as('post', '/gifts/send', { giftId: gift.id, toUserId: to.id, place, idempotencyKey: key() });
    await v.as('patch', '/users/me/privacy', { gifts: 'nobody' });
    expect((await send(v)).error.code).toBe('PRIVACY_RESTRICTED');
    const other = await openChat(v, w);
    expect((await send(w, { kind: 'chat', id: other.id })).status).toBe(404);
    expect((await balance(u)).balance).toBe(1000);
  });
});

describe('payments', () => {
  const proof = (extra = {}) => ({ providerId: 'GPA.1', sku: 'coins_500', account: accountToken(u.id), pending: false, ...extra });
  let finished;
  beforeEach(() => { finished = 0; providers.googleFinish = async () => { finished += 1; }; providers.googleProduct = async () => proof(); });
  const verify = (who = u) => who.as('post', '/payments/google/verify', { sku: 'coins_500', purchaseToken: 'token-token-token' });

  it('credits after the provider confirms, exactly once even in parallel', async () => {
    const res = await Promise.all([verify(), verify(), verify(), verify()]);
    expect(res.every((r) => r.data.status === 'completed')).toBe(true);
    expect(await balance(u)).toMatchObject({ purchased: 500, promo: 25, bought: 500 });
    expect(finished).toBeGreaterThan(0);
    await audited();
  });
  it('refuses a receipt of another account, an unknown product, and a refused purchase', async () => {
    const thief = await newUser('لص');
    expect((await verify(thief)).error.code).toBe('PAYMENT_INVALID');
    await verify();
    providers.googleProduct = async () => proof({ account: undefined });
    expect((await verify(thief)).error.code).toBe('PAYMENT_INVALID'); // already used by someone else
    providers.googleProduct = async () => proof({ providerId: 'GPA.2', sku: 'nope' });
    expect((await verify()).error.code).toBe('PAYMENT_INVALID');
    expect((await balance(thief)).balance).toBe(0);
  });
  it('a pending payment gives nothing until it completes', async () => {
    providers.googleProduct = async () => proof({ pending: true });
    expect((await verify()).data.status).toBe('pending');
    expect((await balance(u)).balance).toBe(0);
    providers.googleProduct = async () => proof();
    expect((await verify()).data.status).toBe('completed');
    expect((await balance(u)).balance).toBe(525);
  });
  it('a refund after spending leaves a debt and freezes the wallet', async () => {
    await verify(); await buy(u, 'Gold frame');
    const p = await Payment.findOne().lean();
    const refund = () => admin.as('post', `/admin/payments/${p._id}/refund`, { reason: 'طلب المشتري' });
    expect((await refund()).data.status).toBe('refunded');
    expect((await refund()).status).toBe(409);
    expect(await balance(u)).toMatchObject({ balance: -275, frozen: true });
    await audited();
  });
  it('unconfigured providers answer clearly', async () => {
    expect((await u.as('post', '/payments/web/orders', { packageId: String((await Catalog['coin-packages'].findOne())._id) })).error.code).toBe('PAYMENT_NOT_CONFIGURED');
    expect((await u.as('post', '/payments/apple/verify', { signedTransaction: 'x'.repeat(40) })).error.code).toBe('PAYMENT_NOT_CONFIGURED');
    expect(await syncGoogleRefunds()).toBe(0);
  });
});

describe('subscriptions', () => {
  const plan = (en) => Catalog.plans.findOne({ nameEn: en }).lean();
  it('gives its benefits, renews with coins, then grace, then ends', async () => {
    await give(u, 2000);
    const vip = await plan('VIP');
    const body = { planId: String(vip._id), autoRenew: true, idempotencyKey: key() };
    await Promise.all([u.as('post', '/subscription', body), u.as('post', '/subscription', body)]);
    expect((await balance(u)).balance).toBe(1150); // 2000 - 900 + 50
    expect((await u.as('get', `/users/${u.id}`)).data.look).toMatchObject({ vip: 'vip' });
    expect((await u.as('get', '/tweets/privilege')).data.tier).toBe('standard');
    expect((await u.as('get', `/store/products/${(await product('Gold frame'))._id}`)).data.finalPrice).toBe(270);
    const age = () => Subscription.updateOne({ user: u.id }, { expiresAt: new Date(Date.now() - 1000), graceUntil: new Date(Date.now() + 1000 * 3600) });
    await age(); await renewSubscriptions();
    expect((await balance(u)).balance).toBe(300);
    expect((await Subscription.findOne({ user: u.id })).expiresAt > new Date()).toBe(true);
    await age(); await renewSubscriptions(); // 300 is not enough
    expect((await Subscription.findOne({ user: u.id })).status).toBe('grace');
    expect((await u.as('get', '/tweets/privilege')).data.tier).toBe('standard');
    await Subscription.updateOne({ user: u.id }, { graceUntil: new Date(Date.now() - 1) }); await renewSubscriptions();
    expect((await u.as('get', '/tweets/privilege')).data.tier).toBeNull();
    await audited();
  });
  it('VIP does not pass a ban or a messaging restriction', async () => {
    await admin.as('post', '/admin/subscriptions/grant', { userId: u.id, planId: String((await plan('Legendary'))._id), reason: 'تجربة' });
    const chat = await openChat(u, await newUser('vv'));
    await admin.as('post', `/admin/users/${u.id}/restrict`, { until: new Date(Date.now() + 6e4).toISOString(), reason: 'مخالفة' });
    expect((await u.as('post', `/chats/${chat.id}/messages`, { clientId: key(), type: 'text', text: 'x' })).error.code).toBe('MESSAGING_RESTRICTED');
  });
});

describe('catalog management', () => {
  it('a new product reaches the app at once; removing it keeps it for its owners', async () => {
    await give(u, 100);
    const { data: p } = await admin.as('post', '/admin/catalog/products', { nameAr: 'جديد', nameEn: 'Fresh', category: 'frames', kind: 'frame', price: 10, render: { type: 'ring', colors: ['#FFFFFF'] } });
    expect((await u.as('get', '/store/products', undefined, { query: { category: 'frames' } })).data.items[0].nameEn).toBe('Fresh');
    await buy(u, 'Fresh');
    await admin.as('delete', `/admin/catalog/products/${p.id}`);
    expect((await u.as('get', `/store/products/${p.id}`)).status).toBe(404);
    expect((await u.as('get', '/store/inventory')).data.items[0].product.nameEn).toBe('Fresh');
    expect((await admin.as('get', '/admin/audit', undefined, { query: { action: 'catalog' } })).data.items).toHaveLength(2);
    expect((await admin.as('get', '/admin/catalog/products')).data.form.properties.price).toBeTruthy();
  });
  it('unauthenticated webhooks are refused', async () => {
    expect((await call('post', '/../../webhooks/web', { body: {} })).status).toBeGreaterThanOrEqual(400);
  });
});
