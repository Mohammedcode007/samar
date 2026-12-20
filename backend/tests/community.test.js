import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { Story, expireStories } from '../src/modules/stories/stories.js';
import { Tweet } from '../src/modules/tweets/tweets.js';
import { UserStat } from '../src/modules/engagement/appearance.js';
import { track } from '../src/modules/engagement/engagement.js';
import { Media } from '../src/modules/media/media.service.js';
import { befriend, newAdmin, newUser, openChat, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let a; let b; let c; let admin;
beforeEach(async () => { await reset(); await seedCatalog(); [a, b, c, admin] = [await newUser('علي'), await newUser('منى'), await newUser('غريب'), await newAdmin()]; });
const allow = (u, extra = {}) => admin.as('post', '/admin/subscriptions/publishing', { userId: u.id, tier: 'creator', reason: 'تجربة', ...extra });
const post = async (u, body) => (await u.as('post', '/tweets', { text: 'أول منشور #سمر', ...body })).data;
const feed = async (u, query) => (await u.as('get', '/tweets/feed', undefined, { query })).data.items;

describe('stories', () => {
  const story = async (u, body = {}) => (await u.as('post', '/stories', { type: 'text', text: 'ليلة جميلة', ...body })).data;
  const sees = async (u) => (await u.as('get', '/stories/feed')).data.filter((g) => g.user.id !== u.id).flatMap((g) => g.stories);
  it('follow privacy, close friends and hidden people', async () => {
    await befriend(a, b); await c.as('put', `/social/follow/${a.id}`);
    const s = await story(a);
    expect([(await sees(b)).length, (await sees(c)).length]).toEqual([1, 0]); // friends only by default
    for (const path of ['view']) expect((await c.as('post', `/stories/${s.id}/${path}`)).status).toBe(404);
    expect((await c.as('put', `/stories/${s.id}/reaction`, { emoji: '❤️' })).status).toBe(404);
    const close = await story(a, { audience: 'close' });
    expect((await sees(b)).map((x) => x.id)).not.toContain(close.id);
    await a.as('put', `/stories/close-friends/${b.id}`);
    expect((await sees(b)).map((x) => x.id)).toContain(close.id);
    await a.as('patch', `/stories/${s.id}`, { hiddenFrom: [b.id] });
    expect((await sees(b)).map((x) => x.id)).not.toContain(s.id);
  });
  it('count each viewer once, hide numbers from others, and reply in the chat', async () => {
    await befriend(a, b); const s = await story(a);
    await Promise.all([1, 2, 3].map(() => b.as('post', `/stories/${s.id}/view`)));
    await b.as('put', `/stories/${s.id}/reaction`, { emoji: '❤️' });
    expect((await a.as('get', `/stories/${s.id}/viewers`)).data.items).toMatchObject([{ reaction: '❤️', user: { id: b.id } }]);
    expect((await b.as('get', `/stories/${s.id}/viewers`)).status).toBe(404);
    expect((await Story.findById(s.id)).views).toBe(1);
    expect((await sees(b))[0].views).toBeNull();
    const { data } = await b.as('post', `/stories/${s.id}/reply`, { text: 'تحفة', clientId: crypto.randomUUID() });
    expect((await a.as('get', `/chats/${data.conversationId}/messages`)).data.items[0].text).toContain('تحفة');
  });
  it('end after 24 hours, then are archived or deleted with their file', async () => {
    await befriend(a, b);
    const media = await Media.create({ owner: a.id, purpose: 'story', kind: 'image', publicId: 's', resourceType: 'image', status: 'ready', url: 'https://r/s' });
    const s = await story(a, { type: 'image', mediaId: String(media._id) });
    await Story.updateOne({ _id: s.id }, { expiresAt: new Date(Date.now() - 1) });
    expect(await sees(b)).toHaveLength(0); // at once, before any job
    expect((await b.as('post', `/stories/${s.id}/view`)).status).toBe(404);
    await updateSettings({ stories: { archive: false } });
    await expireStories();
    expect((await Media.findById(media._id)).refs).toBe(0);
    expect((await a.as('get', '/stories/archive')).data.items).toHaveLength(0);
  });
});

describe('posts', () => {
  it('need a publishing right, which the team can suspend', async () => {
    expect((await a.as('post', '/tweets', { text: 'x' })).error.code).toBe('PUBLISHING_REQUIRED');
    await allow(a);
    const t = await post(a);
    expect(t.hashtags).toEqual(['سمر']);
    expect(await feed(c, { hashtag: 'سمر' })).toHaveLength(1);
    await allow(a, { suspended: true });
    expect((await a.as('post', '/tweets', { text: 'x' })).error.code).toBe('PUBLISHING_REQUIRED');
    expect((await a.as('put', `/tweets/${t.id}/repost`)).error.code).toBe('PUBLISHING_REQUIRED');
  });
  it('the pass from the store works until it ends', async () => {
    await admin.as('post', '/admin/wallet/adjust', { userId: a.id, amount: 1000, reason: 'xxx', idempotencyKey: 'abcdefgh1' });
    const p = (await a.as('get', '/store/products', undefined, { query: { kind: 'publisher' } })).data.items.at(-1);
    await a.as('post', `/store/products/${p.id}/purchase`, { idempotencyKey: 'abcdefgh2' });
    expect((await a.as('get', '/tweets/privilege')).data.tier).toBe('standard');
    expect((await a.as('post', '/tweets', { text: 'معي تصريح' })).status).toBe(201);
  });
  it('audiences hold in feeds, direct links, quotes, comments and search', async () => {
    await allow(a); await allow(c); await befriend(a, b);
    const secret = await post(a, { text: 'للأصدقاء فقط', audience: 'friends' });
    const own = await post(a, { text: 'لي وحدي', audience: 'private' });
    expect((await feed(b)).map((t) => t.id)).toEqual([secret.id]);
    expect(await feed(c)).toEqual([]);
    expect(await feed(c, { userId: a.id })).toEqual([]);
    for (const [m, p, body] of [['get', ''], ['put', '/like'], ['put', '/bookmark'], ['put', '/repost'], ['get', '/comments'], ['post', '/comments', { text: 'x' }]]) expect([p, (await c.as(m, `/tweets/${secret.id}${p}`, body)).status]).toEqual([p, 404]);
    expect((await c.as('post', '/tweets', { text: 'x', quote: secret.id })).status).toBe(404);
    expect((await c.as('get', '/search', undefined, { query: { q: 'للأصدقاء', type: 'tweets' } })).data.tweets).toEqual([]);
    expect((await b.as('get', `/tweets/${own.id}`)).status).toBe(404);
  });
  it('a quote of a post that became private stops showing it', async () => {
    await allow(a); await allow(b);
    const t = await post(a, { text: 'عام' });
    await b.as('post', '/tweets', { text: 'اقتباس', quote: t.id });
    await a.as('patch', `/tweets/${t.id}`, { audience: 'private' });
    expect((await feed(c))[0]).toMatchObject({ quote: null, unavailable: true });
  });
  it('likes, reposts and comments count once and notify', async () => {
    await allow(a); await allow(b); const t = await post(a);
    await Promise.all([1, 2, 3, 4].map(() => b.as('put', `/tweets/${t.id}/like`)));
    await Promise.all([1, 2].map(() => b.as('put', `/tweets/${t.id}/repost`)));
    const { data: cm } = await c.as('post', `/tweets/${t.id}/comments`, { text: 'جميل' });
    expect((await b.as('get', `/tweets/${t.id}`)).data).toMatchObject({ likes: 1, reposts: 1, comments: 1, liked: true, reposted: true });
    expect((await b.as('delete', `/tweets/${t.id}/comments/${cm.id}`)).status).toBe(403);
    expect((await a.as('delete', `/tweets/${t.id}/comments/${cm.id}`)).status).toBe(200);
    await b.as('delete', `/tweets/${t.id}/like`); await b.as('delete', `/tweets/${t.id}/repost`);
    expect((await a.as('get', `/tweets/${t.id}`)).data).toMatchObject({ likes: 0, reposts: 0, comments: 0 });
    expect((await a.as('get', '/notifications')).data.items.map((n) => n.data.event).sort()).toEqual(['tweet_comment', 'tweet_like', 'tweet_repost']);
    await a.as('patch', '/users/me/privacy', { tweetComments: 'friends' });
    expect((await c.as('post', `/tweets/${t.id}/comments`, { text: 'x' })).error.code).toBe('PRIVACY_RESTRICTED');
  });
  it('edits have a window, blocks hide posts, and every page comes once', async () => {
    await allow(a); const t = await post(a);
    expect((await b.as('patch', `/tweets/${t.id}`, { text: 'x' })).status).toBe(403);
    await updateSettings({ tweets: { editWindowMinutes: 0 } });
    expect((await a.as('patch', `/tweets/${t.id}`, { text: 'x' })).error.code).toBe('EDIT_WINDOW_PASSED');
    for (let i = 0; i < 6; i += 1) await post(a, { text: `p${i}` });
    const ids = []; let cursor;
    do { const { data } = await c.as('get', '/tweets/feed', undefined, { query: { limit: 3, ...(cursor && { cursor }) } }); ids.push(...data.items.map((x) => x.id)); cursor = data.nextCursor; } while (cursor);
    expect([ids.length, new Set(ids).size]).toEqual([7, 7]);
    await a.as('put', `/social/blocks/${c.id}`);
    expect(await feed(c)).toEqual([]);
  });
  it('a reported post can be removed by a moderator', async () => {
    await allow(a); const t = await post(a, { text: 'مخالف' }); const mod = await newAdmin('moderator');
    await c.as('post', '/reports', { targetType: 'tweet', targetId: t.id, reason: 'hate' });
    expect((await mod.as('post', '/admin/platform/content/remove', { type: 'tweet', id: t.id, reason: 'مخالفة' })).status).toBe(200);
    expect(await feed(c)).toEqual([]);
    expect(await Tweet.countDocuments({ removed: true })).toBe(1);
  });
});

describe('achievements', () => {
  it('are awarded once, with their badge, even in parallel', async () => {
    const chat = await openChat(a, b);
    await Promise.all(Array.from({ length: 5 }, (_, i) => a.as('post', `/chats/${chat.id}/messages`, text(`m${i}`))));
    const { data } = await b.as('get', `/engagement/users/${a.id}`);
    expect(data.counters.messages).toBe(5);
    expect(data.achievements.filter((x) => x.unlockedAt)).toHaveLength(1);
    expect(data.badges).toHaveLength(1);
    expect((await a.as('get', '/notifications')).data.items.filter((n) => n.kind === 'badge')).toHaveLength(1);
    await a.as('put', `/engagement/badges/${data.badges[0].id}/shown`, { shown: false });
    expect((await b.as('get', `/users/${a.id}`)).data.look.badges).toEqual([]);
  });
  it('a streak grows on the next day and breaks after a gap', async () => {
    const day = (n) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(Date.now() - n * 864e5));
    await track(a.id, 'messages');
    await UserStat.updateOne({ user: a.id }, { day: day(1), 'c.streak': 6 }); await track(a.id, 'messages');
    expect((await UserStat.findOne({ user: a.id }).lean()).c.streak).toBe(7);
    await UserStat.updateOne({ user: a.id }, { day: day(3) }); await track(a.id, 'messages');
    expect((await UserStat.findOne({ user: a.id }).lean()).c.streak).toBe(1);
  });
});

