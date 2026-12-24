import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { befriend, newAdmin, newUser, reset, start, stop, updateSettings } from './helpers.js';
import { keyPair, open, seal } from './e2e-proto.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);

async function pair() {
  const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
  await befriend(a, b);
  a.keys = keyPair(); b.keys = keyPair();
  expect((await a.as('put', '/e2e/key', { key: a.keys.pub })).data).toEqual({ id: a.keys.id, changed: false });
  await b.as('put', '/e2e/key', { key: b.keys.pub });
  const conv = (await a.as('post', '/chats', { userId: b.id })).data;
  return { a, b, conv };
}

// Made by the phones' own code (mobile-app/lib/core/e2e.dart); the server's copy must keep opening it.
const FROM_DART = {"aSeed": "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA", "bSeed": "yMfGxcTDwsHAv769vLu6ubi3trW0s7KxsK-urayrqqk", "aPub": "B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9_AsrhtHHw", "bPub": "ja_P7q6QRe6aeNeKmfzzLneB5EHrBzCWw0K44tzDthI", "sealed": {"v": 1, "s": "qqj_9wO1CyKX9Pbh", "e": "woc0IrGYVXNOFjKEsainCndRNpLNtSbA6VSlTc_QlVk", "n": "JwRQ0OI7A983z5T-", "c": "2TxocZH-uMM9ZCBynagIVY5jyswIZssZPM7-55XFcul0BfgTYoBvHhV1kOH7LYkvNv6XVnjIvA6rxTA68mPH1kI", "to": [{"k": "_IpUnLkbW4lzTk-k", "n": "moiohDT_HSylZIUc", "w": "g7ACAYzDyiBj8woN0xxzi5P1adLw6wRXRZgiVIk4HeHE-0zDAVM-zfwDis5Dygz9"}, {"k": "qqj_9wO1CyKX9Pbh", "n": "ltiDy0dauzAXV33V", "w": "UAjR3s15i_NOIxPVHlJCcCYrHSaVboq0BwPb1cqNn7IBUzltlcOFTfZ9csz9m7L_"}]}, "key": "x01kQLOEY51oaU0ryab1TtXv2AwowUVvMDovU7TOPsY"};

