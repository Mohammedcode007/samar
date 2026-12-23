import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { rooms } from '../src/modules/spaces/rooms.js';
import { befriend, newAdmin, newUser, openChat, openSocket, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let admin;
beforeEach(async () => { await reset(); admin = await newAdmin(); });
const key = () => crypto.randomUUID();
const give = (who, amount) => admin.as('post', '/admin/wallet/adjust', { userId: who.id, amount, reason: 'اختبار', idempotencyKey: key() });

describe('room names', () => {
  it('two rooms may not share a name, however it is written', async () => {
    const [a, b] = [await newUser('أحمد'), await newUser('بسام')];
    const first = (await a.as('post', '/rooms', { name: 'سهرة الأصحاب' })).data;
    expect((await b.as('post', '/rooms', { name: 'سهره الاصحاب' })).error.code).toBe('ROOM_NAME_TAKEN');
    expect((await b.as('post', '/rooms', { name: 'Night Talk' })).status).toBe(201);
    expect((await b.as('post', '/rooms', { name: 'night talk' })).error.code).toBe('ROOM_NAME_TAKEN');
    // Its own name again is fine; another room's is not.
    expect((await a.as('patch', `/rooms/${first.id}`, { name: 'سهرة الأصحاب', description: 'أهلًا' })).status).toBe(200);
    expect((await a.as('patch', `/rooms/${first.id}`, { name: 'Night Talk' })).error.code).toBe('ROOM_NAME_TAKEN');
    // Groups are private and may repeat names; the team may turn the rule off.
    await a.as('post', '/groups', { name: 'العيلة' });
    expect((await b.as('post', '/groups', { name: 'العيلة' })).status).toBe(201);
    await updateSettings({ rooms: { uniqueNames: false } });
    expect((await (await newUser('جميلة')).as('post', '/rooms', { name: 'Night Talk' })).status).toBe(201);
  });
});

describe('the creator\'s tools', () => {
  it('empties each list on its own, shows how many, and only for the creator', async () => {
    const owner = await newUser('المنشئ');
    const room = (await owner.as('post', '/rooms', { name: 'غرفة الأدوات' })).data;
    const people = [];
    for (let i = 0; i < 6; i += 1) { const u = await newUser(`عضو ${i}`); await u.as('post', `/rooms/${room.id}/join`); people.push(u); }
    await owner.as('put', `/rooms/${room.id}/members/${people[0].id}/role`, { role: 'super_admin' });
    await owner.as('put', `/rooms/${room.id}/members/${people[1].id}/role`, { role: 'admin' });
    await owner.as('put', `/rooms/${room.id}/members/${people[2].id}/role`, { role: 'moderator' });
    await owner.as('post', `/rooms/${room.id}/members/${people[3].id}/ban`, { hours: 0 });
    expect((await owner.as('get', `/rooms/${room.id}/lists`)).data).toEqual({ owners: 1, admins: 2, members: 2, bans: 1 });
    expect((await owner.as('get', `/rooms/${room.id}/members`, undefined, { query: { roles: 'admin,moderator' } })).data.items).toHaveLength(2);
    // A super admin is not the creator.
    expect((await people[0].as('post', `/rooms/${room.id}/clear`, { what: 'members' })).error.code).toBe('CREATOR_ONLY');
    expect((await people[0].as('get', `/rooms/${room.id}/lists`)).error.code).toBe('CREATOR_ONLY');

    expect((await owner.as('post', `/rooms/${room.id}/clear`, { what: 'admins' })).data.count).toBe(2);
    expect((await owner.as('post', `/rooms/${room.id}/clear`, { what: 'owners' })).data.count).toBe(1);
    expect((await owner.as('get', `/rooms/${room.id}/lists`)).data).toEqual({ owners: 0, admins: 0, members: 5, bans: 1 });
    expect((await owner.as('post', `/rooms/${room.id}/clear`, { what: 'bans' })).data.count).toBe(1);
    expect((await people[3].as('post', `/rooms/${room.id}/join`)).status).toBe(200);
    expect((await owner.as('post', `/rooms/${room.id}/clear`, { what: 'members' })).data.count).toBe(6);
    const view = (await owner.as('get', `/rooms/${room.id}`)).data;
    expect(view.memberCount).toBe(1);
    expect(view.me.role).toBe('owner');
    // They may come back on their own.
    expect((await people[4].as('post', `/rooms/${room.id}/join`)).status).toBe(200);
    const said = (await owner.as('get', `/rooms/${room.id}/messages`)).data.items.filter((m) => m.type === 'system').map((m) => m.system.key);
    expect(said).toEqual(expect.arrayContaining(['clear_admins', 'clear_owners', 'clear_bans', 'clear_members']));
  });

  it('starts the room over: roles, bans, messages and settings, but not its members or looks', async () => {
    const owner = await newUser('المنشئ');
    const room = (await owner.as('post', '/rooms', { name: 'غرفة تبدأ من جديد' })).data;
    const [a, b] = [await newUser('أحمد'), await newUser('بسام')];
    await a.as('post', `/rooms/${room.id}/join`); await b.as('post', `/rooms/${room.id}/join`);
    await owner.as('put', `/rooms/${room.id}/members/${a.id}/role`, { role: 'admin' });
    await owner.as('post', `/rooms/${room.id}/members/${b.id}/ban`, { hours: 0 });
    await owner.as('patch', `/rooms/${room.id}`, { description: 'وصف', locked: true, slowSeconds: 30 });
    await a.as('post', `/rooms/${room.id}/messages`, text('رسالة قديمة'));
    expect((await a.as('post', `/rooms/${room.id}/reset`, { confirm: 'RESET' })).error.code).toBe('CREATOR_ONLY');
    expect((await owner.as('post', `/rooms/${room.id}/reset`, { confirm: 'RESET' })).status).toBe(200);
    const view = (await owner.as('get', `/rooms/${room.id}`)).data;
    expect(view).toMatchObject({ name: 'غرفة تبدأ من جديد', description: '', locked: false, slowSeconds: 0, memberCount: 2 });
    expect((await owner.as('get', `/rooms/${room.id}/lists`)).data).toEqual({ owners: 0, admins: 0, members: 1, bans: 0 });
    const items = (await owner.as('get', `/rooms/${room.id}/messages`)).data.items;
    expect(items.map((m) => m.text)).not.toContain('رسالة قديمة');
    expect(items.at(-1).system.key).toBe('reset');
  });
});

describe('taking an item off', () => {
  it('stops using a room look from my items; the item stays mine', async () => {
    await seedCatalog();
    const owner = await newUser('صاحب');
    await give(owner, 5000);
    const room = (await owner.as('post', '/rooms', { name: 'غرفة لامعة' })).data;
    const p = await Catalog.products.findOne({ nameEn: 'Room: Gold frame' }).lean();
    const item = (await owner.as('post', `/store/products/${p._id}/purchase`, { idempotencyKey: key() })).data;
    await owner.as('put', `/rooms/${room.id}/theme`, { slot: 'frame', itemId: item.id });
    const mine = async () => (await owner.as('get', '/store/inventory')).data.items.find((i) => i.id === item.id);
    expect((await mine()).equipped).toEqual([`room:${room.id}`]);
    expect((await owner.as('delete', `/store/inventory/${item.id}/equip`)).status).toBe(200);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.frame).toBeNull();
    expect((await mine()).equipped).toEqual([]);
    // Someone else's id does nothing to my room.
    await owner.as('put', `/rooms/${room.id}/theme`, { slot: 'frame', itemId: item.id });
    await (await newUser('غريب')).as('delete', `/store/inventory/${item.id}/equip`);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.frame).not.toBeNull();
  });
});

