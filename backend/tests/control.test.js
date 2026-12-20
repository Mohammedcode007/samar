import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { registry } from '../src/lib/http.js';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { FEATURE_ROUTES } from '../src/modules/auth/limits.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { reconcile } from '../src/modules/economy/wallet.js';
import { Media } from '../src/modules/media/media.service.js';
import { groups, purgeGroupMessages } from '../src/modules/spaces/groups.js';
import { rooms } from '../src/modules/spaces/rooms.js';
import { maskWords } from '../src/modules/spaces/guard.js';
import { account, call, newAdmin, newUser, openChat, openSocket, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let owner; let a; let b; let c; let boss;
beforeEach(async () => { await reset(); [owner, a, b, c, boss] = [await newUser('المنشئ'), await newUser('علي'), await newUser('منى'), await newUser('سامي'), await newAdmin()]; });
const key = () => crypto.randomUUID();
const make = async (kind, ...people) => {
  const s = (await owner.as('post', `/${kind}`, { name: 'سهرة الأصدقاء' })).data;
  const link = (await owner.as('post', `/${kind}/${s.id}/links`, {})).data;
  for (const p of people) await p.as('post', `/${kind}/join/${link.code}`);
  return { ...s, path: `/${kind}/${s.id}` };
};
const say = (who, s, t) => who.as('post', `${s.path}/messages`, text(t));
const list = async (who, s) => (await who.as('get', `${s.path}/messages`, undefined, { query: { limit: 100 } })).data.items;
const texts = async (who, s) => (await list(who, s)).filter((m) => m.type === 'text').map((m) => m.text);
const system = async (who, s) => (await list(who, s)).filter((m) => m.type === 'system').map((m) => m.system);
const role = (who, s, target, r) => who.as('put', `${s.path}/members/${target.id}/role`, { role: r });

describe('signing out', () => {
  it('leaves every room and no group, and keeps the role for later', async () => {
    const [r, g] = [await make('rooms', a), await make('groups', a)];
    await role(owner, r, a, 'admin');
    await say(owner, r, 'قديمة'); await say(owner, g, 'باقية');
    expect((await a.as('post', '/auth/logout')).status).toBe(200);
    const { data } = await call('post', '/auth/login', { body: { username: a.username, password: 'samar-test-pass', device: account().device } });
    const back = { as: (m, p, body, x) => call(m, p, { token: data.tokens.accessToken, body, ...x }) };
    expect(await texts(back, r)).toEqual([]);
    expect(await texts(back, g)).toEqual(['باقية']);
    expect((await back.as('get', r.path)).data.me.role).toBe('admin');
  });
  it('a second open phone keeps its rooms', async () => {
    const r = await make('rooms', a);
    await say(owner, r, 'قديمة');
    const { data } = await call('post', '/auth/login', { body: { username: a.username, password: 'samar-test-pass', device: account().device } });
    const s = openSocket(data.tokens.accessToken); await s.ready();
    await a.as('post', '/auth/logout');
    expect(await texts({ as: (m, p, body, x) => call(m, p, { token: data.tokens.accessToken, body, ...x }) }, r)).toEqual(['قديمة']);
  });
});

describe('what staff do is told in the middle of the place', () => {
  it('names who did it, to whom, and the new role', async () => {
    for (const kind of ['rooms', 'groups']) {
      const r = await make(kind, a, b);
      await role(owner, r, a, 'admin');
      await role(owner, r, a, 'admin'); // nothing changed, nothing told
      await a.as('post', `${r.path}/members/${b.id}/mute`, { minutes: 10, reason: '' });
      await owner.as('patch', r.path, { locked: true });
      await a.as('post', `${r.path}/members/${b.id}/remove`, { reason: '' });
      const told = (await system(owner, r)).filter((x) => x.key !== 'joined').reverse();
      expect(told.map((x) => [x.key, x.byName, x.targetName, x.value])).toEqual([['role', 'المنشئ', 'علي', 'admin'], ['mute', 'علي', 'منى', 10], ['locked', 'المنشئ', null, null], ['remove', 'علي', 'منى', null]]);
    }
  });
  it('nothing moves the creator: not an owner, not the team', async () => {
    const r = await make('rooms', a, b);
    await role(owner, r, a, 'super_admin');
    const p = `${r.path}/members/${owner.id}`;
    for (const [m, tail, body] of [['put', '/role', { role: 'member' }], ['post', '/mute', { minutes: 5, reason: '' }], ['post', '/remove', { reason: '' }], ['post', '/ban', { hours: 0, reason: '' }]]) expect((await a.as(m, p + tail, body)).error.code).toBe('OWNER_PROTECTED');
    expect((await boss.as('post', `/admin/platform/users/${owner.id}/rooms`, { roomId: r.id, action: 'ban', reason: 'اختبار' })).error.code).toBe('OWNER_PROTECTED');
    expect((await boss.as('post', `/admin/platform/users/${owner.id}/rooms`, { roomId: null, action: 'remove', reason: 'اختبار' })).data.rooms).toBe(0);
    expect((await owner.as('get', r.path)).data.me.role).toBe('owner');
  });
});

describe('the automatic moderator', () => {
  const set = (who, s, body) => who.as('patch', `${s.path}/guard`, body);
  it('only the creator and owners see and set it', async () => {
    const r = await make('rooms', a, b);
    await role(owner, r, a, 'super_admin'); await role(owner, r, b, 'admin');
    expect((await set(a, r, { strikes: 2 })).data.strikes).toBe(2);
    expect((await b.as('get', `${r.path}/guard`)).status).toBe(403);
    expect((await set(b, r, { enabled: false })).status).toBe(403);
    expect((await a.as('get', r.path)).data.me.can).toContain('guard');
    expect((await b.as('get', r.path)).data.me.can).not.toContain('guard');
    const g = await make('groups', a);
    await role(owner, g, a, 'admin');
    expect((await set(a, g, { enabled: true })).status).toBe(403);
    expect((await owner.as('get', `${g.path}/guard`)).data.enabled).toBe(false);
  });
  it('insults warn, then mute, and everyone is told', async () => {
    const r = await make('rooms', a);
    await set(owner, r, { words: ['بطيخ'], strikes: 3, action: 'mute', minutes: 30 });
    expect((await say(a, r, 'يا بــطّيخ')).error).toMatchObject({ code: 'GUARD_WARNING', details: { why: 'words', warning: 1, of: 3 } });
    expect((await say(a, r, 'خول')).error.code).toBe('GUARD_WARNING');
    expect((await say(a, r, 'بطيخ')).error.code).toBe('GUARD_ACTION');
    expect((await say(a, r, 'كلام عادي')).error.code).toBe('SPACE_MUTED');
    expect(await texts(owner, r)).toEqual([]);
    expect((await system(owner, r))[0]).toMatchObject({ key: 'guard_mute', byName: null, targetName: 'علي', value: { why: 'words', minutes: 30 } });
  });
  it('masks instead, also when a message is edited', async () => {
    const r = await make('rooms', a);
    await set(owner, r, { words: ['بطيخ', 'كلام فاضي'], onWords: 'mask' });
    const m = (await say(a, r, 'أهلا بطيخ يا جماعة')).data;
    expect(m.text).toBe('أهلا *** يا جماعة');
    expect((await a.as('patch', `${r.path}/messages/${m.id}`, { text: 'يا بطيخ' })).data.text).toBe('يا ***');
    expect((await say(a, r, 'ده كلام فاضي')).error.code).toBe('GUARD_WARNING'); // a phrase cannot be masked word by word
    expect(maskWords('hello', ['x1'])).toBe('hello');
  });
  it('stops flooding and repeating, and can ban for a time', async () => {
    const r = await make('rooms', a, b, c);
    await set(owner, r, { floodMessages: 3, floodSeconds: 60, repeat: false, strikes: 2, action: 'ban', minutes: 60 });
    const codes = [];
    for (let i = 0; i < 5; i += 1) codes.push((await say(a, r, `رسالة ${i}`)).error?.code ?? 'ok');
    expect(codes).toEqual(['ok', 'ok', 'ok', 'GUARD_WARNING', 'GUARD_ACTION']);
    expect((await a.as('post', `${r.path}/join`)).error.code).toBe('SPACE_BANNED');
    await set(owner, r, { flood: false, repeat: true, repeatTimes: 2, strikes: 1, action: 'kick' });
    expect([(await say(b, r, 'تعالوا')).status, (await say(b, r, 'تعالوا')).status]).toEqual([200, 200]);
    expect((await say(b, r, 'تعالوا')).error.code).toBe('GUARD_ACTION');
    expect((await b.as('post', `${r.path}/join`)).data.state).toBe('active');
    // Moderators are left alone unless the creator says so; the creator always is.
    await set(owner, r, { flood: true });
    await role(owner, r, c, 'moderator');
    for (let i = 0; i < 6; i += 1) expect((await say(c, r, `x${i}`)).status).toBe(200);
    await set(owner, r, { staffToo: true });
    for (let i = 0; i < 3; i += 1) await say(c, r, `y${i}`);
    expect((await say(c, r, 'y9')).error.code).toBe('GUARD_ACTION');
    for (let i = 0; i < 6; i += 1) expect((await say(owner, r, 'نفس الكلام')).status).toBe(200);
  });
  it('a public room never shows the list of the platform, even with the guard off', async () => {
    const r = await make('rooms', a);
    await set(owner, r, { enabled: false });
    expect((await say(a, r, 'خول')).error.code).toBe('CONTENT_RESTRICTED');
    for (let i = 0; i < 10; i += 1) expect((await say(a, r, 'هاي')).status).toBe(200);
  });
});

describe('between two people', () => {
  it('hiding or blocking removes their messages from a room for me only', async () => {
    const r = await make('rooms', a, b);
    const first = (await say(b, r, 'كلام منى')).data;
    await owner.as('post', `${r.path}/messages`, text('رد', { replyTo: first.id }));
    await a.as('put', `/social/hidden/${b.id}`);
    expect(await texts(a, r)).toEqual(['رد']);
    expect((await list(a, r)).find((m) => m.text === 'رد').replyTo.text).toBe('');
    expect(await texts(owner, r)).toEqual(['رد', 'كلام منى']);
    expect((await a.as('get', encodeURI(`${r.path}/search?q=منى`))).data.items).toEqual([]);
    expect((await a.as('get', '/social/unseen')).data).toEqual({ blocked: [], hidden: [b.id] });
    expect((await openChat(a, b)).id).toBeTruthy(); // lighter than a block
    await a.as('delete', `/social/hidden/${b.id}`);
    expect(await texts(a, r)).toContain('كلام منى');
    await a.as('put', `/social/blocks/${b.id}`);
    expect(await texts(a, r)).toEqual(['رد']);
    expect((await b.as('post', '/chats', { userId: a.id })).status).toBe(200); // the old chat opens
    const chat = (await b.as('post', '/chats', { userId: a.id })).data;
    expect((await b.as('post', `/chats/${chat.id}/messages`, text('x'))).error.code).toBe('PRIVACY_RESTRICTED');
  });
  it('a private chat can be edited, deleted, and erased for both without touching the other side', async () => {
    const chat = await openChat(a, b);
    const mine = (await a.as('post', `/chats/${chat.id}/messages`, text('رسالتي'))).data;
    await b.as('post', `/chats/${chat.id}/messages`, text('رسالتها'));
    expect((await a.as('patch', `/chats/${chat.id}/messages/${mine.id}`, { text: 'معدلة' })).data.edited).toBe(true);
    const s = openSocket(b.token); await s.ready();
    await a.as('delete', `/chats/${chat.id}`, { eraseMine: true });
    expect((await s.next('conversation:erased')).conversationId).toBe(chat.id);
    expect((await a.as('get', `/chats/${chat.id}/messages`)).data.items).toEqual([]);
    const left = (await b.as('get', `/chats/${chat.id}/messages`)).data.items;
    expect(left.map((m) => [m.text, m.deleted])).toEqual([['رسالتها', false], ['', true]]);
  });
});

describe('group messages leave the server', () => {
  it('after fifteen days, with their files; rooms and newer messages stay', async () => {
    const [g, r] = [await make('groups', a), await make('rooms', a)];
    const old = (await say(a, g, 'قديمة')).data;
    await say(a, g, 'جديدة'); const inRoom = (await say(a, r, 'في الغرفة')).data;
    const file = await Media.create({ owner: a.id, purpose: 'chat', kind: 'image', publicId: key(), resourceType: 'image', status: 'ready', refs: 1, url: 'https://x.test/a' });
    const past = { createdAt: new Date(Date.now() - 16 * 864e5) };
    await groups.Msg.collection.updateOne({ _id: new groups.Msg({ _id: old.id })._id }, { $set: { ...past, media: file._id } });
    await rooms.Msg.collection.updateOne({ _id: new rooms.Msg({ _id: inRoom.id })._id }, { $set: past });
    expect((await a.as('get', g.path)).data.keepDays).toBe(15);
    expect(await purgeGroupMessages()).toBe(1);
    expect(await texts(a, g)).toEqual(['جديدة']);
    expect(await texts(a, r)).toEqual(['في الغرفة']);
    expect((await Media.findById(file._id)).refs).toBe(0);
    await updateSettings({ groups: { keepDays: 0 } });
    expect(await purgeGroupMessages(new Date(Date.now() + 99 * 864e5))).toBe(0);
  });
});

describe('the dashboard controls one person in detail', () => {
  it('every limited endpoint exists', () => {
    const known = new Set(registry.map((r) => `${r.method} ${r.fullPath.replace('/api/v1', '')}`));
    expect(Object.values(FEATURE_ROUTES).flat().filter((r) => !known.has(r))).toEqual([]);
  });
  it('a switched-off feature stops everywhere, the rest goes on, and it ends by itself', async () => {
    const r = await make('rooms', a);
    const chat = await openChat(a, b);
    const limit = (features, hours = 0) => boss.as('post', `/admin/users/${a.id}/limits`, { features, hours, reason: 'إساءة' });
    await limit(['rooms', 'tweets', 'profile']);
    expect((await say(a, r, 'x')).error).toMatchObject({ code: 'FEATURE_BLOCKED', details: { feature: 'rooms', reason: 'إساءة' } });
    expect((await a.as('patch', '/users/me', { bio: 'x' })).error.code).toBe('FEATURE_BLOCKED');
    expect((await a.as('post', `/chats/${chat.id}/messages`, text('أهلا'))).status).toBe(200);
    expect((await a.as('get', '/users/me')).data.limits.map((l) => l.feature)).toEqual(['rooms', 'tweets', 'profile']);
    await limit(['chat'], 1);
    expect((await say(a, r, 'x')).status).toBe(200);
    const s = openSocket(a.token); await s.ready();
    expect((await s.ask('message:send', { conversationId: chat.id, message: text('y') })).error.code).toBe('FEATURE_BLOCKED');
    await limit([]);
    expect((await a.as('post', `/chats/${chat.id}/messages`, text('z'))).status).toBe(200);
  });
  it('a ban can close the network for new accounts too, and lifting it opens it', async () => {
    const ip = '41.33.1.9';
    const bad = (await call('post', '/auth/register', { ip, body: account() })).data.user;
    const ban = (status, networkHours = 0) => boss.as('post', `/admin/users/${bad.id}/status`, { status, networkHours, reason: 'احتيال' });
    // Tests run without a proxy, so the server sees one address for everyone.
    await ban('banned', 24);
    expect((await call('post', '/auth/register', { ip, body: account() })).error.code).toBe('NETWORK_BANNED');
    expect((await boss.as('get', '/admin/platform/network-bans')).data).toHaveLength(1);
    expect((await a.as('get', '/users/me')).status).toBe(200); // people already signed in are not touched
    await ban('active');
    expect((await call('post', '/auth/register', { ip, body: account() })).status).toBe(201);
  });
  it('charging finds the account by name or number, once per key, and the books stay balanced', async () => {
    const k = key();
    const charge = (who, coins, kk = key()) => boss.as('post', '/admin/wallet/charge', { account: who, coins, note: 'فودافون كاش', idempotencyKey: kk });
    await Promise.all([charge(a.username, 500, k), charge(a.username, 500, k)]);
    expect((await charge(`@${a.username}`, 100)).data).toMatchObject({ balance: 600, purchased: 600, bought: 600 });
    expect((await charge(a.publicId, 1)).data.user.id).toBe(a.id);
    expect((await charge('nobody.here', 5)).status).toBe(404);
    expect((await (await newAdmin('support')).as('post', '/admin/wallet/charge', { account: a.username, coins: 5, note: 'xxx', idempotencyKey: key() })).status).toBe(403);
    expect((await a.as('get', '/notifications')).data.items[0].data.coins).toBeTruthy();
    expect(await reconcile()).toEqual([]);
  });
  it('gives and takes products, removes from rooms, and erases public content', async () => {
    await seedCatalog();
    const jewel = await Catalog.products.findOne({ nameEn: 'Imperial crown jewel' }).lean();
    const item = (give) => boss.as('post', `/admin/platform/users/${a.id}/items`, { productId: String(jewel._id), give, reason: 'مكافأة' });
    expect((await item(true)).status).toBe(200);
    expect((await b.as('get', `/users/${a.id}`)).data.look.badges[0]).toMatchObject({ emblem: 'crown', colors: ['#F8DE9A', '#D8365F'] });
    const r = await make('rooms', a); await say(a, r, 'كلام مخالف');
    const seen = (await boss.as('get', `/admin/platform/users/${a.id}`)).data;
    expect([seen.items.length, seen.badges[0].nameAr, seen.rooms[0].name, seen.counts.roomMessages]).toEqual([1, 'التاج الإمبراطوري', 'سهرة الأصدقاء', 1]);
    await item(false);
    expect((await b.as('get', `/users/${a.id}`)).data.look.badges).toEqual([]);
    expect((await boss.as('post', `/admin/platform/users/${a.id}/erase`, { what: ['roomMessages', 'tweets'], reason: 'مخالفة' })).data.erased).toBe(1);
    expect(await texts(owner, r)).toEqual(['']);
    expect((await boss.as('post', `/admin/platform/users/${a.id}/rooms`, { roomId: null, action: 'ban', hours: 24, reason: 'مخالفة' })).data.rooms).toBe(1);
    expect((await a.as('post', `${r.path}/join`)).error.code).toBe('SPACE_BANNED');
    expect((await system(owner, r))[0].key).toBe('team_ban');
    expect((await boss.as('post', `/admin/users/${a.id}/profile`, { username: 'new.name', reason: 'تصحيح' })).data.username).toBe('new.name');
    expect((await boss.as('post', `/admin/users/${a.id}/profile`, { username: b.username, reason: 'تصحيح' })).error.code).toBe('USERNAME_TAKEN');
  });
  it('a lower admin cannot touch the account of the owner of the platform', async () => {
    const { Admin } = await import('../src/modules/auth/auth.models.js');
    await Admin.updateOne({ _id: boss.id }, { user: a.id });
    const lower = await newAdmin('admin');
    for (const [p, body] of [[`/admin/users/${a.id}/limits`, { features: ['chat'], reason: 'xxx' }], [`/admin/platform/users/${a.id}/rooms`, { roomId: null, action: 'remove', reason: 'xxx' }], [`/admin/platform/users/${a.id}/erase`, { what: ['tweets'], reason: 'xxx' }]]) expect((await lower.as('post', p, body)).status).toBe(403);
  });
});
