import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { Ledger, reconcile } from '../src/modules/economy/wallet.js';
import { AgentTransfer, DEFAULT_RANKS, FANCY_BUBBLES, VIP_SET, ensureDesk, ensureRanks } from '../src/modules/growth/ranks.js';
import { User } from '../src/modules/users/user.model.js';
import { newAdmin, newUser, openSocket, raw, reset, start, stop, text } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);
const nameOf = async (u) => (await User.findById(u.id).lean()).username;

describe('room lists by hand', () => {
  it('puts someone who never came in as a moderator, bans a stranger, and takes them off again', async () => {
    const [owner, mod, stranger] = [await newUser('صاحب'), await newUser('مشرف جديد'), await newUser('غريب')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة القوائم' })).data;
    const added = await owner.as('post', `/rooms/${room.id}/roster`, { username: await nameOf(mod), role: 'moderator' });
    expect(added.status).toBe(200);
    expect(added.data.role).toBe('moderator');
    const admins = (await owner.as('get', `/rooms/${room.id}/members`, null, { query: { roles: 'admin,moderator' } })).data.items;
    expect(admins.map((m) => m.user?.id ?? m.userId)).toContain(mod.id);

    expect((await owner.as('post', `/rooms/${room.id}/roster`, { username: `@${await nameOf(stranger)}`, role: 'banned' })).status).toBe(200);
    expect((await stranger.as('post', `/rooms/${room.id}/join`)).error.code).toBe('SPACE_BANNED');
    // A moderator cannot make someone their own rank.
    expect((await mod.as('post', `/rooms/${room.id}/roster`, { username: await nameOf(stranger), role: 'moderator' })).error.code).toBe('FORBIDDEN');
    expect((await owner.as('post', `/rooms/${room.id}/members/${stranger.id}/unban`)).status).toBe(200);
    expect((await stranger.as('post', `/rooms/${room.id}/join`)).data.state).toBe('active');
    expect((await owner.as('post', `/rooms/${room.id}/roster`, { username: 'nobody_here_x', role: 'member' })).error.code).toBe('USER_NOT_FOUND');
  });
});

describe('room password', () => {
  it('lets only the creator in without it, and asks everyone again when it changes', async () => {
    const [owner, guest] = [await newUser('منشئ'), await newUser('ضيف')];
    const room = (await owner.as('post', '/rooms', { name: 'غرفة سرية' })).data;
    expect((await guest.as('put', `/rooms/${room.id}/password`, { password: '1234' })).error.code).toBe('CREATOR_ONLY');
    expect((await owner.as('put', `/rooms/${room.id}/password`, { password: '1234' })).status).toBe(200);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.hasPassword).toBe(true);
    expect((await owner.as('get', `/rooms/${room.id}/messages`)).status).toBe(200);
    expect((await guest.as('post', `/rooms/${room.id}/join`)).error.code).toBe('ROOM_PASSWORD');
    expect((await guest.as('post', `/rooms/${room.id}/unlock`, { password: '9999' })).error.code).toBe('ROOM_PASSWORD_WRONG');
    expect((await guest.as('post', `/rooms/${room.id}/unlock`, { password: '1234' })).data.state).toBe('active');
    expect((await guest.as('get', `/rooms/${room.id}/messages`)).status).toBe(200);
    await owner.as('put', `/rooms/${room.id}/password`, { password: '5678' });
    expect((await guest.as('get', `/rooms/${room.id}/messages`)).error.code).toBe('ROOM_PASSWORD');
    await owner.as('put', `/rooms/${room.id}/password`, { password: null });
    expect((await guest.as('get', `/rooms/${room.id}/messages`)).status).toBe(200);
  });
});

