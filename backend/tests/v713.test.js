import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { GiftTransaction } from '../src/modules/economy/gifts.js';
import { reconcile } from '../src/modules/economy/wallet.js';
import { AudioSession, liftSilence } from '../src/modules/spaces/audio.js';
import { rooms } from '../src/modules/spaces/rooms.js';
import { redis } from '../src/lib/infra.js';
import { newAdmin, newUser, openSocket, reset, start, stop } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);
const key = () => crypto.randomBytes(8).toString('hex');

async function stage() {
  await seedCatalog();
  const boss = await newAdmin();
  const coins = (who, n) => boss.as('post', '/admin/wallet/adjust', { userId: who.id, amount: n, reason: 'اختبار', idempotencyKey: key() });
  const [owner, a, b, fan] = [await newUser('صاحب'), await newUser('مايك ١'), await newUser('مايك ٢'), await newUser('معجب')];
  const room = (await owner.as('post', '/rooms', { name: 'غرفة المايكات' })).data;
  for (const w of [a, b, fan]) await w.as('post', `/rooms/${room.id}/join`);
  await AudioSession.create({ room: room.id, host: owner.id, seats: [{ n: 1, user: owner.id, since: new Date() }, { n: 2, user: a.id, since: new Date() }, { n: 3, user: b.id, since: new Date() }, { n: 4 }] });
  const rose = await Catalog.gifts.findOne({ nameEn: 'Rose' }).lean();
  return { owner, a, b, fan, room, rose, coins };
}

describe('gifts to every microphone', () => {
  it('pays one gift per seat, shows once, and counts each seat\'s charm', async () => {
    const { owner, a, b, fan, room, rose, coins } = await stage();
    await coins(fan, rose.price * 10);
    const body = { giftId: String(rose._id), quantity: 2, idempotencyKey: key() };
    const sent = (await fan.as('post', `/lively/rooms/${room.id}/gift-mics`, body)).data;
    expect(sent).toMatchObject({ sent: 3, total: rose.price * 6, stopped: null });
    // The same tap again changes nothing.
    expect((await fan.as('post', `/lively/rooms/${room.id}/gift-mics`, body)).data.sent).toBe(3);
    expect(await GiftTransaction.countDocuments()).toBe(3);
    const messages = (await owner.as('get', `/rooms/${room.id}/messages`)).data.items.filter((m) => m.type === 'gift');
    expect(messages).toHaveLength(1);
    expect(messages[0].gift).toMatchObject({ toAll: true, toCount: 3 });
    const state = (await owner.as('get', `/rooms/${room.id}/audio`)).data;
    expect(state.seats.map((x) => x.charm)).toEqual([rose.price * 2, rose.price * 2, rose.price * 2, 0]);
    expect((await reconcile()).ok ?? true).toBeTruthy();
    for (const w of [a, b]) expect((await w.as('get', '/gifts/history')).data.items).toHaveLength(1);
  });

  it('stops when the coins run out, keeping what was sent', async () => {
    const { fan, room, rose, coins } = await stage();
    await coins(fan, rose.price * 2);
    const sent = (await fan.as('post', `/lively/rooms/${room.id}/gift-mics`, { giftId: String(rose._id), idempotencyKey: key() })).data;
    expect(sent.sent).toBe(2);
    expect(sent.stopped).toBe('INSUFFICIENT_COINS');
  });

  it('needs someone else on a microphone', async () => {
    const { owner, room, rose, coins } = await stage();
    await AudioSession.updateOne({ room: room.id }, { $set: { 'seats.1.user': null, 'seats.2.user': null } });
    await coins(owner, 1000);
    expect((await owner.as('post', `/lively/rooms/${room.id}/gift-mics`, { giftId: String(rose._id), idempotencyKey: key() })).error.code).toBe('MIC_EMPTY');
  });
});

describe('celebrations and reactions', () => {
  it('lets administrators start a celebration everyone sees, not too often', async () => {
    const { owner, fan, room } = await stage();
    expect((await fan.as('put', `/lively/rooms/${room.id}/party`, { kind: 'birthday', name: 'منى' })).error.code).toBe('FORBIDDEN');
    expect((await owner.as('put', `/lively/rooms/${room.id}/party`, { kind: 'birthday', name: 'منى' })).status).toBe(200);
    expect((await fan.as('get', `/rooms/${room.id}`)).data.party).toMatchObject({ kind: 'birthday', name: 'منى' });
    expect((await owner.as('put', `/lively/rooms/${room.id}/party`, { kind: 'wedding' })).error.code).toBe('PARTY_WAIT');
    expect((await owner.as('put', `/lively/rooms/${room.id}/party`, { kind: 'none' })).status).toBe(200);
    expect((await fan.as('get', `/rooms/${room.id}`)).data.party).toBe(null);
    await rooms.Space.updateOne({ _id: room.id }, { party: { kind: 'eid', until: new Date(Date.now() - 1000) } });
    expect((await fan.as('get', `/rooms/${room.id}`)).data.party).toBe(null);
  });

  it('shows an emoji over the seat of someone on the stage only', async () => {
    const { a, fan, room } = await stage();
    const s = openSocket(fan.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: room.id });
    expect((await fan.as('post', `/lively/rooms/${room.id}/react`, { emoji: '🔥' })).error.code).toBe('NOT_ON_SEAT');
    expect((await a.as('post', `/lively/rooms/${room.id}/react`, { emoji: '🔥' })).status).toBe(200);
    expect(await s.next('audio:react')).toMatchObject({ userId: a.id, emoji: '🔥' });
    expect((await a.as('post', `/lively/rooms/${room.id}/react`, { emoji: 'x' })).status).toBe(400);
    s.socket.disconnect();
    await new Promise((r) => { setTimeout(r, 300); }); // the room notes the exit before the test closes Redis
  });
});

