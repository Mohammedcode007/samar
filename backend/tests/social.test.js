import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { Friendship } from '../src/modules/social/relations.js';
import { buildPush, inQuietHours } from '../src/modules/notifications/notifications.service.js';
import { Media, cleanupMedia, provider } from '../src/modules/media/media.service.js';
import { befriend, call, newUser, openSocket, reset, start, stop } from './helpers.js';

beforeAll(start);
beforeEach(reset);
afterAll(stop);

describe('friends', () => {
  it('request → accept → unfriend, with notifications', async () => {
    const [a, b] = [await newUser('علي'), await newUser('منى')];
    expect((await a.as('post', `/social/friends/${b.id}`)).data.state).toBe('sent');
    expect((await b.as('get', '/social/requests')).data.items[0].id).toBe(a.id);
    expect((await a.as('get', '/social/requests', undefined, { query: { box: 'outgoing' } })).data.items[0].id).toBe(b.id);
    expect((await a.as('post', `/social/friends/${b.id}/accept`)).status).toBe(404); // cannot accept your own request
    expect((await b.as('post', `/social/friends/${a.id}/accept`)).status).toBe(200);
    expect((await a.as('get', `/users/${b.id}`)).data.relation.friend).toBe(true);
    expect((await b.as('get', '/notifications')).data).toMatchObject({ unread: 1, items: [{ kind: 'friend_request', actor: { displayName: 'علي' } }] });
    expect((await a.as('get', '/notifications')).data.items[0].kind).toBe('friend_accept');
    await a.as('delete', `/social/friends/${b.id}`);
    expect((await a.as('get', `/social/users/${a.id}/friends`)).data.items).toHaveLength(0);
  });
  it('two people adding each other at once end up friends, with one record', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    const res = await Promise.all([a.as('post', `/social/friends/${b.id}`), b.as('post', `/social/friends/${a.id}`)]);
    expect(res.every((r) => r.status === 200)).toBe(true);
    const rows = await Friendship.find().lean();
    expect(rows).toHaveLength(1);
    expect(rows[0].status).toBe('accepted');
  });
  it('suggests friends of friends and reports mutual friends', async () => {
    const [a, b, c] = [await newUser('aa'), await newUser('bb'), await newUser('cc')];
    await befriend(a, b); await befriend(b, c);
    const { data } = await a.as('get', '/social/suggestions');
    expect(data[0]).toMatchObject({ mutual: 1, user: { id: c.id } });
    expect((await a.as('get', `/social/users/${c.id}/mutual`)).data.map((u) => u.id)).toEqual([b.id]);
  });
});

describe('blocking', () => {
  it('ends the friendship and hides both sides', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bbname')];
    await befriend(a, b);
    await b.as('put', `/social/follow/${a.id}`);
    await a.as('put', `/social/blocks/${b.id}`);
    expect((await b.as('get', `/users/${a.id}`)).status).toBe(404);
    expect((await b.as('post', `/social/friends/${a.id}`)).status).toBe(404);
    expect((await b.as('post', '/chats', { userId: a.id })).status).toBe(403);
    expect((await a.as('get', '/users/search', undefined, { query: { q: 'bbname' } })).data.items).toHaveLength(0);
    expect((await a.as('get', `/social/users/${a.id}/followers`)).data.items).toHaveLength(0);
    expect((await a.as('get', '/social/blocks')).data.items).toHaveLength(1);
    await a.as('delete', `/social/blocks/${b.id}`);
    expect((await b.as('get', `/users/${a.id}`)).status).toBe(200);
  });
});

describe('profile and privacy', () => {
  it('hides a friends-only profile from strangers and shows it to friends', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    await b.as('patch', '/users/me', { bio: 'سر', country: 'EG', gender: 'female' });
    await b.as('patch', '/users/me/privacy', { profile: 'friends', friendList: 'friends', online: 'nobody' });
    const hidden = (await a.as('get', `/users/${b.id}`)).data;
    expect(hidden).toMatchObject({ limited: true, bio: '', country: null, stats: null, online: null });
    expect((await a.as('get', `/social/users/${b.id}/friends`)).error.code).toBe('PRIVACY_RESTRICTED');
    await befriend(a, b);
    const open = (await a.as('get', `/users/${b.id}`)).data;
    expect(open).toMatchObject({ limited: false, bio: 'سر', country: 'EG', gender: null }); // gender is private by default
  });
  it('counts a visit once in ten minutes and lists visitors to the owner only', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    await a.as('get', `/users/${b.id}`); await a.as('get', `/users/${b.id}`);
    expect((await b.as('get', '/users/me/visitors')).data.items).toMatchObject([{ count: 1, user: { id: a.id } }]);
  });
  it('finds styled Arabic and English names from plain letters', async () => {
    const me = await newUser('me');
    await newUser('𝓜𝓸𝓱𝓪𝓶𝓶𝓮𝓭'); await newUser('★ أحـمـد ★');
    const find = async (q) => (await me.as('get', '/users/search', undefined, { query: { q } })).data.items.length;
    expect(await find('mohammed')).toBe(1);
    expect(await find('احمد')).toBe(1);
    expect(await find('.*')).toBe(0); // regex characters are literal
  });
  it('usernames are unique and protected; unknown fields are refused', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    expect((await a.as('put', '/users/me/username', { username: 'Nour.2' })).data.username).toBe('nour.2');
    expect((await b.as('put', '/users/me/username', { username: 'nour.2' })).error.code).toBe('USERNAME_TAKEN');
    expect((await b.as('put', '/users/me/username', { username: 'admin' })).error.code).toBe('NAME_RESERVED');
    expect((await b.as('put', '/users/me/username', { username: 'u123456789' })).error.code).toBe('NAME_RESERVED');
    expect((await b.as('patch', '/users/me', { verified: true })).status).toBe(400);
    expect((await b.as('patch', '/users/me/privacy', { status: 'everyone' })).status).toBe(400);
  });
  it('deletes the account and its personal data', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    await befriend(a, b);
    expect((await a.as('delete', '/users/me', { confirm: 'DELETE' })).status).toBe(200);
    expect((await a.as('get', '/users/me')).status).toBe(401);
    expect((await b.as('get', `/users/${a.id}`)).status).toBe(404);
    expect((await b.as('get', `/social/users/${b.id}/friends`)).data.items).toHaveLength(0);
  });
});

