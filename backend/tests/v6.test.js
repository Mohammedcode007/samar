import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { roomGrace } from '../src/realtime/index.js';
import snakes, { LADDERS, SNAKES } from '../src/modules/play/rules/snakes.js';
import { account, call, newAdmin, newDevice, newUser, openChat, openSocket, reset, start, stop, text , updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);
const key = () => crypto.randomUUID();
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

describe('rooms: members only, who is inside now', () => {
  it('shows a guest the door but never the messages', async () => {
    const [owner, guest] = [await newUser('صاحب'), await newUser('ضيف')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة السهر' })).data;
    await owner.as('post', `/rooms/${room.id}/messages`, text('سر الغرفة'));
    expect((await guest.as('get', `/rooms/${room.id}`)).data.name).toBe('غرفة السهر');
    expect((await guest.as('get', `/rooms/${room.id}/messages`)).error.code).toBe('NOT_MEMBER');
    expect((await guest.as('get', `/rooms/${room.id}/pinned`)).error.code).toBe('NOT_MEMBER');
    const s = openSocket(guest.token); await s.ready();
    expect((await s.ask('space:enter', { kind: 'room', id: room.id })).ok).toBe(false);
    await owner.as('post', `/rooms/${room.id}/messages`, text('ثاني'));
    expect(await s.silent('room:message:new')).toBe(true);
    await guest.as('post', `/rooms/${room.id}/join`);
    expect((await guest.as('get', `/rooms/${room.id}/messages`)).status).toBe(200);
  });

  it('counts the people with the room open, tells who came and went, and forgets whoever closes the app', async () => {
    const [owner, a, b] = [await newUser('صاحب'), await newUser('أحمد'), await newUser('بسمة')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة العد' })).data;
    for (const p of [a, b]) await p.as('post', `/rooms/${room.id}/join`);
    expect((await a.as('get', `/rooms/${room.id}`)).data).toMatchObject({ memberCount: 3, here: 0 });
    const so = openSocket(owner.token); await so.ready(); await so.ask('space:enter', { kind: 'room', id: room.id });
    const sa = openSocket(a.token); await sa.ready(); await sa.ask('space:enter', { kind: 'room', id: room.id });
    const came = await so.next('room:presence', (p) => p.in && p.user.id === a.id);
    expect(came.user.displayName).toBe('أحمد');
    expect((await so.next('room:here', (p) => p.count === 2)).id).toBe(room.id);
    await so.next('room:presence', (p) => p.user.id === owner.id); // my own arrival reaches me too
    // A second screen of the same person is not a second arrival.
    const sa2 = openSocket(a.token); await sa2.ready(); await sa2.ask('space:enter', { kind: 'room', id: room.id });
    expect(await so.silent('room:presence')).toBe(true);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.here).toBe(2);
    expect((await owner.as('get', `/rooms/${room.id}/online`)).data.count).toBe(2);
    // A connection that drops and comes back within the grace is not "went out … came in".
    roomGrace.ms = 1500;
    sa.socket.disconnect();
    const back = openSocket(a.token); await back.ready(); await back.ask('space:enter', { kind: 'room', id: room.id });
    await wait(1800);
    expect(await so.silent('room:presence')).toBe(true);
    // Gone for good: out after the grace.
    roomGrace.ms = 200;
    back.socket.disconnect(); sa2.socket.disconnect();
    expect((await so.next('room:presence', (p) => !p.in && p.user.id === a.id)).id).toBe(room.id);
    await wait(100);
    expect((await owner.as('get', `/rooms/${room.id}`)).data).toMatchObject({ here: 1, memberCount: 3 });
    // Whoever turns the line off is counted but not announced.
    await b.as('patch', '/users/me', { roomPresence: false });
    const sb = openSocket(b.token); await sb.ready(); await sb.ask('space:enter', { kind: 'room', id: room.id });
    expect(await so.silent('room:presence')).toBe(true);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.here).toBe(2);
    // Going out of the room empties the place at once.
    await b.as('post', `/rooms/${room.id}/exit`);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.here).toBe(1);
  });

  it('tells the whole room about a boost, once', async () => {
    await seedCatalog();
    const [owner, admin] = [await newUser('صاحب'), await newAdmin()];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة التعزيز' })).data;
    await admin.as('post', '/admin/wallet/adjust', { userId: owner.id, amount: 5000, reason: 'test coins', idempotencyKey: key() });
    const pack = (await owner.as('get', '/rooms/boost-packages')).data[0];
    const so = openSocket(owner.token); await so.ready(); await so.ask('space:enter', { kind: 'room', id: room.id });
    const body = { packageId: pack.id, idempotencyKey: key() };
    expect((await owner.as('post', `/rooms/${room.id}/boosts`, body)).status).toBe(200);
    expect((await owner.as('post', `/rooms/${room.id}/boosts`, body)).status).toBe(200);
    expect((await so.next('room:boosted')).user.id).toBe(owner.id);
    expect(await so.silent('room:boosted')).toBe(true);
    const lines = (await owner.as('get', `/rooms/${room.id}/messages`)).data.items.filter((m) => m.system?.key === 'boosted');
    expect(lines).toHaveLength(1);
    expect(lines[0].system).toMatchObject({ byName: 'صاحب', value: { hours: pack.hours } });
  });
});