describe('ranks and agent transfers', () => {
  async function agentSetup(dailyLimit = 1000) {
    const admin = await newAdmin();
    const rank = (await admin.as('post', '/admin/catalog/ranks', { key: 'merchant', nameAr: 'تاجر', nameEn: 'Merchant', animationUrl: 'https://res.cloudinary.com/x/merchant.json', transferCoins: true, dailyLimit })).data;
    const [agent, buyer] = [await newUser('وكيل'), await newUser('مشتري')];
    expect((await admin.as('put', `/admin/ranks/users/${agent.id}`, { rankId: rank.id, pin: '2468' })).data.hasPin).toBe(true);
    await ensureDesk();
    const desk = await User.findOne({ botRole: 'desk' }).lean();
    const chat = (await agent.as('post', '/chats', { userId: String(desk._id) })).data;
    const say = async (words) => {
      await agent.as('post', `/chats/${chat.id}/messages`, text(words));
      return (await agent.as('get', `/chats/${chat.id}/messages`)).data.items.find((m) => m.senderId !== agent.id)?.text ?? '';
    };
    return { admin, rank, agent, buyer, say };
  }

  it('shows the rank on the profile', async () => {
    const { buyer, agent } = await agentSetup();
    const p = (await buyer.as('get', `/users/${agent.id}`)).data;
    expect(p.rank.nameAr).toBe('تاجر');
    expect(p.rank.animationUrl).toContain('.json');
  });

  it('transfers with the right code inside the daily limit, with a receipt, once', async () => {
    const { admin, agent, buyer, say } = await agentSetup(1000);
    const to = await nameOf(buyer);
    expect(await say(`تحويل 300 @${to} 1111`)).toContain('الكود غلط');
    const receipt = await say(`تحويل ٣٠٠ @${to} ٢٤٦٨`);
    expect(receipt).toContain('تم التحويل');
    expect(receipt).toContain('فاضل: 700');
    expect((await buyer.as('get', '/wallet')).data.balance).toBe(300);
    expect(await say(`تحويل 800 @${to} 2468`)).toContain('فاضلك النهارده 700');
    expect(await say('حدي')).toContain('فاضل 700');
    expect(await say('تقرير')).toContain('300');
    expect(await AgentTransfer.countDocuments()).toBe(1);
    expect(await Ledger.countDocuments({ type: 'charge' })).toBe(1);
    // The message with the code is gone.
    const mine = (await agent.as('get', `/chats/${(await agent.as('get', '/chats')).data.items[0].id}/messages`)).data.items.filter((m) => m.senderId === agent.id);
    expect(mine.some((m) => m.text?.includes('2468') || m.text?.includes('٢٤٦٨'))).toBe(false);
    const report = (await admin.as('get', '/admin/ranks/transfers')).data;
    expect(report.total).toEqual({ coins: 300, count: 1 });
    expect(report.items[0].receiver.username).toBe(to);
    expect((await reconcile()).ok ?? true).toBeTruthy();
  });

  it('locks after five wrong codes, and refuses people without a transfer rank', async () => {
    const { buyer, say } = await agentSetup();
    const to = await nameOf(buyer);
    for (let i = 0; i < 5; i += 1) await say(`تحويل 10 @${to} 000${i}`);
    expect(await say(`تحويل 10 @${to} 2468`)).toContain('اتقفل');
    const desk = await User.findOne({ botRole: 'desk' }).lean();
    const chat = (await buyer.as('post', '/chats', { userId: String(desk._id) })).data;
    await buyer.as('post', `/chats/${chat.id}/messages`, text('تحويل 10 @x 1234'));
    const answer = (await buyer.as('get', `/chats/${chat.id}/messages`)).data.items.find((m) => m.senderId !== buyer.id)?.text;
    expect(answer).toContain('الوكلاء');
  });

  it('serves the leaderboard art', async () => {
    const admin = await newAdmin();
    await admin.as('post', '/admin/catalog/ranking-art', { place: 'first', animationUrl: 'https://res.cloudinary.com/x/crown.json' });
    const u = await newUser('متفرج');
    expect((await u.as('get', '/ranks/top-art')).data.items).toEqual([{ place: 'first', animationUrl: 'https://res.cloudinary.com/x/crown.json' }]);
    expect(await Catalog['ranking-art'].countDocuments()).toBe(1);
  });
});

