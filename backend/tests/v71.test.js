import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { Broadcast } from '../src/modules/admin/broadcasts.js';
import { advanceSongs, pending, seconds, setSongSearch } from '../src/modules/growth/music.js';
import { rooms } from '../src/modules/spaces/rooms.js';
import { newAdmin, newUser, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; setSongSearch(null); await stop(); });
beforeEach(reset);
const settle = async () => { while (pending.size) await Promise.all([...pending]); };
const until = async (fn) => { for (let i = 0; i < 100; i += 1) { if (await fn()) return; await new Promise((r) => { setTimeout(r, 30); }); } throw new Error('timed out'); };

describe('a message from the dashboard to everyone', () => {
  it('reaches every account as a notification, or every room as a card', async () => {
    const admin = await newAdmin();
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    const room = (await a.as('post', '/rooms', { name: 'غرفة الإعلان' })).data;
    const sent = (await admin.as('post', '/admin/broadcasts', { target: 'users', title: 'تحديث جديد', text: 'نزّلوا آخر نسخة من الرابط' })).data;
    await until(async () => (await Broadcast.findById(sent.id)).status === 'done');
    const n = (await b.as('get', '/notifications')).data.items[0];
    expect(n).toMatchObject({ kind: 'announcement', data: { event: 'broadcast', title: 'تحديث جديد', body: 'نزّلوا آخر نسخة من الرابط' } });
    const r = (await admin.as('post', '/admin/broadcasts', { target: 'rooms', text: 'صيانة الساعة ٢ بالليل' })).data;
    await until(async () => (await Broadcast.findById(r.id)).status === 'done');
    const card = (await a.as('get', `/rooms/${room.id}/messages`)).data.items.find((m) => m.system?.key === 'broadcast');
    expect(card.system.value).toMatchObject({ text: 'صيانة الساعة ٢ بالليل' });
    const list = (await admin.as('get', '/admin/broadcasts')).data;
    expect(list.map((x) => x.target)).toEqual(['rooms', 'users']);
    expect(list[1]).toMatchObject({ status: 'done', total: 2, sent: 2 });
    const mod = await newAdmin('moderator');
    expect((await mod.as('post', '/admin/broadcasts', { target: 'users', text: 'لا' })).status).toBe(403);
  });
});

describe('play a song in a room', () => {
  const songs = { 'عمرو دياب تملي معاك': { video: 'aaaaaaaaaaa', title: 'Amr Diab - Tamally Maak', channel: 'Amr Diab', thumb: 'https://i.ytimg.com/vi/a/hq.jpg', seconds: 240 }, 'fairuz': { video: 'bbbbbbbbbbb', title: 'Fairuz', channel: 'Fairuz', thumb: null, seconds: 200 } };
  beforeEach(() => setSongSearch(async (q) => songs[q] ?? null));

  it('finds the song, plays it for everyone, says who asked, and queues the next', async () => {
    const [owner, fan] = [await newUser('صاحب'), await newUser('سمسم')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة الطرب' })).data;
    await fan.as('post', `/rooms/${room.id}/join`);
    await fan.as('post', `/rooms/${room.id}/messages`, text('شغل عمرو دياب تملي معاك'));
    await settle();
    const msgs = (await fan.as('get', `/rooms/${room.id}/messages`)).data.items;
    const card = msgs.find((m) => m.type === 'song');
    expect(card.song).toMatchObject({ video: 'aaaaaaaaaaa', title: 'Amr Diab - Tamally Maak', byName: 'سمسم', place: 0 });
    const now = (await fan.as('get', `/together/rooms/${room.id}/watch`)).data;
    expect(now).toMatchObject({ video: 'aaaaaaaaaaa', playing: true, title: 'Amr Diab - Tamally Maak', song: { byName: 'سمسم', seconds: 240, queued: 0 } });
    await owner.as('post', `/rooms/${room.id}/messages`, text('play fairuz'));
    await settle();
    expect((await owner.as('get', `/music/rooms/${room.id}`)).data.queue.map((s) => s.video)).toEqual(['bbbbbbbbbbb']);
    // The first song ends: the next one plays by itself, then the player closes.
    await advanceSongs(Date.now() + 245_000);
    expect((await fan.as('get', `/together/rooms/${room.id}/watch`)).data.video).toBe('bbbbbbbbbbb');
    await advanceSongs(Date.now() + 205_000);
    expect((await fan.as('get', `/together/rooms/${room.id}/watch`)).data).toBeNull();
  });

  it('answers what it cannot play, and obeys the room owner and the limits', async () => {
    const [owner, fan, other] = [await newUser('صاحب'), await newUser('سمسم'), await newUser('غيره')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة هادية' })).data;
    for (const u of [fan, other]) await u.as('post', `/rooms/${room.id}/join`);
    await fan.as('post', `/rooms/${room.id}/messages`, text('شغل أغنية مش موجودة'));
    await settle();
    let keys = (await fan.as('get', `/rooms/${room.id}/messages`)).data.items.map((m) => m.system?.key).filter(Boolean);
    expect(keys).toContain('song_none');
    await owner.as('patch', `/rooms/${room.id}`, { music: 'off' });
    await fan.as('post', `/rooms/${room.id}/messages`, text('شغل fairuz'));
    await settle();
    keys = (await fan.as('get', `/rooms/${room.id}/messages`)).data.items.map((m) => m.system?.key).filter(Boolean);
    expect(keys).toContain('song_closed');
    await owner.as('patch', `/rooms/${room.id}`, { music: 'everyone' });
    await updateSettings({ music: { perUserHour: 2 } }); // the song that was not found counted too
    await fan.as('post', `/rooms/${room.id}/messages`, text('شغل fairuz'));
    await fan.as('post', `/rooms/${room.id}/messages`, text('شغل عمرو دياب تملي معاك'));
    await settle();
    keys = (await fan.as('get', `/rooms/${room.id}/messages`)).data.items.map((m) => m.system?.key).filter(Boolean);
    expect(keys).toContain('song_wait');
    // Only the one who asked, or the staff, may skip it.
    expect((await other.as('post', `/music/rooms/${room.id}/skip`)).status).toBe(403);
    await other.as('post', `/rooms/${room.id}/messages`, text('تخطي'));
    await settle();
    expect((await fan.as('get', `/together/rooms/${room.id}/watch`)).data.video).toBe('bbbbbbbbbbb');
    await fan.as('post', `/rooms/${room.id}/messages`, text('تخطي'));
    await settle();
    expect((await fan.as('get', `/together/rooms/${room.id}/watch`)).data).toBeNull();
  });

  it('says so when no YouTube key is set on the server', async () => {
    setSongSearch(async () => ({ off: true }));
    const owner = await newUser('صاحب');
    const room = (await owner.as('post', '/rooms', { name: 'غرفة' })).data;
    await owner.as('post', `/rooms/${room.id}/messages`, text('play anything'));
    await settle();
    const keys = (await owner.as('get', `/rooms/${room.id}/messages`)).data.items.map((m) => m.system?.key);
    expect(keys).toContain('song_off');
    expect(await rooms.Space.countDocuments({ watch: { $ne: null } })).toBe(0);
  });

  it('reads the length of a song as YouTube writes it', () => {
    expect(seconds('PT3M45S')).toBe(225);
    expect(seconds('PT1H2M')).toBe(3720);
    expect(seconds('nonsense')).toBe(0);
  });
});
