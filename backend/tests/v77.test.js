import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { befriend, newAdmin, newUser, reset, start, stop, updateSettings } from './helpers.js';
import { keyPair, seal } from './e2e-proto.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);
const key = () => crypto.randomUUID();

async function file(owner, kind) {
  const { Media } = await import('../src/modules/media/media.service.js');
  return String((await Media.create({ owner: owner.id, purpose: 'chat', kind, publicId: `samar/chat/${owner.id}/${key()}`, resourceType: kind === 'sealed' ? 'raw' : kind === 'image' ? 'image' : 'video', status: 'ready', url: 'https://res.cloudinary.com/x' }))._id);
}

describe('the team decides what may be sent where', () => {
  it('stops video in private chats only, encrypted ones too, and tells the app', async () => {
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    await befriend(a, b);
    const conv = (await a.as('post', '/chats', { userId: b.id })).data;
    await updateSettings({ send: { privateVideo: false } });
    const cfg = (await a.as('get', '/config')).data.features;
    expect(cfg.send.private).toEqual({ images: true, video: false, voice: true, files: true });
    expect(cfg.send.rooms.video).toBe(true);
    const plain = await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'video-0001', type: 'video', mediaId: await file(a, 'video') });
    expect(plain.error.code).toBe('SEND_OFF');
    expect((await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'image-0001', type: 'image', mediaId: await file(a, 'image') })).status).toBe(200);

    a.keys = keyPair(); b.keys = keyPair();
    await a.as('put', '/e2e/key', { key: a.keys.pub });
    await b.as('put', '/e2e/key', { key: b.keys.pub });
    const { sealed } = seal({ type: 'video' }, a.keys, [b.keys.pub, a.keys.pub]);
    // An encrypted file must say what it is, and the switch applies to it too.
    expect((await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-v-01', type: 'sealed', sealed, mediaId: await file(a, 'sealed') })).error.code).toBe('VALIDATION_ERROR');
    expect((await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-v-02', type: 'sealed', sealed, mediaId: await file(a, 'sealed'), sealedKind: 'video' })).error.code).toBe('SEND_OFF');
    expect((await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-v-03', type: 'sealed', sealed, mediaId: await file(a, 'sealed'), sealedKind: 'image' })).status).toBe(200);
  });

  it('stops files in rooms without touching groups or private chats', async () => {
    const a = await newUser('صاحب الغرفة');
    const room = (await a.as('post', '/rooms', { name: 'غرفة الملفات' })).data;
    await updateSettings({ send: { roomsFiles: false } });
    const { Media } = await import('../src/modules/media/media.service.js');
    const doc = await Media.create({ owner: a.id, purpose: 'chat', kind: 'document', publicId: `samar/chat/${a.id}/d.pdf`, resourceType: 'raw', status: 'ready', url: 'https://res.cloudinary.com/d.pdf' });
    expect((await a.as('post', `/rooms/${room.id}/messages`, { clientId: 'room-file-01', type: 'document', mediaId: String(doc._id) })).error.code).toBe('SEND_OFF');
    expect((await a.as('post', `/rooms/${room.id}/messages`, { clientId: 'room-text-01', type: 'text', text: 'كلام عادي' })).status).toBe(200);
  });
});

describe('posts', () => {
  it('wait the minutes the team chose between two posts, and can be turned off', async () => {
    const [admin, a] = [await newAdmin(), await newUser('ناشر')];
    await admin.as('post', '/admin/subscriptions/publishing', { userId: a.id, tier: 'creator', reason: 'تجربة' });
    await updateSettings({ tweets: { cooldownMinutes: 15 } });
    expect((await a.as('post', '/tweets', { text: 'أول منشور' })).status).toBe(201);
    const again = await a.as('post', '/tweets', { text: 'تاني على طول' });
    expect(again.error.code).toBe('TWEET_WAIT');
    expect(again.error.details.retryAfter).toBeGreaterThan(14 * 60);
    const { Tweet } = await import('../src/modules/tweets/tweets.js');
    await Tweet.collection.updateMany({}, { $set: { createdAt: new Date(Date.now() - 16 * 60_000) } });
    expect((await a.as('post', '/tweets', { text: 'بعد ربع ساعة' })).status).toBe(201);
    await updateSettings({ tweets: { enabled: false, cooldownMinutes: 0 } });
    expect((await a.as('post', '/tweets', { text: 'مقفول' })).error.code).toBe('TWEETS_OFF');
    expect((await a.as('get', '/config')).data.features.tweets).toEqual({ enabled: false, cooldownMinutes: 0 });
  });
});

describe('mentions in rooms', () => {
  it('finds members by name or username, and only they are told', async () => {
    const [a, b, c] = [await newUser('صاحب'), await newUser('بسمة علي'), await newUser('بسنت')];
    const room = (await a.as('post', '/rooms', { name: 'غرفة المنشن' })).data;
    await b.as('post', `/rooms/${room.id}/join`);
    const all = (await a.as('get', `/rooms/${room.id}/members`, null, { query: { q: 'بس' } })).data.items;
    const found = all.map((m) => m.user.id);
    expect(found).toEqual([b.id]); // بسنت is not in the room
    const byName = (await a.as('get', `/rooms/${room.id}/members`, null, { query: { q: `@${b.username.slice(0, 4)}` } })).data.items;
    expect(byName.map((m) => m.user.id)).toContain(b.id);
    const sent = await a.as('post', `/rooms/${room.id}/messages`, { clientId: 'mention-001', type: 'text', text: `أهلًا @${b.username}`, mentions: [b.id, c.id] });
    expect(sent.data.mentions).toEqual([b.id]);
    const { Notification } = await import('../src/modules/notifications/notifications.service.js');
    expect(await Notification.countDocuments({ user: b.id, kind: 'mention' })).toBe(1);
    expect(await Notification.countDocuments({ user: c.id, kind: 'mention' })).toBe(0);
  });
});

describe('uploaded frames, entrances and name charms', () => {
  it('carry their picture and sound to whoever wears them, also after a change', async () => {
    const [admin, u] = [await newAdmin(), await newUser('لابس')];
    const made = await admin.as('post', '/admin/catalog/products', { nameAr: 'إطار نار', nameEn: 'Fire frame', category: 'frames', kind: 'frame', price: 10, artUrl: 'https://res.cloudinary.com/x/raw/upload/fire.json' });
    expect(made.status).toBe(201);
    await admin.as('post', '/admin/wallet/adjust', { userId: u.id, amount: 100, reason: 'اختبار', idempotencyKey: key() });
    await u.as('post', `/store/products/${made.data.id}/purchase`, { idempotencyKey: key() });
    const item = (await u.as('get', '/store/inventory')).data.items[0];
    expect((await u.as('put', `/store/inventory/${item.id}/equip`, {})).status).toBe(200);
    const look = async () => (await u.as('get', `/users/${u.id}`)).data.look.items.frame;
    expect((await look()).art).toBe('https://res.cloudinary.com/x/raw/upload/fire.json');
    await admin.as('patch', `/admin/catalog/products/${made.data.id}`, { artUrl: 'https://res.cloudinary.com/x/image/upload/fire2.webp', soundUrl: 'https://res.cloudinary.com/x/video/upload/whoosh.m4a' });
    expect(await look()).toMatchObject({ art: 'https://res.cloudinary.com/x/image/upload/fire2.webp', sound: 'https://res.cloudinary.com/x/video/upload/whoosh.m4a' });
  });
});

describe('translation on our own server', () => {
  it('asks the translation service, keeps a short cache, and says when there is nothing to do', async () => {
    const http = await import('node:http');
    let asked = 0;
    const fake = http.createServer((req, res) => {
      let body = '';
      req.on('data', (c) => { body += c; });
      req.on('end', () => {
        asked += 1;
        const { q, target } = JSON.parse(body);
        const from = /[a-z]/i.test(q) ? 'en' : 'ar';
        res.setHeader('Content-Type', 'application/json');
        res.end(JSON.stringify({ translatedText: `[${target}] ${q}`, detectedLanguage: { language: from, confidence: 90 } }));
      });
    });
    await new Promise((r) => { fake.listen(0, r); });
    const { env } = await import('../src/config/env.js');
    const before = env.TRANSLATE_URL;
    env.TRANSLATE_URL = `http://127.0.0.1:${fake.address().port}`;
    try {
      const a = await newUser('مترجم');
      expect((await a.as('get', '/config')).data.features).toMatchObject({ translation: true, translateLanguages: expect.arrayContaining(['ar', 'en']) });
      expect((await a.as('post', '/tools/translate', { text: 'hello', to: 'ar' })).data).toEqual({ text: '[ar] hello', from: 'en' });
      await a.as('post', '/tools/translate', { text: 'hello', to: 'ar' });
      expect(asked).toBe(1); // the second time came from the cache
      expect((await a.as('post', '/tools/translate', { text: 'أهلًا', to: 'ar' })).data).toEqual({ text: 'أهلًا', from: 'ar' });
      expect((await a.as('post', '/tools/translate', { text: 'x', to: 'zz' })).error.code).toBe('VALIDATION_ERROR');
      await updateSettings({ translation: { enabled: false } });
      expect((await a.as('post', '/tools/translate', { text: 'hi', to: 'ar' })).error.code).toBe('TRANSLATE_NOT_CONFIGURED');
      expect((await a.as('get', '/config')).data.features.translation).toBe(false);
    } finally {
      env.TRANSLATE_URL = before;
      fake.close();
    }
  });
});
