import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { Conversation, Message } from '../src/modules/chats/chat.models.js';
import { purgeExpired } from '../src/modules/chats/chat.service.js';
import { Media } from '../src/modules/media/media.service.js';
import { befriend, newUser, openChat, openSocket, reset, start, stop, text, updateSettings } from './helpers.js';

beforeAll(start);
afterAll(stop);

let a; let b; let c; let chat;
beforeEach(async () => {
  await reset();
  [a, b, c] = [await newUser('علي'), await newUser('منى'), await newUser('غريب')];
  chat = await openChat(a, b);
});
const send = async (who, value, extra) => (await who.as('post', `/chats/${chat.id}/messages`, text(value, extra))).data;
const list = async (who, query) => (await who.as('get', `/chats/${chat.id}/messages`, undefined, { query })).data;
const conv = async (who) => (await who.as('get', `/chats/${chat.id}`)).data;

describe('sending', () => {
  it('delivers live, after the message is saved', async () => {
    const [sa, sb] = [openSocket(a.token), openSocket(b.token)];
    await Promise.all([sa.ready(), sb.ready()]);
    const ack = await sa.ask('message:send', { conversationId: chat.id, message: text('أهلًا 👋', { style: { bold: true, color: '#ff0000' } }) });
    expect(ack.ok).toBe(true);
    expect(await Message.exists({ _id: ack.data.id })).toBeTruthy();
    const got = await sb.next('message:new');
    expect(got.message).toMatchObject({ text: 'أهلًا 👋', seq: 1, senderId: a.id, style: { bold: true, color: '#ff0000' } });
    expect(await conv(b)).toMatchObject({ unread: 1, lastMessage: { text: 'أهلًا 👋' } });
  });
  it('a retry with the same clientId never makes a second message, even in parallel', async () => {
    const same = text('مرة واحدة');
    const res = await Promise.all(Array.from({ length: 6 }, () => a.as('post', `/chats/${chat.id}/messages`, same)));
    expect(new Set(res.map((r) => r.data.id)).size).toBe(1);
    expect(await Message.countDocuments()).toBe(1);
    expect((await conv(b)).unread).toBe(1);
  });
  it('parallel messages from both sides get distinct consecutive order numbers', async () => {
    await Promise.all(Array.from({ length: 20 }, (_, i) => send(i % 2 ? a : b, `m${i}`)));
    const seqs = (await list(a, { limit: 100 })).items.map((m) => m.seq).sort((x, y) => x - y);
    expect(seqs).toEqual(Array.from({ length: 20 }, (_, i) => i + 1));
    expect((await conv(a)).unread).toBe(10);
  });
  it('opening the same chat from both sides gives one conversation', async () => {
    const res = await Promise.all([openChat(a, c), openChat(c, a), openChat(a, c)]);
    expect(new Set(res.map((r) => r.id)).size).toBe(1);
  });
  it('validates types and limits', async () => {
    const post = (m) => a.as('post', `/chats/${chat.id}/messages`, m);
    expect((await post(text('   '))).status).toBe(400);
    expect((await post({ ...text('x'), type: 'image' })).status).toBe(400);
    expect((await post({ ...text('x'), type: 'system' })).status).toBe(400);
    expect((await post(text('x'.repeat(4001)))).status).toBe(400);
    expect((await post({ ...text(''), type: 'location', location: { lat: 27.18, lng: 31.18, label: 'أسيوط' } })).data.location.label).toBe('أسيوط');
    expect((await post({ ...text(''), type: 'contact', contactId: c.id })).data.contact.displayName).toBe('غريب');
    await updateSettings({ messages: { perMinute: 5 } });
    const burst = [];
    for (let i = 0; i < 5; i += 1) burst.push((await post(text('spam'))).status);
    expect(burst).toContain(429);
  });
  it('replies quote only a message from the same chat', async () => {
    const first = await send(a, 'الأصل');
    expect((await send(b, 'رد', { replyTo: first.id })).replyTo).toMatchObject({ text: 'الأصل', senderId: a.id });
    const other = await openChat(a, c);
    const res = await a.as('post', `/chats/${other.id}/messages`, text('leak?', { replyTo: first.id }));
    expect(res.status).toBe(404);
  });
});

