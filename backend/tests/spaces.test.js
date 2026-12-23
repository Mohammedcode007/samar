import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { rooms, expireBoosts } from '../src/modules/spaces/rooms.js';
import { groups } from '../src/modules/spaces/groups.js';
import { AudioSession, livekit, superviseAudio } from '../src/modules/spaces/audio.js';
import { Scheduled, isPublicIp, parsePreview, sendScheduled } from '../src/modules/extras/extras.js';
import { Media } from '../src/modules/media/media.service.js';
import { newAdmin, newUser, openChat, openSocket, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let owner; let a; let b; let out;
beforeEach(async () => { await reset(); [owner, a, b, out] = [await newUser('المالك'), await newUser('علي'), await newUser('منى'), await newUser('غريب')]; });
const make = async (kind, body = {}) => (await owner.as('post', `/${kind}`, { name: 'سهرة الأصدقاء', ...body })).data;
const join = (who, kind, s) => who.as('post', `/${kind}/${s.id}/join`);
const send = (who, kind, s, t, extra) => who.as('post', `/${kind}/${s.id}/messages`, text(t, extra));
const role = (who, kind, s, target, r) => who.as('put', `/${kind}/${s.id}/members/${target.id}/role`, { role: r });
async function group(...members) {
  const g = await make('groups');
  const { data: link } = await owner.as('post', `/groups/${g.id}/links`, {});
  for (const m of members) await m.as('post', `/groups/join/${link.code}`);
  return { ...g, code: link.code, linkId: link.id };
}

describe('private groups stay private', () => {
  it('an outsider cannot see, read, join, search or write', async () => {
    const g = await group(a);
    const m = (await send(a, 'groups', g, 'سر المجموعة')).data;
    for (const [method, path, body] of [['get', ''], ['get', '/messages'], ['get', '/members'], ['get', '/pinned'], ['get', '/media'], ['get', '/search?q=سر'], ['get', '/events'], ['get', '/log'], ['get', '/links'], ['post', '/join'], ['post', '/messages', text('x')], ['post', '/read', { seq: 1 }], ['patch', '', { name: 'xx' }], ['post', '/invite', { userIds: [b.id] }], ['put', `/messages/${m.id}/reaction`, { emoji: '👍' }], ['post', '/messages/delete', { messageIds: [m.id] }]]) {
      expect([path, (await out.as(method, encodeURI(`/groups/${g.id}${path}`), body)).status]).toEqual([path, 404]);
    }
    expect((await out.as('get', '/search', undefined, { query: { q: 'سهرة' } })).data.groups).toEqual([]);
    expect((await a.as('get', '/search', undefined, { query: { q: 'سهرة' } })).data.groups).toHaveLength(1);
    expect((await out.as('post', '/reports', { targetType: 'group_message', targetId: m.id, reason: 'spam' })).status).toBe(404);
    const s = openSocket(out.token); await s.ready();
    expect((await s.ask('space:enter', { kind: 'group', id: g.id })).error.code).toBe('NOT_FOUND');
  });
  it('never has a boost, a theme, audio or a public listing', async () => {
    const g = await group();
    for (const path of ['/boosts', '/audio/start', '/theme', '/favorite']) expect((await owner.as(path === '/theme' || path === '/favorite' ? 'put' : 'post', `/groups/${g.id}${path}`, {})).status).toBe(404);
    expect(Object.keys(groups.Space.schema.paths).filter((p) => /boost|audio|featured|listed/i.test(p))).toEqual([]);
    expect((await owner.as('post', `/rooms/${g.id}/boosts`, { packageId: g.id, idempotencyKey: 'abcdefgh' })).status).toBe(404);
    expect((await a.as('get', '/rooms/discover')).data.items).toEqual([]);
  });
  it('links stop working when revoked, expired or used up, even with parallel use', async () => {
    const g = await group();
    const { data: once } = await owner.as('post', `/groups/${g.id}/links`, { maxUses: 1 });
    const res = await Promise.all([a, b, out].map((w) => w.as('post', `/groups/join/${once.code}`)));
    expect(res.filter((r) => r.status === 200)).toHaveLength(1);
    await owner.as('delete', `/groups/${g.id}/links/${g.linkId}`);
    const late = await newUser('late');
    expect((await late.as('post', `/groups/join/${g.code}`)).status).toBe(404);
  });
});

describe('membership', () => {
  it('the last place is given once', async () => {
    const r = await make('rooms', { maxMembers: 3 });
    const many = [a, b, out, await newUser('x1'), await newUser('x2')];
    const res = await Promise.all(many.map((w) => join(w, 'rooms', r)));
    expect(res.filter((x) => x.status === 200)).toHaveLength(2);
    expect((await rooms.Space.findById(r.id)).memberCount).toBe(3);
    expect(await rooms.Member.countDocuments({ state: 'active' })).toBe(3);
  });
  it('approval, invitation, leaving and counting', async () => {
    const r = await make('rooms', { joinMode: 'approval' });
    expect((await join(a, 'rooms', r)).data.state).toBe('pending');
    expect((await send(a, 'rooms', r, 'x')).status).toBe(404);
    expect((await a.as('post', `/rooms/${r.id}/requests/${a.id}/approve`)).status).toBe(404);
    expect((await owner.as('get', `/rooms/${r.id}/members`, undefined, { query: { state: 'pending' } })).data.items).toHaveLength(1);
    await owner.as('post', `/rooms/${r.id}/requests/${a.id}/approve`);
    expect((await send(a, 'rooms', r, 'أهلًا')).status).toBe(200);
    await owner.as('post', `/rooms/${r.id}/invite`, { userIds: [b.id, a.id] });
    expect((await b.as('get', '/rooms/mine', undefined, { query: { state: 'invited' } })).data.items).toHaveLength(1);
    expect((await join(b, 'rooms', r)).data.state).toBe('active');
    await b.as('post', `/rooms/${r.id}/leave`);
    expect((await rooms.Space.findById(r.id)).memberCount).toBe(2);
    expect((await owner.as('post', `/rooms/${r.id}/leave`)).status).toBe(403);
  });
  it('creation limits and settings hold', async () => {
    await updateSettings({ rooms: { maxOwned: 1 } });
    await make('rooms');
    expect((await owner.as('post', '/rooms', { name: 'تانية' })).error.code).toBe('LIMIT_REACHED');
    await updateSettings({ rooms: { creation: 'vip' } });
    expect((await a.as('post', '/rooms', { name: 'غرفة' })).status).toBe(403);
    expect((await a.as('post', '/groups', { name: 'Official Support' })).error.code).toBe('NAME_RESERVED');
  });
});

describe('roles', () => {
  it('nobody can raise themselves or act on equals and superiors', async () => {
    const r = await make('rooms');
    for (const w of [a, b, out]) await join(w, 'rooms', r);
    expect((await role(a, 'rooms', r, a, 'admin')).status).toBe(403);
    await role(owner, 'rooms', r, a, 'admin'); await role(owner, 'rooms', r, b, 'admin');
    expect((await role(a, 'rooms', r, b, 'member')).status).toBe(403);
    expect((await role(a, 'rooms', r, out, 'admin')).status).toBe(403);
    expect((await role(a, 'rooms', r, out, 'moderator')).status).toBe(200);
    for (const act of ['mute', 'remove', 'ban']) {
      const body = act === 'mute' ? { minutes: 5 } : {};
      expect((await out.as('post', `/rooms/${r.id}/members/${a.id}/${act}`, body)).status).toBe(403);
      expect((await a.as('post', `/rooms/${r.id}/members/${owner.id}/${act}`, body)).status).toBe(403);
    }
    expect((await a.as('patch', `/rooms/${r.id}`, { permissions: { ban: 1 } })).status).toBe(403);
    expect((await a.as('post', `/rooms/${r.id}/transfer`, { userId: a.id })).status).toBe(403);
    expect((await a.as('delete', `/rooms/${r.id}`, { confirm: 'DELETE' })).status).toBe(403);
    await owner.as('post', `/rooms/${r.id}/transfer`, { userId: a.id });
    expect((await a.as('get', `/rooms/${r.id}`)).data.me.role).toBe('owner');
    expect((await owner.as('get', `/rooms/${r.id}`)).data.me.role).toBe('admin');
  });
  it('mute, ban, temporary ban and the log', async () => {
    const r = await make('rooms'); await join(a, 'rooms', r); await join(b, 'rooms', r);
    const mod = (act, body) => owner.as('post', `/rooms/${r.id}/members/${a.id}/${act}`, body);
    await mod('mute', { minutes: 10, reason: 'إزعاج' });
    expect((await send(a, 'rooms', r, 'x')).error.code).toBe('SPACE_MUTED');
    await mod('mute', { minutes: 0 });
    expect((await send(a, 'rooms', r, 'x')).status).toBe(200);
    const s = openSocket(a.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: r.id });
    await s.next('room:message:new'); // "… came in"
    await mod('ban', { hours: 1 });
    expect((await join(a, 'rooms', r)).error.code).toBe('SPACE_BANNED');
    expect((await a.as('get', `/rooms/${r.id}/messages`)).status).toBe(403);
    await send(b, 'rooms', r, 'بعد الحظر');
    expect(await s.silent('room:message:new')).toBe(true); // the live channel ended too
    await rooms.Member.updateOne({ user: a.id }, { bannedUntil: new Date(Date.now() - 1) });
    expect((await join(a, 'rooms', r)).data.state).toBe('active');
    expect((await owner.as('get', `/rooms/${r.id}/log`)).data.items.map((l) => l.action)).toEqual(['ban', 'unmute', 'mute']);
    expect((await b.as('get', `/rooms/${r.id}/log`)).status).toBe(403);
  });
  it('restrictions bind members and not staff', async () => {
    const r = await make('rooms'); await join(a, 'rooms', r);
    const set = (body) => owner.as('patch', `/rooms/${r.id}`, body);
    await set({ blockLinks: true });
    expect((await send(a, 'rooms', r, 'شوف https://x.com')).error.code).toBe('CONTENT_RESTRICTED');
    expect((await send(owner, 'rooms', r, 'شوف https://x.com')).status).toBe(200);
    await set({ blockLinks: false, slowSeconds: 30 });
    expect((await send(a, 'rooms', r, '1')).status).toBe(200);
    expect((await send(a, 'rooms', r, '2')).error.code).toBe('SLOW_MODE');
    await set({ slowSeconds: 0, readOnly: true });
    expect((await send(a, 'rooms', r, '3')).error.code).toBe('READ_ONLY');
    await set({ readOnly: false, blockedTypes: ['media'] });
    const media = await Media.create({ owner: a.id, purpose: 'chat', kind: 'image', publicId: 'p', resourceType: 'image', status: 'ready', url: 'https://r/x' });
    expect((await a.as('post', `/rooms/${r.id}/messages`, { ...text(''), type: 'image', mediaId: String(media._id) })).error.code).toBe('CONTENT_RESTRICTED');
    expect((await send(a, 'rooms', r, 'يا شرموط')).error.code).toBe('GUARD_WARNING');
    await set({ locked: true });
    expect((await send(a, 'rooms', r, '4')).error.code).toBe('SPACE_LOCKED');
  });
});