describe('v7.15: celebrations from the catalog, the sound board, a muted microphone for a while', () => {
  it('lists the celebrations with their art and sound, and starts one for everyone', async () => {
    const { owner, fan, room } = await stage();
    const list = (await fan.as('get', '/lively/parties')).data;
    expect(list.map((p) => p.key)).toEqual(['birthday', 'wedding', 'engagement', 'eid', 'ramadan', 'victory', 'graduation', 'welcome', 'love', 'newyear', 'newbaby', 'anniversary']);
    expect(list[0]).toMatchObject({ art: '/art/parties/birthday.json', loop: '/art/parties/birthday-loop.json', sound: 'asset:party/birthday' });
    const s = openSocket(fan.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: room.id });
    const started = (await owner.as('put', `/lively/rooms/${room.id}/party`, { kind: 'wedding', name: 'سارة' })).data;
    expect(started).toMatchObject({ kind: 'wedding', name: 'سارة' });
    expect((await s.next('room:party')).party.kind).toBe('wedding');
    expect((await fan.as('get', `/lively/rooms/${room.id}/party`)).data.kind).toBe('wedding');
    const wait = await owner.as('put', `/lively/rooms/${room.id}/party`, { kind: 'eid' });
    expect(wait.error.code).toBe('PARTY_WAIT');
    expect((await owner.as('put', `/lively/rooms/${room.id}/party`, { kind: 'nothing' })).error.code).toBe('NOT_FOUND');
    // The team can open one to every member.
    await Catalog.parties.updateOne({ key: 'love' }, { staffOnly: false });
    await redis.del(`party:${room.id}`);
    expect((await fan.as('put', `/lively/rooms/${room.id}/party`, { kind: 'love' })).data.kind).toBe('love');
    expect((await fan.as('put', `/lively/rooms/${room.id}/party`, { kind: 'none' })).data).toBe(null);
    s.socket.disconnect(); await new Promise((r) => { setTimeout(r, 300); });
  });

  it('plays one sound at a time, as the room allows', async () => {
    const { owner, a, fan, room } = await stage();
    expect((await fan.as('post', `/lively/rooms/${room.id}/sound`, { key: 'applause' })).data.played).toBe(true);
    expect((await a.as('post', `/lively/rooms/${room.id}/sound`, { key: 'zaghrouta' })).data.played).toBe(false);
    await owner.as('patch', `/rooms/${room.id}`, { board: 'stage' });
    await redis.del(`board:${room.id}`);
    expect((await fan.as('post', `/lively/rooms/${room.id}/sound`, { key: 'cheer' })).error.code).toBe('NOT_ON_SEAT');
    expect((await a.as('post', `/lively/rooms/${room.id}/sound`, { key: 'cheer' })).data.played).toBe(true);
    await owner.as('patch', `/rooms/${room.id}`, { board: 'off' });
    expect((await a.as('post', `/lively/rooms/${room.id}/sound`, { key: 'cheer' })).error.code).toBe('FORBIDDEN');
    expect((await a.as('post', `/lively/rooms/${room.id}/sound`, { key: 'scream' })).status).toBe(400);
  });

  it('keeps a microphone shut for the minutes chosen, then opens it', async () => {
    const { owner, a, room } = await stage();
    expect((await owner.as('put', `/rooms/${room.id}/audio/speakers/${a.id}`, { muted: true, minutes: 5 })).status).toBe(200);
    const seatA = () => AudioSession.findOne({ room: room.id }).lean().then((x) => x.seats.find((y) => String(y.user) === a.id));
    expect((await seatA()).muted).toBe(true);
    await liftSilence(new Date(Date.now() + 4 * 60_000));
    expect((await seatA()).muted).toBe(true);
    await liftSilence(new Date(Date.now() + 6 * 60_000));
    expect((await seatA()).muted).toBe(false);
    const said = (await owner.as('get', `/rooms/${room.id}/messages`)).data.items.find((m) => m.system?.key === 'mic_silenced');
    expect(said.system.value).toMatchObject({ minutes: 5 });
  });
});