describe('ready-made ranks', () => {
  it('adds the seven ranks and the leaderboard art once, keeps what the team changed, and serves the moving symbols', async () => {
    expect(await ensureRanks()).toBe(DEFAULT_RANKS.length + 4 + VIP_SET.length * 6 + FANCY_BUBBLES.length);
    expect(await ensureRanks()).toBe(0);
    const admin = await newAdmin();
    const merchant = await Catalog.ranks.findOne({ key: 'merchant' }).lean();
    expect(merchant).toMatchObject({ nameAr: 'مارشنت', transferCoins: true, dailyLimit: 100000 });
    expect(merchant.animationUrl).toMatch(/\/art\/ranks\/merchant\.json$/);
    await admin.as('delete', `/admin/catalog/ranks/${merchant._id}`);
    await admin.as('patch', `/admin/catalog/ranks/${(await Catalog.ranks.findOne({ key: 'vip' }).lean())._id}`, { dailyLimit: 5 });
    expect(await ensureRanks()).toBe(0);
    expect((await Catalog.ranks.findOne({ key: 'vip' }).lean()).dailyLimit).toBe(5);
    for (const name of [...DEFAULT_RANKS.map((r) => `ranks/${r.key}`), ...VIP_SET.flatMap((v) => ['crest', 'frame', 'mini', 'entrance', 'effect'].map((k) => `vip/vip${v.n}-${k}`)), 'top/first', 'top/second', 'top/third', 'top/header']) {
      const res = await raw(`/art/${name}.json`);
      expect(res.status).toBe(200);
      expect(res.body.layers.length).toBeGreaterThan(3);
    }
    expect((await raw('/art/ranks/nothing.json')).status).toBe(404);
  });
});

describe('VIP crests in the store', () => {
  it('are bought, worn, and show on the profile with their moving art', async () => {
    await ensureRanks();
    const admin = await newAdmin();
    const [u, v] = [await newUser('مشتري VIP'), await newUser('زائر')];
    await admin.as('post', '/admin/wallet/adjust', { userId: u.id, amount: 5000, reason: 'اختبار', idempotencyKey: crypto.randomUUID() });
    const crest = await Catalog.products.findOne({ nameEn: 'VIP 1 crest · Emerald' }).lean();
    expect(crest).toMatchObject({ kind: 'rank_badge', category: 'vip', price: 2000 });
    const { data: item } = await u.as('post', `/store/products/${crest._id}/purchase`, { idempotencyKey: crypto.randomUUID() });
    expect((await u.as('put', `/store/inventory/${item.id}/equip`, {})).status).toBe(200);
    expect((await v.as('get', `/users/${u.id}`)).data.look.items.rank_badge.art).toMatch(/vip1-crest\.json$/);
    const frame = await Catalog.products.findOne({ nameEn: 'VIP 5 frame · Royal onyx' }).lean();
    expect(frame).toMatchObject({ kind: 'frame', price: 25000 });
    const bubble = await Catalog.products.findOne({ nameEn: 'VIP 1 chat bubble · Emerald' }).lean();
    expect(bubble.render).toMatchObject({ border: '#F3C75A', colors: ['#1FA88E', '#0A4A45'] });
    expect(bubble.artUrl).toMatch(/vip1-mini\.json$/);
    expect(await Catalog.products.countDocuments({ category: 'vip' })).toBe(30);
    expect((await u.as('post', `/store/products/${frame._id}/purchase`, { idempotencyKey: crypto.randomUUID() })).error.code).toBeTruthy();
  });
});

describe('connection check', () => {
  it('answers sys:ping at once, so the app can tell a live connection from a dead one', async () => {
    const u = await newUser('متصل');
    const s = openSocket(u.token);
    await s.ready();
    expect(await s.ask('sys:ping', null)).toEqual({ ok: true });
    s.socket.disconnect();
    await new Promise((r) => setTimeout(r, 300)); // the server finishes saying goodbye before the test ends
  });
});

describe('drawn chat bubbles', () => {
  it('are in the store with a shape and a pattern, and the shape reaches the messages of who wears one', async () => {
    await ensureRanks();
    const admin = await newAdmin();
    const [u, v] = [await newUser('فقاعات'), await newUser('قارئ')];
    await admin.as('post', '/admin/wallet/adjust', { userId: u.id, amount: 3000, reason: 'اختبار', idempotencyKey: crypto.randomUUID() });
    const all = await Catalog.products.find({ kind: 'bubble', 'render.shape': { $exists: true } }).lean();
    expect(all).toHaveLength(FANCY_BUBBLES.length);
    expect(new Set(all.map((b) => b.render.shape)).size).toBe(6);
    const royal = all.find((b) => b.nameEn === 'Royal bubble');
    const { data: item } = await u.as('post', `/store/products/${royal._id}/purchase`, { idempotencyKey: crypto.randomUUID() });
    await u.as('put', `/store/inventory/${item.id}/equip`, {});
    expect((await v.as('get', `/users/${u.id}`)).data.look.items.bubble).toMatchObject({ shape: 'royal', border: '#F3C75A', pattern: 'shine' });
  });
});