describe('messages', () => {
  it('reach members live, in order, once, with the sender look', async () => {
    const g = await group(a, b);
    const s = openSocket(b.token); await s.ready(); // groups are live without opening them
    const same = text('مرحبا');
    const res = await Promise.all([1, 2, 3].map(() => a.as('post', `/groups/${g.id}/messages`, same)));
    expect(new Set(res.map((r) => r.data.id)).size).toBe(1);
    const e = await s.next('group:message:new', (p) => p.message.type === 'text');
    expect(e.message).toMatchObject({ text: 'مرحبا', sender: { id: a.id, role: 'member', look: { level: 1 } } });
    await Promise.all(Array.from({ length: 15 }, (_, i) => send(i % 2 ? a : b, 'groups', g, `m${i}`)));
    const { items } = (await a.as('get', `/groups/${g.id}/messages`, undefined, { query: { limit: 100 } })).data;
    expect(new Set(items.map((m) => m.seq)).size).toBe(items.length);
    expect(items.filter((m) => m.type === 'text')).toHaveLength(16);
    await owner.as('post', `/groups/${g.id}/read`, { seq: 9999 });
    expect((await owner.as('get', `/groups/${g.id}`)).data.me.unread).toBe(0);
  });
  it('reactions count each person once, and votes too, under parallel taps', async () => {
    const g = await group(a, b);
    const m = (await send(a, 'groups', g, 'x')).data;
    await Promise.all([a, b, owner, a, b].map((w) => w.as('put', `/groups/${g.id}/messages/${m.id}/reaction`, { emoji: '👍' })));
    await b.as('put', `/groups/${g.id}/messages/${m.id}/reaction`, { emoji: '😂' });
    expect((await a.as('get', `/groups/${g.id}/messages`)).data.items.find((x) => x.id === m.id)).toMatchObject({ reactions: { '👍': 2, '😂': 1 }, myReaction: '👍' });
    const p = (await a.as('post', `/groups/${g.id}/messages`, { ...text(''), type: 'poll', poll: { question: 'نتقابل إمتى؟', options: ['الخميس', 'الجمعة'] } })).data.poll;
    await Promise.all([a, b, b, owner].map((w) => w.as('put', `/polls/${p.id}/vote`, { options: [p.options[0].id] })));
    const { data } = await b.as('put', `/polls/${p.id}/vote`, { options: [p.options[1].id] });
    expect([data.voters, data.options.map((o) => o.votes), data.mine]).toEqual([3, [2, 1], [p.options[1].id]]);
    expect((await b.as('put', `/polls/${p.id}/vote`, { options: p.options.map((o) => o.id) })).status).toBe(400);
    expect((await out.as('put', `/polls/${p.id}/vote`, { options: [] })).status).toBe(404);
  });
  it('moderators delete below them; content is erased; evidence stays in the log and reports', async () => {
    const r = await make('rooms'); await join(a, 'rooms', r); await join(b, 'rooms', r); await role(owner, 'rooms', r, b, 'moderator');
    const m = (await send(a, 'rooms', r, 'كلام')).data; const boss = (await send(owner, 'rooms', r, 'مدير')).data;
    expect((await a.as('post', `/rooms/${r.id}/messages/delete`, { messageIds: [boss.id] })).status).toBe(403);
    expect((await b.as('post', `/rooms/${r.id}/messages/delete`, { messageIds: [boss.id] })).status).toBe(403);
    expect((await out.as('post', '/reports', { targetType: 'room_message', targetId: m.id, reason: 'hate' })).status).toBe(201);
    expect((await b.as('post', `/rooms/${r.id}/messages/delete`, { messageIds: [m.id] })).status).toBe(200);
    expect((await rooms.Msg.findById(m.id)).text).toBe('');
    const admin = await newAdmin();
    expect((await admin.as('get', '/admin/reports')).data.items[0].snapshot.text).toBe('كلام');
  });
  it('mentions notify members only, and announcements need the right', async () => {
    const g = await group(a, b);
    await send(a, 'groups', g, 'يا منى', { mentions: [b.id, out.id] });
    expect((await b.as('get', '/notifications')).data.items[0]).toMatchObject({ kind: 'mention' });
    expect((await out.as('get', '/notifications')).data.items).toHaveLength(0);
    expect((await send(a, 'groups', g, 'إعلان', { announcement: true })).status).toBe(403);
    expect((await send(owner, 'groups', g, 'إعلان', { announcement: true })).data.announcement).toBe(true);
  });
  it('group events count people once', async () => {
    const g = await group(a);
    const { data: e } = await owner.as('post', `/groups/${g.id}/events`, { title: 'فطار', at: new Date(Date.now() + 864e5).toISOString() });
    await Promise.all([1, 2, 3].map(() => a.as('put', `/groups/${g.id}/events/${e.id}/going`, { going: true })));
    expect((await a.as('get', `/groups/${g.id}/events`)).data[0]).toMatchObject({ going: 1, mine: true });
  });
  it('owner badges follow the rules and give no power', async () => {
    await seedCatalog();
    const r = await make('rooms'); await join(a, 'rooms', r);
    const [badge] = (await owner.as('get', `/rooms/${r.id}/badges`)).data;
    expect((await a.as('post', `/rooms/${r.id}/members/${a.id}/badge`, { badgeId: badge.id, give: true })).status).toBe(403);
    await owner.as('post', `/rooms/${r.id}/members/${a.id}/badge`, { badgeId: badge.id, give: true });
    expect((await send(a, 'rooms', r, 'x')).data.sender.localBadges).toHaveLength(1);
    expect((await a.as('get', `/rooms/${r.id}`)).data.me.can).toEqual(['invite']);
  });
});