describe('support', () => {
  const open = async () => (await a.as('post', '/support/tickets', { category: 'coins', subject: 'كوينز ناقصة', text: 'اشتريت ولم تصل', clientId: crypto.randomUUID() })).data;
  it('a conversation from question to rating', async () => {
    const { ticket, messages } = await open();
    expect([ticket.priority, messages.map((m) => m.from)]).toEqual(['high', ['user', 'system']]);
    const agent = await newAdmin('support');
    await agent.as('post', `/admin/support/tickets/${ticket.id}/messages`, { text: 'ملاحظة داخلية', internal: true });
    await agent.as('post', `/admin/support/tickets/${ticket.id}/messages`, { text: 'نراجع الطلب' });
    const seen = (await a.as('get', `/support/tickets/${ticket.id}`)).data;
    expect(seen.messages.map((m) => m.text)).not.toContain('ملاحظة داخلية');
    expect(seen.ticket).toMatchObject({ status: 'pending', agent: { name: 'support', online: true } });
    expect((await a.as('post', `/support/tickets/${ticket.id}/rate`, { rating: 5 })).status).toBe(409);
    await a.as('post', `/support/tickets/${ticket.id}/close`);
    expect((await a.as('post', `/support/tickets/${ticket.id}/messages`, { text: 'x', clientId: crypto.randomUUID() })).error.code).toBe('TICKET_CLOSED');
    await a.as('post', `/support/tickets/${ticket.id}/rate`, { rating: 5 });
    expect((await admin.as('get', '/admin/support/performance')).data.find((x) => x.name === 'support')).toMatchObject({ tickets: 1, closed: 1, rating: 5, firstReplyMinutes: 0 });
  });
  it('agents see only their own or unassigned tickets; people see only theirs', async () => {
    const { ticket } = await open(); const [x, y] = [await newAdmin('support'), await newAdmin('support')];
    await admin.as('patch', `/admin/support/tickets/${ticket.id}`, { agentId: x.id });
    expect((await x.as('get', `/admin/support/tickets/${ticket.id}`)).status).toBe(200);
    expect((await y.as('get', `/admin/support/tickets/${ticket.id}`)).status).toBe(404);
    expect((await y.as('get', '/admin/support/tickets')).data.items).toHaveLength(0);
    expect((await x.as('patch', `/admin/support/tickets/${ticket.id}`, { agentId: y.id })).status).toBe(403);
    expect((await b.as('get', `/support/tickets/${ticket.id}`)).status).toBe(404);
  });
});

