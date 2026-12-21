import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { teamAccount } from '../src/scripts/accounts.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { forgetRoomStaff } from '../src/modules/auth/guards.js';
import { Inventory, expireItems } from '../src/modules/economy/store.js';
import { Media } from '../src/modules/media/media.service.js';
import { User } from '../src/modules/users/user.model.js';
import { call, newAdmin, newDevice, newUser, openSocket, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let owner; let a; let b; let out; let boss;
beforeEach(async () => {
  await reset(); forgetRoomStaff(); await seedCatalog();
  [owner, a, b, out, boss] = [await newUser('المالك'), await newUser('علي'), await newUser('منى'), await newUser('غريب'), await newAdmin()];
});
const key = () => crypto.randomUUID();
const coins = (who, amount = 100000) => boss.as('post', '/admin/wallet/adjust', { userId: who.id, amount, reason: 'test coins', idempotencyKey: key() });
const product = (nameEn) => Catalog.products.findOne({ nameEn }).lean();
const buy = async (who, nameEn) => (await who.as('post', `/store/products/${(await product(nameEn))._id}/purchase`, { idempotencyKey: key() })).data;
const room = async (...people) => { const r = (await owner.as('post', '/rooms', { name: 'سهرة الأصدقاء' })).data; for (const p of people) await p.as('post', `/rooms/${r.id}/join`); return r; };
const role = (who, r, target, name) => who.as('put', `/rooms/${r.id}/members/${target.id}/role`, { role: name });
const say = (who, r, t) => who.as('post', `/rooms/${r.id}/messages`, text(t));
const texts = async (who, r, q) => (await who.as('get', `/rooms/${r.id}/messages`, undefined, { query: q })).data.items.map((m) => m.text);

describe('everything over one socket', () => {
  it('reads, writes, pages and reports errors like HTTP does', async () => {
    const s = openSocket(a.token); await s.ready();
    const api = (method, path, rest) => s.ask('api', { method, path, ...rest });
    expect((await api('get', '/users/me')).data.id).toBe(a.id);
    const made = (await api('post', '/rooms', { body: { name: 'غرفة السوكت' } })).data;
    await api('post', `/rooms/${made.id}/messages`, { body: text('من السوكت') });
    expect((await api('get', `/rooms/${made.id}/messages`, { query: { limit: 5 } })).data.items.map((m) => m.text)).toContain('من السوكت');
    expect((await api('get', `/users/${b.id}`)).data.id).toBe(b.id);
    expect((await api('get', '/nothing')).error.code).toBe('NOT_FOUND');
    expect((await api('post', '/rooms', { body: { name: '' } })).error.code).toBe('VALIDATION_ERROR');
    expect((await api('get', '/users/%E0%A4%A')).error.code).toBe('VALIDATION_ERROR');
    expect((await s.ask('api', { method: 'trace', path: '/users/me' })).error.code).toBe('VALIDATION_ERROR');
  });
  it('opens no team endpoint for a normal user, and no sign-in', async () => {
    const s = openSocket(a.token); await s.ready();
    expect((await s.ask('api', { method: 'get', path: '/admin/users' })).error.code).toBe('FORBIDDEN');
    expect((await s.ask('api', { method: 'post', path: '/auth/login', body: {} })).error.code).toBe('NOT_FOUND');
  });
  it('shares rate limits with HTTP, and stops with the session', async () => {
    const s = openSocket(a.token); await s.ready();
    const bad = () => s.ask('api', { method: 'put', path: '/store/entry-message', body: { text: 'x', color: '#ffffff' } });
    for (let i = 0; i < 10; i += 1) await bad();
    for (let i = 0; i < 10; i += 1) await a.as('put', '/store/entry-message', { text: 'x', color: '#ffffff' });
    expect((await bad()).error.code).toBe('RATE_LIMITED');
    const closed = s.closed();
    await boss.as('post', `/admin/users/${a.id}/status`, { status: 'banned', reason: 'tests' });
    await closed;
  });
});

describe('going out of a room and coming back', () => {
  it('hides old messages from me only, keeps my role, and works for the owner', async () => {
    const r = await room(a);
    await role(owner, r, a, 'admin');
    await say(owner, r, 'قديمة');
    for (const who of [a, owner]) expect((await who.as('post', `/rooms/${r.id}/exit`)).status).toBe(200);
    expect(await texts(a, r)).toEqual([]);
    expect(await texts(a, r, { before: 99 })).toEqual([]);
    expect((await a.as('get', encodeURI(`/rooms/${r.id}/search?q=قديمة`))).data.items).toEqual([]);
    await b.as('post', `/rooms/${r.id}/join`); // a newcomer reads the history; a guest reads nothing
    expect(await texts(b, r)).toContain('قديمة');
    await say(owner, r, 'جديدة');
    expect(await texts(a, r)).toEqual(['جديدة']);
    const mine = (await a.as('get', `/rooms/${r.id}`)).data.me;
    expect([mine.state, mine.role]).toEqual(['active', 'admin']);
    expect((await owner.as('get', `/rooms/${r.id}`)).data.me.role).toBe('owner');
  });
  it('leaving for good still lets me join again, without washing away a mute', async () => {
    const r = await room(a);
    await say(owner, r, 'قديمة');
    await owner.as('post', `/rooms/${r.id}/members/${a.id}/mute`, { minutes: 60, reason: '' });
    await a.as('post', `/rooms/${r.id}/leave`);
    expect((await a.as('get', `/rooms/${r.id}`)).data.me).toMatchObject({ state: null, role: null, can: [] });
    expect((await a.as('post', `/rooms/${r.id}/leave`)).status).toBe(404);
    expect((await a.as('post', `/rooms/${r.id}/join`)).data.state).toBe('active');
    expect(await texts(a, r)).toEqual([]);
    expect((await say(a, r, 'هل أتكلم؟')).body.error.code).toBe('SPACE_MUTED');
    expect((await owner.as('get', `/rooms/${r.id}`)).data.memberCount).toBe(2);
  });
  it('shows who has the room open', async () => {
    const r = await room(a, b);
    const s = openSocket(a.token); await s.ready();
    await s.ask('space:enter', { kind: 'room', id: r.id });
    const now = (await b.as('get', `/rooms/${r.id}/online`)).data;
    expect([now.count, now.users[0].id]).toEqual([1, a.id]);
  });
});

describe('ranks and bans', () => {
  it('each rank gives only ranks below itself', async () => {
    const r = await room(a, b, out);
    expect((await role(owner, r, a, 'super_admin')).status).toBe(200);
    expect((await role(a, r, b, 'super_admin')).status).toBe(403);
    expect((await role(a, r, b, 'admin')).status).toBe(200);
    expect((await role(b, r, out, 'admin')).status).toBe(403);
    expect((await role(b, r, out, 'moderator')).status).toBe(200);
    expect((await role(out, r, b, 'member')).status).toBe(403);
    expect((await role(b, r, a, 'member')).status).toBe(403);
    expect((await role(a, r, owner, 'member')).status).toBe(403);
  });
  it('a banned person is out until the ban is lifted', async () => {
    const r = await room(a, b);
    await role(owner, r, b, 'admin');
    expect((await b.as('post', `/rooms/${r.id}/members/${a.id}/ban`, { hours: 24, reason: 'إزعاج' })).status).toBe(200);
    for (const [m, p] of [['post', '/join'], ['get', '/messages'], ['get', '']]) expect((await a.as(m, `/rooms/${r.id}${p}`)).body.error?.code ?? 'ok').toBe(p ? 'SPACE_BANNED' : 'ok');
    expect((await b.as('get', `/rooms/${r.id}/members`, undefined, { query: { state: 'banned' } })).data.items[0].user.id).toBe(a.id);
    await b.as('post', `/rooms/${r.id}/members/${a.id}/unban`);
    expect((await a.as('post', `/rooms/${r.id}/join`)).data.state).toBe('active');
  });
});

describe('the two team accounts', () => {
  const signIn = async (t) => {
    const phone = newDevice();
    const { data } = await call('post', '/auth/login', { body: { username: t.username, password: t.password, device: phone.info } });
    return { id: data.user.id, token: data.tokens.accessToken, as: (m, p, body, extra) => call(m, p, { token: data.tokens.accessToken, body, ...extra }) };
  };
  it('the merchant answers support in the app and nothing more', async () => {
    const made = await teamAccount({ role: 'support', username: 'samar.merchant', email: 'merchant@samar.app', name: 'خدمة عملاء سمر' });
    const m = await signIn(made);
    expect((await m.as('get', '/admin/support/tickets')).body.error.code).toBe('STAFF_LOCKED');
    expect((await m.as('post', '/auth/staff', { password: 'wrong-password' })).body.error.code).toBe('WRONG_PASSWORD');
    expect((await m.as('post', '/auth/staff', { password: made.password })).data.role).toBe('support');
    const s = openSocket(m.token); await s.ready();
    const category = (await a.as('get', '/support/categories')).data[0].key;
    const t = (await a.as('post', '/support/tickets', { category, subject: 'محتاج مساعدة', text: 'السلام عليكم', clientId: key() })).data.ticket;
    expect((await s.next('support:inbox')).ticketId).toBe(t.id);
    expect((await m.as('post', `/admin/support/tickets/${t.id}/messages`, { text: 'وعليكم السلام' })).status).toBe(200);
    expect((await a.as('get', `/support/tickets/${t.id}`)).data.messages.at(-1).text).toBe('وعليكم السلام');
    expect((await m.as('post', `/admin/users/${a.id}/status`, { status: 'banned', reason: 'tests' })).status).toBe(403);
    expect((await call('post', '/admin/login', { body: { email: made.email, password: made.password } })).status).toBe(200);
  });
  it('the admin manages any room and user, and private groups stay closed to it', async () => {
    const made = await teamAccount({ role: 'superadmin', username: 'samar.admin', email: 'admin@samar.app', name: 'إدارة سمر' });
    forgetRoomStaff();
    const r = await room(a, b);
    await role(owner, r, a, 'super_admin');
    const g = (await owner.as('post', '/groups', { name: 'عائلتي' })).data;
    const x = await signIn(made);
    expect((await x.as('get', `/rooms/${r.id}`)).data.me.can).toContain('ban');
    expect((await x.as('post', `/rooms/${r.id}/members/${a.id}/ban`, { hours: 0, reason: '' })).status).toBe(200);
    expect((await role(x, r, b, 'super_admin')).status).toBe(200);
    expect((await x.as('post', `/rooms/${r.id}/transfer`, { userId: b.id })).body.error.code).toBe('OWNER_PROTECTED');
    expect((await x.as('post', `/rooms/${r.id}/members/${owner.id}/ban`, { hours: 0, reason: '' })).body.error.code).toBe('OWNER_PROTECTED');
    expect((await x.as('get', `/groups/${g.id}`)).status).toBe(404);
    await x.as('post', '/auth/staff', { password: made.password });
    expect((await x.as('post', '/admin/wallet/adjust', { userId: a.id, amount: 500, reason: 'هدية من الإدارة', idempotencyKey: key() })).data.balance).toBe(500);
    expect((await x.as('get', '/admin/audit')).data.items[0].action).toBe('wallet.adjust');
    // Someone below cannot take the account over by resetting its password.
    const lower = await newAdmin('admin');
    expect((await lower.as('post', `/admin/users/${x.id}/password`, { reason: 'tests' })).status).toBe(403);
    // A new run changes the password and ends what was open.
    const again = await teamAccount({ role: 'superadmin', username: 'samar.admin', email: 'admin@samar.app', name: 'إدارة سمر' });
    expect(again.password).not.toBe(made.password);
    expect((await x.as('get', '/users/me')).status).toBe(401);
  });
  it('never takes the name of a real person', async () => {
    await expect(teamAccount({ role: 'support', username: a.username, email: 'merchant@samar.app', name: 'خدمة' })).rejects.toThrow('belongs to someone else');
  });
});

describe('the second store collection', () => {
  it('a second seed adds nothing twice, and old gifts got an animation', async () => {
    const [gifts, products] = [await Catalog.gifts.countDocuments(), await Catalog.products.countDocuments()];
    await Catalog.gifts.updateOne({ nameEn: 'Coffee' }, { archived: true, price: 7 });
    await seedCatalog();
    expect([await Catalog.gifts.countDocuments(), await Catalog.products.countDocuments()]).toEqual([gifts, products]);
    expect(gifts).toBeGreaterThan(40);
    expect(await Catalog.gifts.countDocuments({ effect: { $exists: false } })).toBe(0);
  });
  it('an entry message needs the pass or VIP, and the room sees it in my color', async () => {
    const entry = { text: 'وصل ملك السهرة', color: '#FFD36B' };
    expect((await a.as('put', '/store/entry-message', entry)).body.error.code).toBe('ENTRY_REQUIRED');
    await coins(a); await coins(b);
    await buy(a, 'Custom entry message');
    for (const bad of ['تابعوا www.spam.com', 'فريق سمر']) expect((await a.as('put', '/store/entry-message', { ...entry, text: bad })).body.error.code).toBe('CONTENT_RESTRICTED');
    expect((await a.as('put', '/store/entry-message', entry)).data).toEqual({ allowed: true, ...entry });
    const plan = await Catalog.plans.findOne({ tier: 'vip' }).lean();
    await b.as('post', '/subscription', { planId: String(plan._id), idempotencyKey: key() });
    expect((await b.as('get', '/store/entry-message')).data.allowed).toBe(true);
    const r = await room(a);
    const s = openSocket(owner.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: r.id });
    const t = openSocket(a.token); await t.ready(); await t.ask('space:enter', { kind: 'room', id: r.id });
    expect((await s.next('room:entrance')).entry).toEqual(entry);
    await a.as('post', `/rooms/${r.id}/exit`);
    await t.ask('space:enter', { kind: 'room', id: r.id });
    expect((await s.next('room:entrance')).user.id).toBe(a.id);
    await Inventory.deleteMany({ user: a.id });
    expect((await a.as('get', '/store/entry-message')).data.allowed).toBe(false);
  });
  it('message color, profile animation and frame show in my look', async () => {
    await coins(a);
    for (const name of ['Gold messages', 'Profile: Fireworks', 'Neon frame']) {
      const item = await buy(a, name);
      expect((await a.as('put', `/store/inventory/${item.id}/equip`, {})).status).toBe(200);
    }
    const { items } = (await b.as('get', `/users/${a.id}`)).data.look;
    expect([items.message_color.color, items.profile_effect.effect, items.frame.style]).toEqual(['#D9A441', 'fireworks', 'neon']);
  });
  it('a moving picture needs the pass, and stops moving when it ends', async () => {
    const gif = async (who) => (await Media.create({ owner: who.id, purpose: 'avatar', kind: 'image', publicId: key(), resourceType: 'image', status: 'ready', animated: true, url: 'https://x.test/a.gif' }))._id.toString();
    expect((await a.as('put', '/users/me/avatar', { mediaId: await gif(a) })).body.error.code).toBe('GIF_REQUIRED');
    await coins(a);
    await buy(a, 'Animated profile picture');
    expect((await a.as('put', '/users/me/avatar', { mediaId: await gif(a) })).data.avatarUrl).toBe('https://x.test/a.gif');
    await Inventory.updateOne({ user: a.id }, { expiresAt: new Date(Date.now() - 1000) });
    await expireItems();
    expect((await User.findById(a.id).lean()).avatarUrl).not.toBe('https://x.test/a.gif');
  });
  it('the top list counts spending, and respects privacy', async () => {
    for (const who of [a, b]) await coins(who);
    await buy(a, 'Phoenix entrance'); await buy(b, 'Neon frame');
    const top = async (who, q = {}) => (await who.as('get', '/store/top', undefined, { query: q })).data;
    expect((await top(out)).items.map((i) => [i.user.id, i.total])).toEqual([[a.id, 3500], [b.id, 900]]);
    expect((await top(b)).me).toEqual({ total: 900, rank: 2 });
    expect((await top(out, { by: 'gifts' })).items).toEqual([]);
    await a.as('patch', '/users/me/privacy', { spending: 'nobody' });
    expect((await top(out)).items.map((i) => i.user.id)).toEqual([b.id]);
    expect((await top(a)).me).toEqual({ total: 3500, rank: null });
  });
  it('a gift in a room tells who sent what to whom; a big one is told to everyone', async () => {
    await coins(owner);
    const r = await room(a);
    const s = openSocket(a.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: r.id });
    const far = openSocket(out.token); await far.ready();
    const gift = async (nameEn) => owner.as('post', '/gifts/send', { giftId: String((await Catalog.gifts.findOne({ nameEn }).lean())._id), toUserId: a.id, quantity: 1, place: { kind: 'room', id: r.id }, idempotencyKey: key() });
    await gift('Rose');
    const e = await s.next('gift:effect');
    expect([e.fromName, e.gift.toName, e.gift.effect]).toEqual(['المالك', 'علي', 'petals']);
    expect(await far.silent('gift:news')).toBe(true);
    await gift('Dragon');
    expect((await far.next('gift:news')).gift.nameEn).toBe('Dragon');
  });
  it('the daily gift is given once a day, even to two taps at once', async () => {
    expect((await a.as('get', '/wallet/daily')).data).toMatchObject({ enabled: true, claimed: false, streak: 0, next: 5 });
    const res = await Promise.all([1, 2, 3].map(() => a.as('post', '/wallet/daily')));
    expect(res.some((x) => x.status === 200)).toBe(true);
    expect((await a.as('get', '/wallet')).data.balance).toBe(5);
    expect((await a.as('get', '/wallet/daily')).data).toMatchObject({ claimed: true, streak: 1 });
    expect((await a.as('post', '/wallet/daily')).status).toBe(409);
    await updateSettings({ economy: { dailyCoins: [0] } });
    expect((await b.as('post', '/wallet/daily')).body.error.code).toBe('NOT_AVAILABLE');
  });
});
