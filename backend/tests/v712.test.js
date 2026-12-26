import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { Media } from '../src/modules/media/media.service.js';
import { Notification } from '../src/modules/notifications/notifications.service.js';
import { radioLink, advanceRadio } from '../src/modules/growth/lively.js';
import { rooms } from '../src/modules/spaces/rooms.js';
import { befriend, newUser, reset, start, stop, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);

describe('people you may know', () => {
  it('scores real signals and says why', async () => {
    const me = await newUser('أنا');
    const [friend, fof, sameCity, sameCountry, roommate, far] = await Promise.all(['صاحب', 'صاحب صاحبي', 'جار', 'بلدي', 'زميل غرفة', 'بعيد'].map((n) => newUser(n)));
    await me.as('patch', '/users/me', { country: 'EG', city: 'Assiut' });
    await sameCity.as('patch', '/users/me', { country: 'EG', city: 'assiut' });
    await sameCountry.as('patch', '/users/me', { country: 'EG', city: 'Cairo' });
    await far.as('patch', '/users/me', { country: 'FR' });
    await befriend(me, friend);
    await befriend(friend, fof);
    const room = (await roommate.as('post', '/rooms', { name: 'غرفة مشتركة' })).data;
    await me.as('post', `/rooms/${room.id}/join`);

    const list = (await me.as('get', '/social/suggestions')).data;
    const by = new Map(list.map((x) => [x.user.id, x]));
    expect(by.has(friend.id)).toBe(false);
    expect(by.get(fof.id).reasons).toContain('mutual');
    expect(by.get(fof.id).mutual).toBe(1);
    expect(by.get(sameCity.id).reasons).toContain('city');
    expect(by.get(sameCountry.id).reasons).toContain('country');
    expect(by.get(roommate.id).reasons).toContain('rooms');
    const order = list.map((x) => x.user.id);
    // The same city counts more than the same country; a stranger far away comes last, if at all.
    expect(order.indexOf(sameCity.id)).toBeLessThan(order.indexOf(sameCountry.id));
    if (by.has(far.id)) expect(order.indexOf(far.id)).toBeGreaterThan(order.indexOf(sameCountry.id));
  });

  it('gives a daily card, and says hi to everyone on it once', async () => {
    const me = await newUser('أنا');
    const people = await Promise.all(['أ', 'ب', 'ج'].map((n) => newUser(`ناس ${n}`)));
    await me.as('patch', '/users/me', { country: 'EG' });
    for (const p of people) await p.as('patch', '/users/me', { country: 'EG' });
    const card = (await me.as('get', '/social/daily')).data;
    expect(card.waved).toBe(false);
    expect(card.people.length).toBeGreaterThanOrEqual(3);
    const ids = card.people.map((x) => x.user.id);
    const done = (await me.as('post', '/social/wave', { userIds: ids, befriend: true })).data;
    expect(done.waved).toBe(ids.length);
    expect(done.requested).toBe(ids.length);
    expect((await me.as('get', '/social/daily')).data.waved).toBe(true);
    const n = await Notification.findOne({ user: people[0].id, 'data.event': 'wave' }).lean();
    expect(n).toBeTruthy();
    expect(n.data.route).toBe(`/users/${me.id}`);
    // A second wave in the same week does not knock again.
    expect((await me.as('post', '/social/wave', { userIds: [people[0].id] })).data.waved).toBe(0);
    expect((await people[0].as('get', '/social/requests')).data.items.map((u) => u.id)).toContain(me.id);
  });

  it('never waves at someone blocked', async () => {
    const [me, them] = [await newUser('أنا'), await newUser('هو')];
    expect((await them.as('put', `/social/blocks/${me.id}`)).status).toBe(200);
    expect((await me.as('post', '/social/wave', { userIds: [them.id] })).data.waved).toBe(0);
  });
});

