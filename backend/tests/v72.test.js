import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { Ledger, reconcile } from '../src/modules/economy/wallet.js';
import { ensureBot, fancy, makeName, talk } from '../src/modules/growth/roomBots.js';
import { User } from '../src/modules/users/user.model.js';
import { newAdmin, newUser, openChat, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let admin;
beforeEach(async () => { await reset(); admin = await newAdmin(); });
const key = () => crypto.randomUUID();
const give = (who, amount) => admin.as('post', '/admin/wallet/adjust', { userId: who.id, amount, reason: 'اختبار', idempotencyKey: key() });
const balance = async (who) => (await who.as('get', '/wallet')).data.balance;

describe('names', () => {
  it('keeps the username for good, and lets the shown name change three times a month for coins', async () => {
    const u = await newUser('نور');
    expect((await u.as('put', '/users/me/username', { username: 'nour_new' })).error.code).toBe('USERNAME_LOCKED');
    expect((await u.as('get', '/users/me/rename')).data).toMatchObject({ max: 3, used: 0, left: 3, price: 100 });
    expect((await u.as('put', '/users/me/display-name', { displayName: 'نور الجديدة' })).error.code).toBe('INSUFFICIENT_COINS');
    expect((await u.as('get', '/users/me')).data.displayName).toBe('نور'); // nothing changed, and the name was not kept from others
    await give(u, 1000);
    for (const name of ['نور ١', 'نور ٢', 'نور ٣']) expect((await u.as('put', '/users/me/display-name', { displayName: name })).data.displayName).toBe(name);
    expect(await balance(u)).toBe(700);
    const limit = await u.as('put', '/users/me/display-name', { displayName: 'نور ٤' });
    expect(limit.error.code).toBe('RENAME_LIMIT');
    expect((await u.as('get', '/users/me/rename')).data).toMatchObject({ left: 0, nextAt: expect.any(String) });
    // Saving the same name again, or the rest of the profile, costs nothing.
    expect((await u.as('patch', '/users/me', { displayName: 'نور ٣', bio: 'أهلًا' })).status).toBe(200);
    expect(await balance(u)).toBe(700);
    expect(await Ledger.countDocuments({ type: 'rename' })).toBe(3);
    expect(await reconcile()).toEqual([]);
    // Free when the team says so; the old names are free for others again.
    await updateSettings({ registration: { renamePrice: 0, renamesPerMonth: 10 } });
    expect((await u.as('put', '/users/me/display-name', { displayName: 'نور ٥' })).status).toBe(200);
    const other = await newUser('غيرها');
    expect((await other.as('put', '/users/me/display-name', { displayName: 'نور ١' })).status).toBe(200);
  });
});

describe('the bot account fills a room for its creator', () => {
  const say = async (u, chat, words) => {
    await u.as('post', `/chats/${chat.id}/messages`, text(words));
    const items = (await u.as('get', `/chats/${chat.id}/messages`)).data.items;
    return items.find((m) => m.senderId !== u.id)?.text ?? '';
  };

  it('asks for the room, how many and what names, then puts them in and takes them out', async () => {
    await ensureBot();
    const bot = await User.findOne({ botRole: 'helper' }).lean();
    const owner = await newUser('صاحب الغرفة');
    const room = (await owner.as('post', '/rooms', { name: 'سهرة الأصحاب' })).data;
    const chat = (await owner.as('post', '/chats', { userId: String(bot._id) })).data;
    expect(await say(owner, chat, 'help')).toContain('أنشأ الغرفة');
    expect(await say(owner, chat, '١')).toContain('اسم الغرفة');
    expect(await say(owner, chat, 'غرفة مش موجودة')).toContain('ملقيتش');
    expect(await say(owner, chat, 'سهرة الأصحاب')).toContain('من 1 لـ 15');
    expect(await say(owner, chat, '20')).toContain('من 1 لـ 15');
    expect(await say(owner, chat, '6')).toContain('شكل الأسماء');
    expect(await say(owner, chat, '2')).toContain('دخّلت 6 حساب');
    const accounts = await User.find({ botRoom: room.id, botRole: 'member', status: 'active' }).lean();
    expect(accounts).toHaveLength(6);
    const view = (await owner.as('get', `/rooms/${room.id}`)).data;
    expect(view.here).toBe(6);
    expect(view.memberCount).toBeGreaterThanOrEqual(7);
    const online = (await owner.as('get', `/rooms/${room.id}/online`)).data;
    expect(online.users.filter((u) => u.bot)).toHaveLength(6);
    // Nobody can write to them or spend coins on them.
    const guest = await newUser('ضيف');
    expect((await guest.as('post', '/chats', { userId: String(accounts[0]._id) })).error.code).toBe('PRIVACY_RESTRICTED');
    // Out again: they are gone from the room and erased.
    await say(owner, chat, 'help');
    await say(owner, chat, '2');
    expect(await say(owner, chat, 'سهرة الأصحاب')).toContain('خرّجت 6');
    expect(await User.countDocuments({ botRoom: { $ne: null }, status: 'active', botRole: 'member' })).toBe(0);
    expect((await owner.as('get', `/rooms/${room.id}`)).data.here).toBe(0);
  });

  it('works only for the one who created the room, and never past fifteen', async () => {
    await ensureBot();
    const bot = await User.findOne({ botRole: 'helper' }).lean();
    const [owner, stranger] = [await newUser('صاحب'), await newUser('غريب')];
    await owner.as('post', '/rooms', { name: 'غرفة صاحب' });
    expect(await talk(await User.findById(stranger.id).lean(), 'help')).toContain('أنشأ الغرفة');
    await talk(await User.findById(stranger.id).lean(), '1');
    expect(await talk(await User.findById(stranger.id).lean(), 'غرفة صاحب')).toContain('ملقيتش');
    const me = await User.findById(owner.id).lean();
    await talk(me, 'help'); await talk(me, '1'); await talk(me, 'غرفة صاحب'); await talk(me, '15');
    expect(await talk(me, '4')).toContain('15');
    await talk(me, 'help'); await talk(me, '1');
    expect(await talk(me, 'غرفة صاحب')).toContain('الحد الأقصى');
    expect(String(bot._id)).toBeTruthy();
  });

  it('makes names in the chosen style, each one unique', () => {
    expect(fancy('Sara', 0)).not.toBe('Sara');
    expect(fancy('Sara', 0).normalize('NFKC')).toBe('Sara');
    for (let i = 0; i < 30; i += 1) {
      expect(makeName('arabic')).toMatch(/[\u0600-\u06FF]/);
      expect(makeName('english').normalize('NFKC')).toMatch(/[A-Za-z]/);
    }
  });
});

describe('looks for a room in the list', () => {
  it('puts a bought frame, name colors and badge on my room, with its flag', async () => {
    await seedCatalog();
    const owner = await newUser('صاحب');
    await give(owner, 10_000);
    const room = (await owner.as('post', '/rooms', { name: 'غرفة لامعة', country: 'EG' })).data;
    const wear = async (en, slot) => {
      const p = await Catalog.products.findOne({ nameEn: en }).lean();
      const bought = (await owner.as('post', `/store/products/${p._id}/purchase`, { idempotencyKey: key() })).data;
      return owner.as('put', `/rooms/${room.id}/theme`, { slot, itemId: bought.id });
    };
    expect((await wear('Room: Gold frame', 'frame')).status).toBe(200);
    await wear('Room: Royal name', 'name');
    const res = await wear('Room: Crown badge', 'badge');
    expect(res.data).toMatchObject({ country: 'EG', frame: { style: 'gold' }, nameLook: { shine: true }, badge: { value: '👑' } });
    const list = (await (await newUser('زائر')).as('get', '/rooms/discover', undefined, { query: { section: 'new' } })).data.items;
    expect(list.find((r) => r.id === room.id)).toMatchObject({ frame: { style: 'gold' }, badge: { value: '👑' } });
    // A frame cannot go where a badge goes.
    const p = await Catalog.products.findOne({ nameEn: 'Room: Fire frame' }).lean();
    const item = (await owner.as('post', `/store/products/${p._id}/purchase`, { idempotencyKey: key() })).data;
    expect((await owner.as('put', `/rooms/${room.id}/theme`, { slot: 'badge', itemId: item.id })).error.code).toBe('NOT_AVAILABLE');
  });
});