describe('encrypted private chats', () => {
  it('reads exactly what the phones write', async () => {
    const { openWithKey } = await import('../src/modules/chats/e2e.js');
    const b = keyPair(Buffer.from(FROM_DART.bSeed, 'base64url'));
    expect(b.pub).toBe(FROM_DART.bPub);
    expect(open(FROM_DART.sealed, b, FROM_DART.aPub)).toEqual({ type: 'text', text: 'من موبايل سمر' });
    expect(openWithKey(FROM_DART.sealed, FROM_DART.key).text).toBe('من موبايل سمر');
  });

  it('carries a message the server cannot read, and the other phone opens it', async () => {
    const { a, b, conv } = await pair();
    const { sealed } = seal({ type: 'text', text: 'سر بيننا' }, a.keys, [b.keys.pub, a.keys.pub]);
    const sent = await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0001', type: 'sealed', sealed });
    expect(sent.status).toBe(200);
    expect(sent.data).toMatchObject({ type: 'sealed', text: '' });
    expect(JSON.stringify(sent.data)).not.toContain('سر');

    const got = (await b.as('get', `/chats/${conv.id}/messages`)).data.items[0];
    expect(open(got.sealed, b.keys, a.keys.pub)).toEqual({ type: 'text', text: 'سر بيننا' });
    expect(open(got.sealed, a.keys, a.keys.pub).text).toBe('سر بيننا'); // the sender reads it back too

    // Nothing readable next to it, and the push says nothing.
    const bad = await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0002', type: 'sealed', sealed, text: 'hi' });
    expect(bad.error.code).toBe('VALIDATION_ERROR');
    const list = (await b.as('get', '/chats')).data.items[0];
    expect(list.lastMessage.sealed).toEqual(got.sealed);

    // Edited with a new encrypted text only.
    const next = seal({ type: 'text', text: 'اتعدلت' }, a.keys, [b.keys.pub, a.keys.pub]).sealed;
    expect((await a.as('patch', `/chats/${conv.id}/messages/${got.id}`, { text: 'plain' })).error.code).toBe('VALIDATION_ERROR');
    const edited = await a.as('patch', `/chats/${conv.id}/messages/${got.id}`, { sealed: next });
    expect(edited.data.edited).toBe(true);
    expect(open(edited.data.sealed, b.keys, a.keys.pub).text).toBe('اتعدلت');
  });

  it('refuses a message made for an old key, so nobody gets what they cannot open', async () => {
    const { a, b, conv } = await pair();
    const old = b.keys;
    b.keys = keyPair();
    expect((await b.as('put', '/e2e/key', { key: b.keys.pub })).data.changed).toBe(true);
    const stale = seal({ type: 'text', text: 'x' }, a.keys, [old.pub, a.keys.pub]).sealed;
    const refused = await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0003', type: 'sealed', sealed: stale });
    expect(refused.status).toBe(409);
    expect(refused.error.code).toBe('E2E_KEY_CHANGED');
    const keys = (await a.as('get', `/e2e/keys/${b.id}`)).data;
    expect(keys.current.id).toBe(b.keys.id);
    expect(keys.keys.map((k) => k.id)).toEqual([old.id, b.keys.id]); // old messages can still be opened with the old one

    // Someone with an older app has no key: the phone sends without encryption instead.
    const c = await newUser('قديم');
    await befriend(a, c);
    const conv2 = (await a.as('post', '/chats', { userId: c.id })).data;
    const none = await a.as('post', `/chats/${conv2.id}/messages`, { clientId: 'sealed-0004', type: 'sealed', sealed: seal({ text: 'x' }, a.keys, [a.keys.pub]).sealed });
    expect(none.error.code).toBe('E2E_NO_KEY');
    // And the sender must use their own current key.
    const fake = keyPair();
    const wrong = seal({ text: 'x' }, fake, [b.keys.pub, fake.pub]).sealed;
    expect((await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0005', type: 'sealed', sealed: wrong })).error.code).toBe('E2E_KEY_CHANGED');
  });

  it('takes an encrypted file, and a view-once one is forgotten once opened', async () => {
    const { a, b, conv } = await pair();
    const { Media } = await import('../src/modules/media/media.service.js');
    const file = await Media.create({ owner: a.id, purpose: 'chat', kind: 'sealed', publicId: `samar/chat/${a.id}/x.bin`, resourceType: 'raw', status: 'ready', url: 'https://res.cloudinary.com/x.bin' });
    const { sealed } = seal({ type: 'image', text: '', media: { k: 'k', n: 'n' } }, a.keys, [b.keys.pub, a.keys.pub]);
    const sent = await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0006', type: 'sealed', sealed, mediaId: String(file._id), sealedKind: 'image', viewOnce: true });
    expect(sent.status).toBe(200);
    const got = (await b.as('get', `/chats/${conv.id}/messages`)).data.items[0];
    expect(got.media.url).toBe('https://res.cloudinary.com/x.bin');
    expect((await b.as('post', `/chats/${conv.id}/messages/${got.id}/open`)).error.code).toBe('NOT_FOUND');
    expect((await b.as('post', `/chats/${conv.id}/messages/${got.id}/viewed`)).data).toEqual({ ok: true });
    expect((await Media.findById(file._id)).refs).toBe(0);
    expect((await b.as('post', `/chats/${conv.id}/messages/${got.id}/viewed`)).error.code).toBe('NOT_FOUND');
    // An ordinary photo cannot pretend to be an encrypted file, nor the other way round.
    const plainFile = await Media.create({ owner: a.id, purpose: 'chat', kind: 'image', publicId: `samar/chat/${a.id}/y`, resourceType: 'image', status: 'ready', url: 'https://res.cloudinary.com/y.jpg' });
    const mixed = await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0007', type: 'sealed', sealed, mediaId: String(plainFile._id), sealedKind: 'image' });
    expect(mixed.error.code).toBe('MEDIA_INVALID');
  });

  it('lets a report show exactly what was sent, and nothing else', async () => {
    const { a, b, conv } = await pair();
    const { sealed, key } = seal({ type: 'text', text: 'كلام مسيء' }, a.keys, [b.keys.pub, a.keys.pub]);
    const sent = (await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'sealed-0008', type: 'sealed', sealed })).data;
    const { Report } = await import('../src/modules/reports/reports.js');
    // A made-up key opens nothing.
    expect((await b.as('post', '/reports', { targetType: 'message', targetId: sent.id, reason: 'harassment', messageKey: crypto.randomBytes(32).toString('base64url') })).status).toBe(201);
    expect((await Report.findOne()).snapshot).toMatchObject({ type: 'sealed', verified: false, text: '' });
    await Report.deleteMany();
    await b.as('post', '/reports', { targetType: 'message', targetId: sent.id, reason: 'harassment', messageKey: key });
    expect((await Report.findOne()).snapshot).toMatchObject({ type: 'text', text: 'كلام مسيء', verified: true, encrypted: true });
    const admin = await newAdmin();
    const seen = (await admin.as('get', '/admin/reports')).data.items[0];
    expect(JSON.stringify(seen)).toContain('كلام مسيء');
  });

  it('keeps an encrypted backup in pieces, and gives it back', async () => {
    const { a } = await pair();
    expect((await a.as('get', '/e2e/backup')).data).toBeNull();
    const blob = crypto.randomBytes(400 * 1024);
    const pieces = [blob.subarray(0, 180 * 1024), blob.subarray(180 * 1024, 360 * 1024), blob.subarray(360 * 1024)];
    for (const [n, p] of pieces.entries()) expect((await a.as('put', `/e2e/backup/parts/${n}`, { upload: 'up-00001', data: p.toString('base64url') })).status).toBe(200);
    const sha256 = crypto.createHash('sha256').update(blob).digest('hex');
    expect((await a.as('post', '/e2e/backup/commit', { upload: 'up-00001', parts: 3, sha256: '0'.repeat(64) })).error.code).toBe('VALIDATION_ERROR');
    const saved = await a.as('post', '/e2e/backup/commit', { upload: 'up-00001', parts: 3, sha256 });
    expect(saved.data).toMatchObject({ parts: 3, bytes: blob.length, sha256 });
    const back = [];
    for (let n = 0; n < 3; n += 1) back.push(Buffer.from((await a.as('get', `/e2e/backup/parts/${n}`)).data.data, 'base64url'));
    expect(Buffer.concat(back).equals(blob)).toBe(true);
    // A saved backup never changes; a new one replaces it whole.
    expect((await a.as('put', '/e2e/backup/parts/0', { upload: 'up-00001', data: 'AAAA' })).error.code).toBe('CONFLICT');
    await a.as('put', '/e2e/backup/parts/0', { upload: 'up-00002', data: 'AAAA' });
    await a.as('post', '/e2e/backup/commit', { upload: 'up-00002', parts: 1, sha256: crypto.createHash('sha256').update(Buffer.from('AAAA', 'base64url')).digest('hex') });
    const mongoose = (await import('mongoose')).default;
    expect(await mongoose.connection.collection('e2e_backup_parts').countDocuments()).toBe(1);
    // Larger than the team allows.
    await updateSettings({ e2e: { backupMb: 1 } });
    expect((await a.as('put', '/e2e/backup/parts/9', { upload: 'up-00003', data: 'AAAA' })).error.code).toBe('BACKUP_TOO_LARGE');
    // Account deletion takes the keys and the backup.
    await a.as('delete', '/users/me', { confirm: 'DELETE' });
    expect(await mongoose.connection.collection('e2e_backups').countDocuments()).toBe(0);
    expect(await mongoose.connection.collection('e2e_keys').countDocuments({ user: new mongoose.Types.ObjectId(a.id) })).toBe(0);
  });

  it('lets old private messages leave the server, only after the first full period', async () => {
    const { a, b, conv } = await pair();
    await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'plain-00001', type: 'text', text: 'قديمة' });
    const { Message } = await import('../src/modules/chats/chat.models.js');
    const { purgeOldPrivate } = await import('../src/modules/chats/e2e.js');
    await Message.updateMany({}, { createdAt: new Date(Date.now() - 40 * 864e5) }, { timestamps: false });
    expect(await purgeOldPrivate()).toBe(0); // turned on just now: everybody gets 30 days to have it on the phone
    expect(await purgeOldPrivate(new Date(Date.now() + 29 * 864e5))).toBe(0);
    expect(await purgeOldPrivate(new Date(Date.now() + 31 * 864e5))).toBe(1);
    expect((await b.as('get', `/chats/${conv.id}/messages`)).data.items).toEqual([]);
    await updateSettings({ messages: { keepDays: 0 } });
    await a.as('post', `/chats/${conv.id}/messages`, { clientId: 'plain-00002', type: 'text', text: 'تفضل' });
    expect(await purgeOldPrivate(new Date(Date.now() + 999 * 864e5))).toBe(0);
  });
});
