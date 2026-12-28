import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { radioLink, advanceRadio } from '../src/modules/growth/radio.js';
import { rooms } from '../src/modules/spaces/rooms.js';
import { newUser, reset, start, stop, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);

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
    const first = (await guest.as('post', `/radio/rooms/${room.id}/radio`, { url: 'https://cdn.example.com/one.mp3' })).data;
    expect(first.now.title).toBe('one');
    expect(first.queue).toHaveLength(0);
    const second = (await owner.as('post', `/radio/rooms/${room.id}/radio`, { url: 'https://cdn.example.com/two.mp3', title: 'الأغنية التانية' })).data;
    expect(second.queue.map((t) => t.title)).toEqual(['الأغنية التانية']);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.radio).toBe(true);

    // A listener cannot skip someone else's song before it could have ended.
    const tooSoon = (await owner.as('post', `/radio/rooms/${room.id}/radio/next`, { trackId: first.now.id, ended: true })).data;
    expect(tooSoon.now.id).not.toBe(first.now.id); // the owner is staff: a skip
    const now = (await guest.as('get', `/radio/rooms/${room.id}/radio`)).data;
    expect(now.now.title).toBe('الأغنية التانية');
    const early = (await guest.as('post', `/radio/rooms/${room.id}/radio/next`, { trackId: now.now.id, ended: true })).data;
    expect(early.now.id).toBe(now.now.id);
    expect((await guest.as('post', `/radio/rooms/${room.id}/radio/next`, { trackId: now.now.id })).error.code).toBe('FORBIDDEN');

    // The phone tells the length; the server moves on by itself when it ends.
    await guest.as('put', `/radio/rooms/${room.id}/radio/length`, { trackId: now.now.id, seconds: 2 });
    await advanceRadio(Date.now() + 10_000);
    expect((await guest.as('get', `/radio/rooms/${room.id}/radio`)).data.now).toBe(null);
  });

  it('follows the room music rule and its limits', async () => {
    const [owner, guest, stranger] = [await newUser('صاحب'), await newUser('عضو'), await newUser('غريب')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة قواعد' })).data;
    await guest.as('post', `/rooms/${room.id}/join`);
    expect((await stranger.as('post', `/radio/rooms/${room.id}/radio`, { url: 'https://c.example.com/a.mp3' })).status).toBeGreaterThanOrEqual(400);
    expect((await guest.as('post', `/radio/rooms/${room.id}/radio`, { url: 'http://c.example.com/a.mp3' })).error.code).toBe('RADIO_LINK');
    await owner.as('patch', `/rooms/${room.id}`, { music: 'staff' });
    expect((await guest.as('post', `/radio/rooms/${room.id}/radio`, { url: 'https://c.example.com/a.mp3' })).error.code).toBe('FORBIDDEN');
    await owner.as('patch', `/rooms/${room.id}`, { music: 'everyone' });
    await updateSettings({ radio: { radioPerUser: 2 } });
    for (const n of [1, 2, 3]) expect((await guest.as('post', `/radio/rooms/${room.id}/radio`, { url: `https://c.example.com/${n}.mp3` })).status).toBe(201);
    expect((await guest.as('post', `/radio/rooms/${room.id}/radio`, { url: 'https://c.example.com/4.mp3' })).error.code).toBe('LIMIT_REACHED');
    const queued = (await guest.as('get', `/radio/rooms/${room.id}/radio`)).data.queue[0];
    expect((await guest.as('delete', `/radio/rooms/${room.id}/radio/${queued.id}`)).data.queue).toHaveLength(1);
    expect((await guest.as('delete', `/radio/rooms/${room.id}/radio`)).error.code).toBe('FORBIDDEN');
    expect((await owner.as('delete', `/radio/rooms/${room.id}/radio`)).status).toBe(200);
    expect((await rooms.Space.findById(room.id).lean()).radio).toBe(null);
  });
});