describe('one owner for every name', () => {
  const join = (username, displayName) => call('post', '/auth/register', { body: account({ username, displayName, device: newDevice().info }) });
  it('keeps usernames and display names apart from each other, however they are written', async () => {
    expect((await join('sara.k', 'Sara K')).status).toBe(201);
    expect((await join('sarak', 'سمر')).error.code).toBe('USERNAME_TAKEN'); // someone's username, without the dot
    expect((await join('sara.k2', '𝓢𝓪𝓻𝓪 𝓚')).error.code).toBe('NAME_TAKEN'); // someone's name, styled
    await updateSettings({ registration: { renamePrice: 0, renamesPerMonth: 10 } });
    const other = await newUser('هدى', { username: 'hoda1' });
    expect((await other.as('patch', '/users/me', { displayName: 'SARA.K' })).error.code).toBe('NAME_TAKEN');
    expect((await other.as('put', '/users/me/username', { username: 'sara_k' })).error.code).toBe('USERNAME_LOCKED');
    // A name given up is free for the next person.
    const first = await newUser('ريم', { username: 'reem.one' });
    await first.as('patch', '/users/me', { displayName: 'ريم الجديدة' });
    expect((await other.as('patch', '/users/me', { displayName: 'ريم' })).status).toBe(200);
    expect((await first.as('patch', '/users/me', { displayName: 'ريم' })).error.code).toBe('NAME_TAKEN');
    // My own name may be saved again, and my username and name may be the same.
    expect((await other.as('patch', '/users/me', { displayName: 'ريم', bio: 'مرحبا' })).status).toBe(200);
    expect((await join('nour', 'Nour')).status).toBe(201);
  });
});

describe('privacy and messages to someone away', () => {
  it('keeps a message for someone who is away, unless they blocked me', async () => {
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    const chat = await openChat(a, b);
    await a.as('post', `/chats/${chat.id}/messages`, text('لما تفتح'));
    const list = (await b.as('get', '/chats')).data.items;
    expect(list[0]).toMatchObject({ unread: 1, lastMessage: { text: 'لما تفتح' } });
    await b.as('put', `/social/blocks/${a.id}`);
    expect((await a.as('post', `/chats/${chat.id}/messages`, text('تاني'))).error.code).toBe('PRIVACY_RESTRICTED');
  });

  it('hides read ticks both ways, and typing when asked', async () => {
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    const chat = await openChat(a, b);
    const m = (await a.as('post', `/chats/${chat.id}/messages`, text('أهلا'))).data;
    const sa = openSocket(a.token); await sa.ready();
    const sb = openSocket(b.token); await sb.ready();
    await sb.ask('message:read', { conversationId: chat.id, seq: m.seq });
    expect((await sa.next('message:receipt')).kind).toBe('read');
    expect((await a.as('get', '/chats')).data.items[0].peerReadSeq).toBe(m.seq);
    await a.as('patch', '/users/me', { readReceipts: false });
    expect((await a.as('get', '/chats')).data.items[0].peerReadSeq).toBeNull(); // I hide mine, so I see nobody's
    const m2 = (await a.as('post', `/chats/${chat.id}/messages`, text('تاني'))).data;
    await sb.ask('message:read', { conversationId: chat.id, seq: m2.seq });
    expect(await sa.silent('message:receipt')).toBe(true);
    await b.as('patch', '/users/me', { showTyping: false });
    await sb.ask('typing:set', { conversationId: chat.id, typing: true });
    expect(await sa.silent('typing:update')).toBe(true);
    expect((await b.as('get', '/users/me')).data).toMatchObject({ showTyping: false, roomPresence: true });
  });
});

describe('snakes and ladders', () => {
  const ctx = (rolls) => ({ now: 0, int: () => rolls.shift() });
  it('climbs ladders, slides down snakes, walks back past 100 and ends on 100', () => {
    const s = snakes.start(['a', 'b'], {}, { now: 0, int: () => 0 });
    expect(s.turn).toBe(0);
    snakes.act(s, 'a', { type: 'roll' }, ctx([0])); // a 1: the ladder to 38
    expect(s.last).toMatchObject({ kind: 'move', from: 0, to: 1, end: LADDERS[1], via: 'ladder' });
    expect(() => snakes.act(s, 'a', { type: 'roll' }, ctx([0]))).toThrow();
    snakes.tick(s, ctx([]));
    s.players[1].at = 10;
    snakes.act(s, 'b', { type: 'roll' }, ctx([5])); // b 16: a snake down to 6
    expect(s.players[1].at).toBe(SNAKES[16]);
    snakes.tick(s, ctx([]));
    s.players[0].at = 97;
    snakes.act(s, 'a', { type: 'roll' }, ctx([4])); // 97 + 5 walks back to 98, a snake
    expect(s.last).toMatchObject({ to: 98, end: SNAKES[98] });
    snakes.tick(s, ctx([]));
    snakes.tick(s, ctx([0])); // b is away: the server throws for b
    expect(s.players[1].misses).toBe(1);
    snakes.tick(s, ctx([]));
    s.players[0].at = 94;
    snakes.act(s, 'a', { type: 'roll' }, ctx([5]));
    expect(s.phase).toBe('over');
    expect(snakes.result(s)[0]).toMatchObject({ user: 'a', place: 1 });
  });

  it('plays a full table in a room', async () => {
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    const room = (await a.as('post', '/rooms', { name: 'غرفة الثعبان' })).data;
    await b.as('post', `/rooms/${room.id}/join`);
    const g = (await a.as('post', `/games/room/${room.id}`, { game: 'snakes', options: {} })).data;
    await b.as('post', `/games/${g.id}/join`);
    const live = (await a.as('post', `/games/${g.id}/start`)).data;
    const who = live.view.players[live.view.turn].user === a.id ? a : b;
    const next = (await who.as('post', `/games/${g.id}/act`, { type: 'roll' })).data;
    expect(next.view.dice).toBeGreaterThan(0);
    expect(next.last).toMatchObject({ kind: 'move' });
  });
});