describe('authorization', () => {
  it('an outsider can do nothing with the chat', async () => {
    const m = await send(a, 'خاص');
    const tries = [
      ['get', `/chats/${chat.id}`], ['get', `/chats/${chat.id}/messages`], ['get', `/chats/${chat.id}/pinned`], ['get', `/chats/${chat.id}/media`],
      ['post', `/chats/${chat.id}/messages`, text('hi')], ['patch', `/chats/${chat.id}/messages/${m.id}`, { text: 'x' }],
      ['post', `/chats/${chat.id}/messages/delete`, { messageIds: [m.id], scope: 'me' }], ['put', `/chats/${chat.id}/messages/${m.id}/reaction`, { emoji: '👍' }],
      ['put', `/chats/${chat.id}/messages/${m.id}/pin`, { pinned: true }], ['post', `/chats/${chat.id}/read`, { seq: 1 }], ['delete', `/chats/${chat.id}`],
      ['put', `/chats/${chat.id}/disappearing`, { seconds: 60 }], ['post', `/chats/${chat.id}/forward`, { messageIds: [m.id], to: [chat.id] }],
      ['post', '/reports', { targetType: 'message', targetId: m.id, reason: 'spam' }],
    ];
    for (const [method, path, body] of tries) expect([path, (await c.as(method, path, body)).status]).toEqual([path, 404]);
    expect((await c.as('get', '/chats/search', undefined, { query: { q: 'خاص' } })).data.items).toHaveLength(0);
    const sc = openSocket(c.token); await sc.ready();
    for (const [event, payload] of [['message:send', { conversationId: chat.id, message: text('x') }], ['message:read', { conversationId: chat.id, seq: 1 }], ['typing:set', { conversationId: chat.id, typing: true }]]) {
      expect((await sc.ask(event, payload)).error.code).toBe('NOT_FOUND');
    }
  });
  it('a message id from another chat cannot be reached through mine', async () => {
    const secret = await send(a, 'سر');
    const mine = await openChat(c, a);
    for (const [method, path, body] of [['put', 'pin', { pinned: true }], ['put', 'reaction', { emoji: '👍' }]]) {
      expect((await c.as(method, `/chats/${mine.id}/messages/${secret.id}/${path}`, body)).status).toBe(404);
    }
    expect((await c.as('post', `/chats/${mine.id}/forward`, { messageIds: [secret.id], to: [mine.id] })).status).toBe(404);
  });
  it('respects who may message, at every message', async () => {
    await b.as('patch', '/users/me/privacy', { messages: 'friends' });
    expect((await a.as('post', `/chats/${chat.id}/messages`, text('hi'))).error.code).toBe('PRIVACY_RESTRICTED');
    await befriend(a, b);
    expect((await a.as('post', `/chats/${chat.id}/messages`, text('hi'))).status).toBe(200);
    await b.as('put', `/social/blocks/${a.id}`);
    expect((await a.as('post', `/chats/${chat.id}/messages`, text('hi'))).error.code).toBe('PRIVACY_RESTRICTED');
  });
  it('sockets need a live session and end when it is revoked', async () => {
    const bad = openSocket('nope');
    await expect(bad.ready()).rejects.toThrow('UNAUTHENTICATED');
    const s = openSocket(a.token); await s.ready();
    await a.as('post', '/auth/logout');
    await s.closed();
    await expect(openSocket(a.token).ready()).rejects.toThrow('SESSION_REVOKED');
  });
  it('malformed socket events get an error, not a crash', async () => {
    const s = openSocket(a.token); await s.ready();
    for (const payload of [null, 5, {}, { conversationId: { $ne: null } }]) expect((await s.ask('message:send', payload)).error.code).toBe('VALIDATION_ERROR');
    expect((await s.ask('presence:watch', { userIds: [] })).ok).toBe(true);
  });
});

describe('receipts and typing', () => {
  it('moves delivered and read forward only, and clears unread', async () => {
    for (const t of ['1', '2', '3']) await send(a, t);
    const [sa, sb] = [openSocket(a.token), openSocket(b.token)];
    await Promise.all([sa.ready(), sb.ready()]);
    await sb.ask('message:delivered', { conversationId: chat.id, seq: 3 });
    expect(await sa.next('message:receipt')).toMatchObject({ kind: 'delivered', seq: 3 });
    expect((await sb.ask('message:read', { conversationId: chat.id, seq: 2 })).data).toEqual({ seq: 2, unread: 1 });
    expect((await sb.ask('message:read', { conversationId: chat.id, seq: 999 })).data).toEqual({ seq: 3, unread: 0 });
    await sb.ask('message:read', { conversationId: chat.id, seq: 1 });
    expect(await conv(a)).toMatchObject({ peerReadSeq: 3, peerDeliveredSeq: 3 });
  });
  it('hides read receipts when that person turned them off', async () => {
    await b.as('patch', '/users/me', { readReceipts: false });
    await send(a, 'x');
    const sa = openSocket(a.token); await sa.ready();
    await b.as('post', `/chats/${chat.id}/read`, { seq: 1 });
    expect(await sa.silent('message:receipt')).toBe(true);
    expect((await conv(a)).peerReadSeq).toBeNull();
  });
  it('shows typing to the other side only', async () => {
    const [sa, sb] = [openSocket(a.token), openSocket(b.token)];
    await Promise.all([sa.ready(), sb.ready()]);
    await sa.ask('typing:set', { conversationId: chat.id, typing: true });
    expect(await sb.next('typing:update')).toMatchObject({ userId: a.id, typing: true });
    expect(await sa.silent('typing:update', 100)).toBe(true);
  });
});