describe('posts', () => {
  async function writer() {
    const a = await newUser('كاتب');
    await admin.as('post', '/admin/subscriptions/publishing', { userId: a.id, tier: 'creator', reason: 'تجربة' });
    return a;
  }

  it('an @username in a post or a comment tells that person', async () => {
    const a = await writer();
    const b = await newUser('بسمة', { username: 'basma_1' });
    const post = (await a.as('post', '/tweets', { text: 'شوفي ده يا @basma_1 #سمر' })).data;
    expect(post.hashtags).toEqual(['سمر']);
    const told = async () => (await b.as('get', '/notifications')).data.items.filter((n) => n.data?.event === 'mention').length;
    expect(await told()).toBe(1);
    await a.as('post', `/tweets/${post.id}/comments`, { text: 'وكمان @BASMA_1' });
    expect(await told()).toBe(2);
    expect((await a.as('get', '/users/by-username/@basma_1')).data.id).toBe(b.id);
    expect((await a.as('get', '/users/by-username/nobody_here')).error.code).toBe('USER_NOT_FOUND');
  });

  it('a public post goes to a friend in private, or into a room I am in now', async () => {
    const a = await writer();
    const b = await newUser('صاحبه');
    await befriend(a, b);
    const post = (await a.as('post', '/tweets', { text: 'منشور للمشاركة' })).data;
    expect((await a.as('post', `/tweets/${post.id}/share`, { userId: b.id })).status).toBe(200);
    const chat = await openChat(b, a);
    const last = (await b.as('get', `/chats/${chat.id}/messages`)).data.items.at(-1);
    expect(last).toMatchObject({ type: 'tweet', tweet: { id: post.id, text: 'منشور للمشاركة', author: { id: a.id } } });

    const room = (await b.as('post', '/rooms', { name: 'غرفة المشاركة' })).data;
    await a.as('post', `/rooms/${room.id}/join`);
    expect((await a.as('post', `/tweets/${post.id}/share`, { roomId: room.id })).error.code).toBe('NOT_IN_ROOM');
    expect((await a.as('get', '/tweets/share/rooms')).data).toEqual([]);
    const s = openSocket(a.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: room.id });
    expect((await a.as('get', '/tweets/share/rooms')).data.map((r) => r.id)).toEqual([room.id]);
    expect((await a.as('post', `/tweets/${post.id}/share`, { roomId: room.id })).status).toBe(200);
    const inRoom = (await b.as('get', `/rooms/${room.id}/messages`)).data.items.find((m) => m.type === 'tweet');
    expect(inRoom).toMatchObject({ type: 'tweet', tweet: { id: post.id } });
    // Not a post for friends only.
    const closed = (await a.as('post', '/tweets', { text: 'لأصحابي', audience: 'friends' })).data;
    expect((await a.as('post', `/tweets/${closed.id}/share`, { userId: b.id })).error.code).toBe('PRIVACY_RESTRICTED');
    expect(rooms.kind).toBe('room');
    s.socket.close(); await new Promise((r) => { setTimeout(r, 300); });
  });
});