describe('calls in a private chat', () => {
  it('rings friends only by default, answers, hangs up and writes it in the chat', async () => {
    const { env } = await import('../src/config/env.js');
    Object.assign(env, { LIVEKIT_URL: 'wss://lk.test', LIVEKIT_API_KEY: 'key', LIVEKIT_API_SECRET: 'secret-secret-secret-secret-secret' });
    const { befriend } = await import('./helpers.js');
    const { expireCalls } = await import('../src/modules/chats/calls.js');
    const [a, b, c] = [await newUser('أحمد'), await newUser('بسمة'), await newUser('كريم')];
    expect((await a.as('post', '/calls', { userId: b.id })).error.code).toBe('CALL_NOT_ALLOWED');
    await befriend(a, b);
    const sb = openSocket(b.token); await sb.ready();
    const rung = await a.as('post', '/calls', { userId: b.id });
    expect(rung.status).toBe(201);
    expect(rung.data).toMatchObject({ url: 'wss://lk.test', call: { status: 'ringing', outgoing: true } });
    expect((await sb.next('call:incoming')).peer.id).toBe(a.id);
    // Someone else cannot ring a person who is already in a call.
    await c.as('patch', '/users/me/privacy', { calls: 'everyone' });
    await b.as('patch', '/users/me/privacy', { calls: 'everyone' });
    expect((await c.as('post', '/calls', { userId: b.id })).error.code).toBe('CALL_BUSY');
    expect((await a.as('post', `/calls/${rung.data.call.id}/accept`)).error.code).toBe('FORBIDDEN');
    const took = await b.as('post', `/calls/${rung.data.call.id}/accept`);
    expect(took.data.call.status).toBe('active');
    expect(typeof took.data.token).toBe('string');
    await a.as('post', `/calls/${rung.data.call.id}/end`);
    expect((await b.as('get', `/calls/${rung.data.call.id}`)).data.status).toBe('ended');
    const lines = (await a.as('get', `/chats/${rung.data.call.conversationId}/messages`)).data.items.filter((m) => m.system?.key === 'call');
    expect(lines[0].system.value.status).toBe('ended');
    // Nobody answers: a missed call, and a notice for the one who missed it.
    const again = await a.as('post', '/calls', { userId: b.id });
    await expireCalls(new Date(Date.now() + 60_000));
    expect((await a.as('get', `/calls/${again.data.call.id}`)).data.status).toBe('missed');
    expect((await b.as('get', '/notifications')).data.items.some((n) => n.kind === 'call')).toBe(true);
    await b.as('patch', '/users/me/privacy', { calls: 'nobody' });
    expect((await a.as('post', '/calls', { userId: b.id })).error.code).toBe('CALL_NOT_ALLOWED');
  });
});

describe('help speaks the language of the question', () => {
  it('answers Arabic to Arabic, and a number in the language of the list', async () => {
    const { teamAccount } = await import('../src/scripts/accounts.js');
    const { forgetAgents } = await import('../src/modules/growth/help.js');
    await seedCatalog();
    const team = await teamAccount({ role: 'support', username: 'samar.merchant', email: 'merchant@samar.app', name: 'خدمة عملاء سمر' });
    forgetAgents();
    const u = await newUser('سائل');
    await u.as('patch', '/users/me', { lang: 'en' });
    const merchant = (await u.as('get', '/help')).data.account;
    const chat = await openChat(u, merchant);
    const last = async () => { await wait(150); return (await u.as('get', `/chats/${chat.id}/messages`)).data.items[0].text; };
    await u.as('post', `/chats/${chat.id}/messages`, text('مساعدة'));
    expect(await last()).toMatch(/أهلًا بك في سمر/);
    await u.as('post', `/chats/${chat.id}/messages`, text('2'));
    expect(await last()).toMatch(/الغرف/);
    await u.as('post', `/chats/${chat.id}/messages`, text('help'));
    expect(await last()).toMatch(/Welcome to Samar/);
    expect(team.username).toBe('samar.merchant');
  });
});