describe('presence', () => {
  it('tells allowed watchers about online and offline, and no one else', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    const watcher = openSocket(a.token); await watcher.ready();
    expect((await watcher.ask('presence:watch', { userIds: [b.id] })).data[0].online).toBe(false);
    const peer = openSocket(b.token); await peer.ready();
    expect(await watcher.next('presence:update')).toMatchObject({ userId: b.id, online: true });
    peer.socket.disconnect();
    expect(await watcher.next('presence:update', (p) => !p.online)).toMatchObject({ userId: b.id });
    await b.as('patch', '/users/me/privacy', { online: 'nobody' });
    const again = openSocket(b.token); await again.ready();
    expect(await watcher.silent('presence:update')).toBe(true);
    expect((await watcher.ask('presence:watch', { userIds: [b.id] })).data).toEqual([]);
  });
});

describe('notifications', () => {
  it('quiet hours cross midnight in the user time zone', () => {
    const prefs = { quietStart: 23 * 60, quietEnd: 7 * 60, timeZone: 'Asia/Dubai' }; // UTC+4
    expect(inQuietHours(prefs, new Date('2026-01-01T20:00:00Z'))).toBe(true); // 00:00
    expect(inQuietHours(prefs, new Date('2026-01-01T03:00:00Z'))).toBe(false); // 07:00
    expect(inQuietHours({}, new Date())).toBe(false);
  });
  it('builds a localized push, and respects switches and quiet hours', async () => {
    const [a, b] = [await newUser('علي'), await newUser('bb')];
    const job = { user: b.id, kind: 'follow', actor: a.id, data: { route: '/notifications' } };
    expect(await buildPush(job)).toBeNull(); // no device token yet
    await b.as('put', '/auth/push-token', { token: 'fcm-token-123456' });
    expect(await buildPush(job)).toMatchObject({ tokens: ['fcm-token-123456'], notification: { title: 'علي', body: 'بدأ متابعتك' } });
    await b.as('patch', '/users/me/notifications', { disabled: ['follow'] });
    expect(await buildPush(job)).toBeNull();
    expect((await b.as('patch', '/users/me/notifications', { timeZone: 'Mars/Base' })).status).toBe(400);
  });
});

describe('media', () => {
  const calls = [];
  beforeEach(() => {
    calls.length = 0;
    provider.describe = async (publicId) => { calls.push(publicId); return { bytes: 5000, width: 10, height: 10, secure_url: `https://res/${publicId}` }; };
    provider.destroy = async (publicId) => { calls.push(`destroy ${publicId}`); };
  });
  const sign = (u, body) => u.as('post', '/media/sign', { purpose: 'avatar', mime: 'image/png', bytes: 5000, ...body });

  it('signs, verifies with the provider, then sets the avatar', async () => {
    const u = await newUser();
    const { data } = await sign(u);
    expect(data.fields.signature).toMatch(/^[a-f0-9]{40,64}$/);
    expect(JSON.stringify(data)).not.toContain('"secret"');
    expect((await u.as('put', '/users/me/avatar', { mediaId: data.mediaId })).error.code).toBe('MEDIA_INVALID'); // not confirmed
    expect((await u.as('post', `/media/${data.mediaId}/confirm`)).data.kind).toBe('image');
    expect((await u.as('put', '/users/me/avatar', { mediaId: data.mediaId })).data.avatarUrl).toContain(calls[0]);
  });
  it('refuses wrong types, big files and other people\'s uploads', async () => {
    const [a, b] = [await newUser('aa'), await newUser('bb')];
    expect((await sign(a, { mime: 'application/x-msdownload' })).error.code).toBe('MEDIA_INVALID');
    expect((await sign(a, { mime: 'image/svg+xml' })).error.code).toBe('MEDIA_INVALID');
    expect((await sign(a, { mime: 'video/mp4' })).error.code).toBe('MEDIA_INVALID'); // not for avatars
    expect((await sign(a, { bytes: 99e6 })).status).toBe(413);
    const { data } = await sign(a);
    expect((await b.as('post', `/media/${data.mediaId}/confirm`)).status).toBe(404);
    provider.describe = async () => ({ bytes: 99e6 }); // lied about the size
    expect((await a.as('post', `/media/${data.mediaId}/confirm`)).status).toBe(413);
    expect(calls).toContainEqual(expect.stringMatching(/^destroy/));
  });
  it('cleans up unused files after a day and keeps used ones', async () => {
    const u = await newUser();
    const used = (await sign(u)).data.mediaId;
    await sign(u);
    await u.as('post', `/media/${used}/confirm`);
    await u.as('put', '/users/me/avatar', { mediaId: used });
    expect(await cleanupMedia()).toBe(0);
    expect(await cleanupMedia(new Date(Date.now() + 2 * 864e5))).toBe(1);
    expect(await Media.countDocuments()).toBe(1);
  });
});

it('gives every unknown route a clean 404', async () => {
  expect((await call('get', '/nope')).error.code).toBe('NOT_FOUND');
});