describe('boost', () => {
  it('charges once, adds time, respects the maximum, and ends by itself', async () => {
    await seedCatalog();
    const admin = await newAdmin(); const r = await make('rooms'); await join(a, 'rooms', r);
    await admin.as('post', '/admin/wallet/adjust', { userId: owner.id, amount: 100000, reason: 'xxx', idempotencyKey: 'abcdefgh1' });
    const day = (await owner.as('get', '/rooms/boost-packages')).data.find((p) => p.hours === 24);
    const boost = (who, k = crypto.randomUUID()) => who.as('post', `/rooms/${r.id}/boosts`, { packageId: day.id, idempotencyKey: k });
    expect((await boost(a)).status).toBe(403);
    const k = crypto.randomUUID();
    await Promise.all([boost(owner, k), boost(owner, k)]);
    await boost(owner);
    const { data } = await owner.as('get', `/rooms/${r.id}`);
    expect(Math.round((new Date(data.boostedUntil) - Date.now()) / 36e5)).toBe(48);
    expect((await owner.as('get', '/wallet')).data.balance).toBe(100000 - 2 * day.price);
    expect((await out.as('get', '/rooms/discover')).data.boosted.map((x) => x.id)).toEqual([r.id]);
    await updateSettings({ economy: { maxBoostHours: 50 } });
    expect((await boost(owner)).error.code).toBe('LIMIT_REACHED');
    expect(data.ownerId).toBe(owner.id);
    await rooms.Space.updateOne({ _id: r.id }, { boostedUntil: new Date(Date.now() - 1) });
    expect((await out.as('get', '/rooms/discover')).data.boosted).toEqual([]);
    expect([await expireBoosts(), await expireBoosts()]).toEqual([1, 0]);
  });
});