describe('editing, deleting, reacting, pinning', () => {
  it('only the sender edits, and only in time', async () => {
    const m = await send(a, 'قديم');
    expect((await b.as('patch', `/chats/${chat.id}/messages/${m.id}`, { text: 'x' })).status).toBe(403);
    expect((await a.as('patch', `/chats/${chat.id}/messages/${m.id}`, { text: 'جديد' })).data).toMatchObject({ text: 'جديد', edited: true });
    await updateSettings({ messages: { editWindowMinutes: 0 } });
    expect((await a.as('patch', `/chats/${chat.id}/messages/${m.id}`, { text: 'x' })).error.code).toBe('EDIT_WINDOW_PASSED');
  });
  it('delete for me hides one side; for everyone erases the content', async () => {
    const [m1, m2] = [await send(a, 'واحد'), await send(a, 'اتنين')];
    const del = (who, ids, scope) => who.as('post', `/chats/${chat.id}/messages/delete`, { messageIds: ids, scope });
    await del(b, [m1.id], 'me');
    expect((await list(b)).items.map((m) => m.text)).toEqual(['اتنين']);
    expect((await list(a)).items).toHaveLength(2);
    expect((await del(b, [m2.id], 'everyone')).status).toBe(403);
    expect((await del(a, [m2.id], 'everyone')).status).toBe(200);
    expect((await list(a)).items[0]).toMatchObject({ deleted: true, text: '' });
    expect((await Message.findById(m2.id).lean()).text).toBe('');
    expect((await conv(b)).unread).toBe(0);
  });
  it('one reaction per person; null removes it', async () => {
    const m = await send(a, 'x');
    const react = (who, emoji) => who.as('put', `/chats/${chat.id}/messages/${m.id}/reaction`, { emoji });
    await Promise.all([react(a, '👍'), react(b, '❤️')]);
    expect((await react(b, '😂')).data.reactions).toHaveLength(2);
    expect((await react(b, null)).data.reactions).toEqual([{ userId: a.id, emoji: '👍' }]);
    expect((await react(b, 'hello')).status).toBe(400);
  });
  it('pins up to the limit', async () => {
    await updateSettings({ messages: { maxPinned: 1 } });
    const [m1, m2] = [await send(a, '1'), await send(b, '2')];
    const pin = (m, pinned) => b.as('put', `/chats/${chat.id}/messages/${m.id}/pin`, { pinned });
    expect((await pin(m1, true)).status).toBe(200);
    expect((await pin(m2, true)).error.code).toBe('PIN_LIMIT');
    expect((await a.as('get', `/chats/${chat.id}/pinned`)).data).toHaveLength(1);
  });
});