describe('administration', () => {
  it('overview counts real things, and room actions are audited', async () => {
    const { data: r } = await a.as('post', '/rooms', { name: 'غرفة' });
    await b.as('post', `/rooms/${r.id}/join`);
    expect((await admin.as('get', '/admin/platform/overview')).data.now).toMatchObject({ rooms: 1, groups: 0, openTickets: 0 });
    const move = { featured: true, ownerId: b.id, reason: 'نزاع ملكية' };
    expect((await admin.as('patch', `/admin/platform/rooms/${r.id}`, move)).error.code).toBe('OWNER_PROTECTED');
    await admin.as('post', `/admin/users/${a.id}/status`, { status: 'banned', reason: 'اختبار' });
    expect((await admin.as('patch', `/admin/platform/rooms/${r.id}`, move)).status).toBe(200);
    expect((await c.as('get', '/rooms/discover', undefined, { query: { section: 'featured' } })).data.items[0].ownerId).toBe(b.id);
    await admin.as('delete', `/admin/platform/rooms/${r.id}`, { reason: 'مخالفة' });
    expect((await b.as('get', `/rooms/${r.id}`)).status).toBe(404);
    expect((await admin.as('get', '/admin/audit', undefined, { query: { action: 'room' } })).data.items).toHaveLength(2);
    expect((await admin.as('patch', `/admin/platform/groups/${r.id}`, { stopBoost: true, reason: 'xxx' })).status).toBe(400);
  });
});