describe('live audio', () => {
  const calls = [];
  beforeEach(() => {
    calls.length = 0;
    livekit.configured = () => true;
    livekit.token = async (_s, u, canPublish) => `${u._id}:${canPublish}`;
    for (const k of ['allow', 'remove', 'close']) livekit[k] = async (...x) => { calls.push([k, ...x.slice(1).map(String)]); };
  });
  const setup = async () => {
    const r = await make('rooms'); for (const w of [a, b]) await join(w, 'rooms', r);
    const audio = (who, method, path, body) => who.as(method, `/rooms/${r.id}/audio${path}`, body);
    return { r, audio };
  };
  it('listeners get a listen-only token; speaking needs a seat given by staff', async () => {
    const { r, audio } = await setup();
    expect((await audio(a, 'post', '/start', {})).status).toBe(403);
    expect((await audio(owner, 'post', '/start', { seats: 3 })).data.token).toBe(`${owner.id}:true`);
    expect((await audio(owner, 'post', '/start', {})).status).toBe(409);
    expect((await audio(out, 'post', '/join')).error.code).toBe('NOT_MEMBER');
    expect((await audio(a, 'post', '/join')).data.token).toBe(`${a.id}:false`);
    expect((await audio(a, 'post', `/hands/${a.id}/accept`)).status).toBe(403);
    await audio(a, 'put', '/hand', { raised: true });
    expect((await audio(owner, 'get', '')).data.hands.map((h) => h.id)).toEqual([a.id]);
    await audio(owner, 'post', `/hands/${a.id}/accept`);
    expect(calls).toContainEqual(['allow', a.id, 'true']);
    expect((await audio(a, 'post', '/join')).data.token).toBe(`${a.id}:true`);
    await audio(owner, 'put', `/speakers/${a.id}`, { muted: true });
    expect((await audio(a, 'post', '/join')).data.token).toBe(`${a.id}:false`);
    expect((await audio(a, 'put', `/speakers/${a.id}`, { muted: false })).status).toBe(403);
    await audio(owner, 'post', `/speakers/${a.id}/remove`, { ban: true });
    expect((await audio(a, 'post', '/join')).error.code).toBe('SPACE_BANNED');
    expect((await out.as('get', `/rooms/${r.id}`)).data.audioLive).toBe(true);
    await audio(owner, 'post', '/end');
    expect((await audio(b, 'post', '/join')).error.code).toBe('AUDIO_NOT_LIVE');
  });
  it('one seat for one person, under parallel acceptance', async () => {
    const { r, audio } = await setup();
    await audio(owner, 'post', '/start', { seats: 2 });
    for (const w of [a, b]) { await audio(w, 'post', '/join'); await audio(w, 'put', '/hand', { raised: true }); }
    const res = await Promise.all([a, b, a].map((w) => audio(owner, 'post', `/hands/${w.id}/accept`)));
    expect(res.filter((x) => x.status === 200)).toHaveLength(1);
    const s = await AudioSession.findOne({ room: r.id }).lean();
    expect(new Set(s.seats.map((x) => String(x.user))).size).toBe(2);
  });
  it('invitations need consent; leaving the room leaves the stage; time limits are enforced', async () => {
    const { r, audio } = await setup();
    await audio(owner, 'post', '/start', { seats: 4, speakerLimitSeconds: 60 });
    await audio(a, 'post', '/join');
    expect((await audio(a, 'post', '/invite-reply', { accept: true })).status).toBe(404);
    await audio(owner, 'post', `/invite/${a.id}`, { seat: 3 });
    expect((await audio(owner, 'get', '')).data.seats[2].user).toBeNull();
    await audio(a, 'post', '/invite-reply', { accept: true });
    expect((await audio(owner, 'get', '')).data.seats[2].user.id).toBe(a.id);
    expect(await superviseAudio(Date.now() + 61_000)).toBe(1); // the host is not timed
    expect((await audio(owner, 'get', '')).data.seats[2].user).toBeNull();
    await audio(owner, 'post', `/invite/${a.id}`, {}); await audio(a, 'post', '/invite-reply', { accept: true });
    await a.as('post', `/rooms/${r.id}/leave`);
    const state = (await audio(owner, 'get', '')).data;
    expect([state.seats.filter((x) => x.user).length, state.listeners]).toEqual([1, 0]);
  });
});

