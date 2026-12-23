import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { newAdmin, newUser, openSocket, reset, start, stop } from './helpers.js';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let admin;
beforeEach(async () => { await reset(); admin = await newAdmin(); });
const key = () => crypto.randomUUID();
const give = (who, amount) => admin.as('post', '/admin/wallet/adjust', { userId: who.id, amount, reason: 'اختبار', idempotencyKey: key() });
async function buy(who, nameEn) {
  const p = await Catalog.products.findOne({ nameEn }).lean();
  return (await who.as('post', `/store/products/${p._id}/purchase`, { idempotencyKey: key() })).data;
}
const lookOf = async (viewer, who) => (await viewer.as('get', `/users/${who.id}`)).data.look;

describe('one sign beside the name', () => {
  it('shows only the one I chose, or the first I have', async () => {
    await seedCatalog();
    const me = await newUser('نور');
    await give(me, 20_000);
    const other = await newUser('ضيف');
    expect((await lookOf(other, me)).mark).toBeNull();

    const lion = await buy(me, 'Lion');
    const worn = await me.as('put', `/store/inventory/${lion.id}/equip`, {});
    expect(worn.status, JSON.stringify(worn.error)).toBe(200);
    expect((await lookOf(other, me)).mark).toMatchObject({ type: 'pet', value: '🦁', motion: 'bob' });

    const p = await Catalog.products.findOne({ category: 'badges', kind: 'badge' }).lean();
    if (p) await me.as('post', `/store/products/${p._id}/purchase`, { idempotencyKey: key() });
    const options = (await me.as('get', '/users/me/name-mark')).data;
    expect(options.chosen).toBe('auto');
    expect(options.options.map((o) => o.key)).toContain('pet');

    expect((await me.as('put', '/users/me/name-mark', { mark: 'none' })).status).toBe(200);
    expect((await lookOf(other, me)).mark).toBeNull();
    // Something I do not have falls back to the first I have.
    await me.as('put', '/users/me/name-mark', { mark: 'vip' });
    expect((await lookOf(other, me)).mark.type).toBe('pet');
    await me.as('put', '/users/me/name-mark', { mark: 'auto' });
    expect((await me.as('put', '/users/me/name-mark', { mark: 'anything' })).status).toBe(400);
    expect((await me.as('get', '/users/me/name-mark')).data.chosen).toBe('auto');
  });

  it('the store has pets beside the name and more frames, some moving', async () => {
    await seedCatalog();
    const pets = await Catalog.products.find({ kind: 'name_pet' }).lean();
    expect(pets.length).toBeGreaterThanOrEqual(25);
    expect(new Set(pets.map((p) => p.render.motion))).toEqual(new Set(['bob', 'run', 'hop', 'float', 'flap', 'sway']));
    const styles = (await Catalog.products.find({ kind: 'frame' }).lean()).map((p) => p.render.style);
    expect(styles).toEqual(expect.arrayContaining(['hearts', 'orbit', 'lightning', 'aurora', 'snow', 'galaxy']));
    // Seeding again adds nothing twice.
    await seedCatalog();
    expect(await Catalog.products.countDocuments({ kind: 'name_pet' })).toBe(pets.length);
  });
});

describe('came in and went out', () => {
  it('the room writes it down, once a minute at most for each person', async () => {
    const owner = await newUser('صاحب');
    const a = await newUser('أحمد');
    const room = (await owner.as('post', '/rooms', { name: 'غرفة الدخول' })).data;
    await a.as('post', `/rooms/${room.id}/join`);
    const lines = async () => (await owner.as('get', `/rooms/${room.id}/messages`)).data.items.filter((m) => m.system?.key?.startsWith('here_')).sort((x, y) => x.seq - y.seq).map((m) => [m.system.key, m.system.targetName]);
    const s = openSocket(a.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: room.id });
    await wait(150);
    expect(await lines()).toEqual([['here_in', 'أحمد']]);
    // Exiting for real writes "went out"; coming back within the minute is not written again.
    await a.as('post', `/rooms/${room.id}/exit`);
    await wait(150);
    await s.ask('space:enter', { kind: 'room', id: room.id });
    await wait(150);
    expect(await lines()).toEqual([['here_in', 'أحمد'], ['here_out', 'أحمد']]);
    s.socket.close(); await wait(300);
  });
});

describe('gifts the team shows plainly', () => {
  it('keeps "no effects" and the size on the gift and in what is sent', async () => {
    const res = await admin.as('post', '/admin/catalog/gifts', { nameAr: 'تنين', nameEn: 'Dragon', icon: '🐉', price: 500, effect: 'dragon', plain: true, display: 'full', seconds: 7 });
    expect(res.status).toBe(201);
    expect(res.data).toMatchObject({ plain: true, display: 'full', seconds: 7 });
    const list = (await (await newUser('مشتري')).as('get', '/gifts')).data;
    expect(list.find((g) => g.nameEn === 'Dragon')).toMatchObject({ plain: true, display: 'full' });
    expect((await admin.as('post', '/admin/catalog/gifts', { nameAr: 'هدية', nameEn: 'Bad', icon: '🎁', price: 5, display: 'huge' })).status).toBe(400);
  });
});
