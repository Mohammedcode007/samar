import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import pool, { POCKETS, R, W, H, simulate } from '../src/modules/play/rules/pool.js';
import hop, { hitChance, trip } from '../src/modules/play/rules/hopscotch.js';
import { buildPush, toneChannel } from '../src/modules/notifications/notifications.service.js';
import { Media } from '../src/modules/media/media.service.js';
import { Message } from '../src/modules/chats/chat.models.js';
import { newAdmin, newUser, reset, start, stop, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);

/** A dice that always gives the same numbers, so a test always plays the same game. */
const fixed = (seed = 7) => {
  let s = seed;
  return { now: 0, int: (n) => { s = (s * 16807) % 2147483647; return s % n; } };
};
const chatWith = async (a, b) => (await a.as('post', '/chats', { userId: b.id })).data;
const cards = async (who, chat) => (await who.as('get', `/chats/${chat.id}/messages`)).data.items.filter((m) => m.type === 'invite');

describe('a room invitation arrives as a card in the private chat', () => {
  it('carries the room, opens it, and shows what became of it', async () => {
    const [owner, guest] = [await newUser('صاحب الغرفة'), await newUser('ضيف')];
    const room = (await owner.as('post', '/rooms', { name: 'سهرة الخميس', joinMode: 'invite' })).data;
    expect((await owner.as('post', `/rooms/${room.id}/invite`, { userIds: [guest.id] })).data.invited).toBe(1);
    const chat = await chatWith(guest, owner);
    const [card] = await cards(guest, chat);
    expect(card).toMatchObject({ senderId: owner.id, invite: { kind: 'room', id: room.id, to: guest.id, name: 'سهرة الخميس', status: 'open' } });
    // The room is closed to others, but the invited person walks in from the card.
    expect((await guest.as('post', `/rooms/${room.id}/join`)).data.state).toBe('active');
    expect((await cards(owner, chat))[0].invite.status).toBe('accepted');
    // A card cannot be forwarded or faked by a client.
    expect((await guest.as('post', `/chats/${chat.id}/messages`, { clientId: crypto.randomUUID(), type: 'invite', text: 'x' })).status).toBe(400);
  });

  it('can be refused, or taken back by the one who sent it', async () => {
    const [owner, a, b, stranger] = [await newUser('صاحب'), await newUser('أحمد'), await newUser('بسمة'), await newUser('غريب')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة الأصحاب', joinMode: 'invite' })).data;
    await owner.as('post', `/rooms/${room.id}/invite`, { userIds: [a.id, b.id] });
    await a.as('post', `/rooms/${room.id}/leave`);
    expect((await cards(a, await chatWith(a, owner)))[0].invite.status).toBe('declined');
    expect([403, 404]).toContain((await stranger.as('delete', `/rooms/${room.id}/invite/${b.id}`)).status);
    expect((await owner.as('delete', `/rooms/${room.id}/invite/${b.id}`)).status).toBe(200);
    expect((await cards(b, await chatWith(b, owner)))[0].invite.status).toBe('cancelled');
    expect((await b.as('post', `/rooms/${room.id}/join`)).status).toBe(404); // taken back: the door is shut again
  });

  it('obeys the person: who may invite them, and people they refused for good', async () => {
    const [owner, shy, tired] = [await newUser('صاحب'), await newUser('خجول'), await newUser('زهقان')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة الاختبار' })).data;
    await shy.as('patch', '/users/me/privacy', { invites: 'nobody' });
    expect((await owner.as('post', `/rooms/${room.id}/invite`, { userIds: [shy.id] })).data.invited).toBe(0);
    await tired.as('put', `/users/me/invite-blocks/${owner.id}`);
    expect((await tired.as('get', '/users/me/invite-blocks')).data.map((u) => u.id)).toEqual([owner.id]);
    expect((await owner.as('post', `/rooms/${room.id}/invite`, { userIds: [tired.id] })).data.invited).toBe(0);
    await tired.as('delete', `/users/me/invite-blocks/${owner.id}`);
    expect((await owner.as('post', `/rooms/${room.id}/invite`, { userIds: [tired.id] })).data.invited).toBe(1);
    expect(await Message.countDocuments({ type: 'invite' })).toBe(1);
  });

  it('comes as a notification only, when the team turns the cards off', async () => {
    const [owner, guest] = [await newUser('صاحب'), await newUser('ضيف')];
    await updateSettings({ rooms: { dmInvites: false } });
    const room = (await owner.as('post', '/rooms', { name: 'غرفة هادية' })).data;
    expect((await owner.as('post', `/rooms/${room.id}/invite`, { userIds: [guest.id] })).data.invited).toBe(1);
    expect(await Message.countDocuments({ type: 'invite' })).toBe(0);
    const n = (await guest.as('get', '/notifications')).data.items;
    expect(n[0].data.event).toBe('space_invite');
  });
});

describe('sounds of messages and notices', () => {
  it('keeps the chosen tones, and names their Android channel in each push', async () => {
    const [a, b] = [await newUser('علي'), await newUser('بسمة')];
    const me = (await b.as('get', '/users/me')).data;
    expect(me.notifications).toMatchObject({ messageTone: 'pop', noticeTone: 'chime', inAppSound: true, vibrate: true });
    await b.as('put', '/auth/push-token', { token: 'fcm-token-tones-1' });
    const follow = { user: b.id, kind: 'follow', actor: a.id, data: { route: '/notifications' } };
    expect((await buildPush(follow)).android.notification.channelId).toBe('samar_chime');
    const changed = (await b.as('patch', '/users/me/notifications', { messageTone: 'drop', noticeTone: 'none', inAppSound: false })).data;
    expect(changed.notifications).toMatchObject({ messageTone: 'drop', noticeTone: 'none', inAppSound: false });
    const silent = await buildPush(follow);
    expect(silent.android.notification.channelId).toBe(toneChannel('none'));
    expect(silent.apns.payload.aps.sound).toBeUndefined();
    expect((await buildPush({ ...follow, kind: 'message' })).android.notification.channelId).toBe('samar_drop');
    expect((await b.as('patch', '/users/me/notifications', { messageTone: 'boom' })).status).toBe(400);
  });
});

describe('a video in a post', () => {
  const video = (owner, duration) => Media.create({ owner: owner.id, purpose: 'tweet', kind: 'video', publicId: crypto.randomUUID(), resourceType: 'video', status: 'ready', url: 'https://x.test/v.mp4', thumbUrl: 'https://x.test/v.jpg', bytes: 1000, duration });
  it('is posted with its length, and refused past the limit the team set', async () => {
    const a = await newUser('مصور');
    const admin = await newAdmin();
    await admin.as('post', '/admin/subscriptions/publishing', { userId: a.id, tier: 'creator', reason: 'تجربة' });
    const ok = await video(a, 42);
    const res = await a.as('post', '/tweets', { text: 'شوفوا', mediaIds: [String(ok._id)] });
    if (!res.data) throw new Error(JSON.stringify(res.error ?? res));
    const post = res.data;
    expect(post.media[0]).toMatchObject({ kind: 'video', duration: 42 });
    await updateSettings({ tweets: { videoSeconds: 30 } });
    const long = await video(a, 95);
    expect((await a.as('post', '/tweets', { text: 'طويل', mediaIds: [String(long._id)] })).error.code).toBe('VIDEO_TOO_LONG');
    expect((await Media.findById(long._id).lean()).refs).toBe(0); // nothing kept from the refused post
  });
});

describe('billiards', () => {
  it('racks fifteen balls, none touching, the eight in the middle', () => {
    const s = pool.start(['a', 'b'], {}, fixed());
    expect(s.balls).toHaveLength(16);
    for (const b of s.balls) for (const o of s.balls) if (b !== o) expect(Math.hypot(b.x - o.x, b.y - o.y)).toBeGreaterThan(2 * R - 1e-9);
    const eight = s.balls.find((b) => b.id === 8);
    expect(eight.x).toBeCloseTo(1.5 + 2 * R * 2 * 0.8661, 2);
  });

  it('rolls every ball inside the table until it stops or falls in a pocket', () => {
    const s = pool.start(['a', 'b'], {}, fixed(3));
    const shot = simulate(s.balls, 4.6, 0.02);
    expect(shot.first).not.toBeNull();
    for (const b of shot.balls) {
      if (b.in) expect(POCKETS.some(([x, y]) => Math.hypot(b.x - x, b.y - y) < 0.01)).toBe(true);
      else { expect(b.x).toBeGreaterThanOrEqual(R - 1e-6); expect(b.x).toBeLessThanOrEqual(W - R + 1e-6); expect(b.y).toBeGreaterThanOrEqual(R - 1e-6); expect(b.y).toBeLessThanOrEqual(H - R + 1e-6); }
    }
    expect(shot.frames).toBeGreaterThan(10);
    for (const [, ...path] of shot.paths) expect(path.length % 2).toBe(0);
  });

  it('gives the white to the other player after it goes in, and only the shooter may shoot', () => {
    const ctx = fixed();
    let s = pool.start(['a', 'b'], {}, ctx);
    const who = s.players[s.turn].user, other = s.players[1 - s.turn].user;
    expect(() => pool.act(s, other, { type: 'shoot', angle: 0, power: 1 }, ctx)).toThrow();
    // Straight into the corner pocket from close by: the white goes in.
    const cue = s.balls.find((b) => b.id === 0);
    Object.assign(cue, { x: 0.15, y: 0.15 });
    s = pool.act(s, who, { type: 'shoot', angle: Math.atan2(-0.15, -0.15), power: 0.5 }, ctx);
    expect(s.last.foul).toBe('scratch');
    s = pool.tick(s, ctx);
    expect(s.players[s.turn].user).toBe(other);
    expect(s.inHand).toBe(true);
    expect(s.last.paths).toBeUndefined(); // the path was for the animation only
    // The white may be put down only on a free place.
    const eight = s.balls.find((b) => b.id === 8);
    expect(() => pool.act(s, other, { type: 'shoot', angle: 0, power: 0.3, place: { x: eight.x, y: eight.y } }, ctx)).toThrow();
    s = pool.act(s, other, { type: 'shoot', angle: 0, power: 0.3, place: { x: 0.4, y: 0.3 } }, ctx);
    expect(s.last.placed).toEqual({ x: 0.4, y: 0.3 });
  });

  it('plays to the end: someone wins, by the eight or by the other leaving', () => {
    const ctx = fixed(11);
    let s = pool.start(['a', 'b'], {}, ctx);
    for (let i = 0; i < 400 && s.phase !== 'over'; i += 1) {
      const cue = s.balls.find((b) => b.id === 0);
      const mine = s.players[s.turn].group;
      const aims = s.balls.filter((b) => b.id && !b.in && (mine ? b.id === 8 || (b.id < 8) === (mine === 'solid') : b.id !== 8));
      const t = aims[i % aims.length];
      s = pool.act(s, s.players[s.turn].user, { type: 'shoot', angle: Math.atan2(t.y - cue.y, t.x - cue.x), power: 0.55 }, ctx);
      s = pool.tick(s, ctx);
    }
    if (s.phase !== 'over') s = pool.leave(s, 'a', ctx);
    expect(s.phase).toBe('over');
    const result = pool.result(s);
    expect(result.map((r) => r.place).sort()).toEqual([1, 2]);
  });
});

describe('hopscotch', () => {
  it('walks up and back over every square but the stone', () => {
    expect(trip(3)).toEqual([1, 2, 4, 5, 6, 7, 8, 9, 10, 9, 8, 7, 6, 5, 4, 2, 1]);
    expect(trip(10)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 8, 7, 6, 5, 4, 3, 2, 1]);
    expect(hitChance(1)).toBeGreaterThan(hitChance(10));
  });

  it('keeps the turn after a good trip, passes it after a miss, and ends with a winner', () => {
    const ctx = fixed(5);
    let s = hop.start(['a', 'b', 'c'], {}, ctx);
    expect(() => hop.act(s, s.players[(s.turn + 1) % 3].user, { type: 'throw' }, ctx)).toThrow();
    for (let i = 0; i < 2000 && s.phase !== 'over'; i += 1) {
      const seat = s.turn;
      s = hop.act(s, s.players[seat].user, { type: 'throw' }, ctx);
      const m = s.last;
      expect(m.done).toBe(m.landed === m.target && m.fell === null);
      s = hop.tick(s, ctx);
      if (s.phase !== 'over') expect(s.turn === seat).toBe(m.done);
    }
    expect(s.phase).toBe('over');
    expect(s.players[s.winner].at).toBe(10);
    expect(hop.result(s)[0]).toMatchObject({ user: s.players[s.winner].user, place: 1 });
  });

  it('can be opened in a room like the other games', async () => {
    const owner = await newUser('صاحب');
    const room = (await owner.as('post', '/rooms', { name: 'غرفة الألعاب' })).data;
    const list = (await owner.as('get', '/games')).data.map((g) => g.key);
    expect(list).toEqual(expect.arrayContaining(['pool', 'hop']));
    expect((await owner.as('post', `/games/room/${room.id}`, { game: 'hop' })).status).toBe(201);
  });
});