describe('chat additions', () => {
  it('view-once opens one time, for the receiver only, and cannot be forwarded', async () => {
    const chat = await openChat(a, b);
    const media = await Media.create({ owner: a.id, purpose: 'chat', kind: 'image', publicId: 'v', resourceType: 'image', status: 'ready', url: 'https://r/secret' });
    const m = (await a.as('post', `/chats/${chat.id}/messages`, { ...text(''), type: 'image', mediaId: String(media._id), viewOnce: true })).data;
    const seen = (await b.as('get', `/chats/${chat.id}/messages`)).data.items[0];
    expect([seen.viewOnce, seen.media]).toEqual([true, null]);
    const open = (w) => w.as('post', `/chats/${chat.id}/messages/${m.id}/open`);
    expect((await open(a)).status).toBe(404);
    const res = await Promise.all([open(b), open(b)]);
    expect(res.map((r) => r.status).sort()).toEqual([200, 404]);
    expect((await b.as('post', `/chats/${chat.id}/forward`, { messageIds: [m.id], to: [chat.id] })).status).toBe(404);
  });
  it('stickers need a free or owned pack', async () => {
    await seedCatalog();
    const chat = await openChat(a, b);
    const { Catalog } = await import('../src/modules/catalog/catalog.js');
    const [free, paid] = [await Catalog['sticker-packs'].findOne({ free: true }), await Catalog['sticker-packs'].findOne({ free: false })];
    const sticker = (p, index) => a.as('post', `/chats/${chat.id}/messages`, { ...text(''), type: 'sticker', sticker: { packId: String(p._id), index } });
    expect((await sticker(free, 1)).data.sticker).toBe('😂');
    expect((await sticker(free, 99)).status).toBe(404);
    expect((await sticker(paid, 0)).error.code).toBe('NOT_OWNED');
  });
  it('scheduled messages go out once, and rules are checked at that time', async () => {
    const chat = await openChat(a, b); const r = await make('rooms'); await join(a, 'rooms', r);
    const later = (place) => a.as('post', '/scheduled', { place, text: 'لاحقًا', sendAt: new Date(Date.now() + 60_000).toISOString() });
    await later({ kind: 'chat', id: chat.id }); await later({ kind: 'room', id: r.id });
    expect((await out.as('post', '/scheduled', { place: { kind: 'chat', id: chat.id }, text: 'x', sendAt: new Date(Date.now() + 60_000).toISOString() })).status).toBe(404);
    await owner.as('post', `/rooms/${r.id}/members/${a.id}/ban`, {});
    const future = new Date(Date.now() + 120_000);
    const n = await Promise.all([sendScheduled(future), sendScheduled(future)]);
    expect(n[0] + n[1]).toBe(1);
    expect((await b.as('get', `/chats/${chat.id}/messages`)).data.items).toHaveLength(1);
    expect(await Scheduled.findOne({ status: 'failed' }).lean()).toMatchObject({ error: 'SPACE_BANNED' });
  });
  it('link previews never reach inside our network', async () => {
    for (const ip of ['127.0.0.1', '10.1.2.3', '169.254.169.254', '192.168.1.1', '172.20.0.1', '::1', 'fd00::1', 'fe80::1', '::ffff:127.0.0.1', '0.0.0.0', '100.64.1.1']) expect([ip, isPublicIp(ip)]).toEqual([ip, false]);
    expect([isPublicIp('8.8.8.8'), isPublicIp('2606:4700::1111')]).toEqual([true, true]);
    for (const url of ['https://127.0.0.1/', 'https://localhost/', 'https://[::1]/']) expect((await a.as('get', '/tools/link-preview', undefined, { query: { url } })).error.code).toBe('LINK_UNAVAILABLE');
    expect((await a.as('get', '/tools/link-preview', undefined, { query: { url: 'http://x.com' } })).status).toBe(400);
    expect(parsePreview('<title>ignored</title><meta property="og:title" content="عنوان &amp; خبر"><meta property="og:image" content="/a.png">', 'https://x.com/p')).toMatchObject({ title: 'عنوان & خبر', imageUrl: 'https://x.com/a.png' });
  });
});