describe('history', () => {
  it('pages up, and catches up after a reconnect', async () => {
    for (let i = 1; i <= 7; i += 1) await send(a, `m${i}`);
    const p1 = await list(b, { limit: 3 });
    expect([p1.items.map((m) => m.seq), p1.hasMore]).toEqual([[7, 6, 5], true]);
    const p2 = await list(b, { limit: 10, before: 5 });
    expect([p2.items.map((m) => m.seq), p2.hasMore]).toEqual([[4, 3, 2, 1], false]);
    expect((await list(b, { after: 5 })).items.map((m) => m.seq)).toEqual([6, 7]);
  });
  it('clearing hides old messages for me until something new arrives', async () => {
    await send(a, 'قديم');
    await b.as('delete', `/chats/${chat.id}`);
    expect((await b.as('get', '/chats')).data.items).toHaveLength(0);
    expect((await a.as('get', '/chats')).data.items).toHaveLength(1);
    await send(a, 'جديد');
    expect((await b.as('get', '/chats')).data.items).toHaveLength(1);
    expect((await list(b)).items.map((m) => m.text)).toEqual(['جديد']);
    expect((await b.as('get', '/chats/search', undefined, { query: { q: 'قديم' } })).data.items).toHaveLength(0);
  });
  it('archive, pin and mute are personal; a new message unarchives', async () => {
    await send(a, 'x');
    await b.as('patch', `/chats/${chat.id}`, { archived: true, mutedUntil: new Date(Date.now() + 1e6).toISOString() });
    expect((await b.as('get', '/chats')).data.items).toHaveLength(0);
    expect((await b.as('get', '/chats', undefined, { query: { view: 'archived' } })).data.items).toHaveLength(1);
    expect((await a.as('get', '/chats')).data.items[0].archived).toBe(false);
    await send(a, 'y');
    expect((await b.as('get', '/chats')).data.items).toHaveLength(1);
    expect((await b.as('get', '/chats/unread-count')).data.messages).toBe(0); // muted
  });
  it('the list pages through every chat once', async () => {
    for (let i = 0; i < 5; i += 1) {
      const u = await newUser(`user${i}`);
      const x = await openChat(a, u);
      await a.as('post', `/chats/${x.id}/messages`, text('hi'));
    }
    const ids = []; let cursor;
    do {
      const { data } = await a.as('get', '/chats', undefined, { query: { limit: 2, ...(cursor && { cursor }) } });
      ids.push(...data.items.map((x) => x.id)); cursor = data.nextCursor;
    } while (cursor);
    expect([ids.length, new Set(ids).size]).toEqual([5, 5]);
    expect((await a.as('get', '/chats', undefined, { query: { cursor: 'garbage' } })).status).toBe(400);
  });
  it('search ignores diacritics and hamza forms', async () => {
    await send(a, 'أَهْلًا يا إبراهيم');
    const find = async (q) => (await b.as('get', '/chats/search', undefined, { query: { q } })).data.items.length;
    expect([await find('اهلا'), await find('ابراهيم'), await find('zz')]).toEqual([1, 1, 0]);
  });
});

describe('attachments, forwarding, disappearing', () => {
  const file = (owner, kind = 'image') => Media.create({ owner: owner.id, purpose: 'chat', kind, publicId: `p${Math.random()}`, resourceType: 'image', status: 'ready', url: 'https://res/x', bytes: 10 });

  it('sends only my own ready file of the right kind, and keeps a forwarded file alive', async () => {
    const mine = await file(a); const voice = await file(a, 'audio');
    const post = (who, type, media) => who.as('post', `/chats/${chat.id}/messages`, { ...text(''), type, mediaId: String(media._id) });
    expect((await post(b, 'image', mine)).error.code).toBe('MEDIA_INVALID');
    expect((await post(a, 'video', mine)).error.code).toBe('MEDIA_INVALID');
    expect((await post(a, 'voice', voice)).data.media.kind).toBe('audio');
    const m = (await post(a, 'image', mine)).data;
    const other = await openChat(a, c);
    expect((await a.as('post', `/chats/${chat.id}/forward`, { messageIds: [m.id], to: [other.id] })).data.sent).toBe(1);
    expect((await c.as('get', `/chats/${other.id}/messages`)).data.items[0]).toMatchObject({ forwarded: true, media: { kind: 'image' } });
    expect((await Media.findById(mine._id)).refs).toBe(2);
    await a.as('post', `/chats/${chat.id}/messages/delete`, { messageIds: [m.id], scope: 'everyone' });
    expect((await Media.findById(mine._id)).refs).toBe(1);
    expect((await b.as('get', `/chats/${chat.id}/media`)).data.items).toHaveLength(0);
  });
  it('a failed send leaves no trace', async () => {
    const pending = await Media.create({ owner: a.id, purpose: 'chat', kind: 'image', publicId: 'pend', resourceType: 'image' });
    expect((await a.as('post', `/chats/${chat.id}/messages`, { ...text(''), type: 'image', mediaId: String(pending._id) })).status).toBe(422);
    expect(await Conversation.findById(chat.id).lean()).toMatchObject({ lastSeq: 0 });
  });
  it('disappearing messages vanish on time, with their file', async () => {
    await a.as('put', `/chats/${chat.id}/disappearing`, { seconds: 60 });
    const media = await file(a);
    const m = (await a.as('post', `/chats/${chat.id}/messages`, { ...text('مؤقت'), type: 'image', mediaId: String(media._id) })).data;
    expect(new Date(m.expiresAt) - new Date(m.createdAt)).toBeGreaterThan(59_000);
    expect(await purgeExpired()).toBe(0);
    // Hidden from reads at once, even before the job runs.
    await Message.updateOne({ _id: m.id }, { expiresAt: new Date(Date.now() - 1) });
    expect((await list(b)).items.map((x) => x.type)).toEqual(['system']);
    expect(await purgeExpired()).toBe(1);
    expect((await Media.findById(media._id)).refs).toBe(0);
    expect((await conv(b)).unread).toBe(0);
  });
});