describe('room background', () => {
  it('lets administrators put a picture behind the room', async () => {
    const [owner, guest] = [await newUser('صاحب'), await newUser('ضيف')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة بخلفية' })).data;
    await guest.as('post', `/rooms/${room.id}/join`);
    const pic = await Media.create({ owner: owner.id, purpose: 'space', kind: 'image', publicId: 'bg', resourceType: 'image', status: 'ready', url: 'https://res/bg.jpg' });
    const set = await owner.as('put', `/rooms/${room.id}/background`, { mediaId: String(pic._id) });
    expect(set.data.backgroundUrl).toBe('https://res/bg.jpg');
    expect((await guest.as('get', `/rooms/${room.id}`)).data.backgroundUrl).toBe('https://res/bg.jpg');
    expect((await guest.as('put', `/rooms/${room.id}/background`, { mediaId: null })).error.code).toBe('FORBIDDEN');
    expect((await owner.as('put', `/rooms/${room.id}/background`, { mediaId: null })).data.backgroundUrl).toBe(null);
  });
});

describe('room radio', () => {
  it('reads links: https sound files and streams, nothing private', () => {
    expect(radioLink('https://cdn.example.com/music/my_song-1.mp3')).toMatchObject({ title: 'my song 1', stream: false });
    expect(radioLink('https://radio.example.com/live')).toMatchObject({ title: 'radio.example.com', stream: true });
    expect(radioLink('http://cdn.example.com/a.mp3')).toBe(null);
    expect(radioLink('https://127.0.0.1/a.mp3')).toBe(null);
    expect(radioLink('https://192.168.1.5/a.mp3')).toBe(null);
    expect(radioLink('https://localhost/a.mp3')).toBe(null);
    expect(radioLink('https://bad.example.com/a.mp3', ['bad.example.com'])).toBe(null);
    expect(radioLink('not a link')).toBe(null);
  });

  it('plays the first song at once, queues the rest, and moves on together', async () => {
    const [owner, guest] = [await newUser('دي جي'), await newUser('مستمع')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة راديو' })).data;
    await guest.as('post', `/rooms/${room.id}/join`);
    const first = (await guest.as('post', `/lively/rooms/${room.id}/radio`, { url: 'https://cdn.example.com/one.mp3' })).data;
    expect(first.now.title).toBe('one');
    expect(first.queue).toHaveLength(0);
    const second = (await owner.as('post', `/lively/rooms/${room.id}/radio`, { url: 'https://cdn.example.com/two.mp3', title: 'الأغنية التانية' })).data;
    expect(second.queue.map((t) => t.title)).toEqual(['الأغنية التانية']);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.radio).toBe(true);

    // A listener cannot skip someone else's song before it could have ended.
    const tooSoon = (await owner.as('post', `/lively/rooms/${room.id}/radio/next`, { trackId: first.now.id, ended: true })).data;
    expect(tooSoon.now.id).not.toBe(first.now.id); // the owner is staff: a skip
    const now = (await guest.as('get', `/lively/rooms/${room.id}/radio`)).data;
    expect(now.now.title).toBe('الأغنية التانية');
    const early = (await guest.as('post', `/lively/rooms/${room.id}/radio/next`, { trackId: now.now.id, ended: true })).data;
    expect(early.now.id).toBe(now.now.id);
    expect((await guest.as('post', `/lively/rooms/${room.id}/radio/next`, { trackId: now.now.id })).error.code).toBe('FORBIDDEN');

    // The phone tells the length; the server moves on by itself when it ends.
    await guest.as('put', `/lively/rooms/${room.id}/radio/length`, { trackId: now.now.id, seconds: 2 });
    await advanceRadio(Date.now() + 10_000);
    expect((await guest.as('get', `/lively/rooms/${room.id}/radio`)).data.now).toBe(null);
  });

  it('follows the room music rule and its limits', async () => {
    const [owner, guest, stranger] = [await newUser('صاحب'), await newUser('عضو'), await newUser('غريب')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة قواعد' })).data;
    await guest.as('post', `/rooms/${room.id}/join`);
    expect((await stranger.as('post', `/lively/rooms/${room.id}/radio`, { url: 'https://c.example.com/a.mp3' })).status).toBeGreaterThanOrEqual(400);
    expect((await guest.as('post', `/lively/rooms/${room.id}/radio`, { url: 'http://c.example.com/a.mp3' })).error.code).toBe('LINK_UNAVAILABLE');
    await owner.as('patch', `/rooms/${room.id}`, { music: 'staff' });
    expect((await guest.as('post', `/lively/rooms/${room.id}/radio`, { url: 'https://c.example.com/a.mp3' })).error.code).toBe('FORBIDDEN');
    await owner.as('patch', `/rooms/${room.id}`, { music: 'everyone' });
    await updateSettings({ lively: { radioPerUser: 2 } });
    for (const n of [1, 2, 3]) expect((await guest.as('post', `/lively/rooms/${room.id}/radio`, { url: `https://c.example.com/${n}.mp3` })).status).toBe(201);
    expect((await guest.as('post', `/lively/rooms/${room.id}/radio`, { url: 'https://c.example.com/4.mp3' })).error.code).toBe('LIMIT_REACHED');
    const queued = (await guest.as('get', `/lively/rooms/${room.id}/radio`)).data.queue[0];
    expect((await guest.as('delete', `/lively/rooms/${room.id}/radio/${queued.id}`)).data.queue).toHaveLength(1);
    expect((await guest.as('delete', `/lively/rooms/${room.id}/radio`)).error.code).toBe('FORBIDDEN');
    expect((await owner.as('delete', `/lively/rooms/${room.id}/radio`)).status).toBe(200);
    expect((await rooms.Space.findById(room.id).lean()).radio).toBe(null);
  });
});

describe('hearts', () => {
  it('warms the room, and a full bar sets off fireworks and starts again', async () => {
    await updateSettings({ lively: { heatGoal: 20 } });
    const [owner, guest] = [await newUser('صاحب'), await newUser('عضو')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة قلوب' })).data;
    await guest.as('post', `/rooms/${room.id}/join`);
    expect((await guest.as('post', `/lively/rooms/${room.id}/hearts`, { n: 10 })).data).toEqual({ heat: 10, goal: 20 });
    expect((await guest.as('post', `/lively/rooms/${room.id}/hearts`, { n: 10 })).data.heat).toBe(0);
    expect((await owner.as('get', `/lively/rooms/${room.id}/heat`)).data.heat).toBe(0);
    expect((await guest.as('post', `/lively/rooms/${room.id}/hearts`, { n: 11 })).status).toBe(400);
  });
});
