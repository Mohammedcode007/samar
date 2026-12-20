import crypto from 'node:crypto';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { seedCatalog } from '../src/scripts/seedCatalog.js';
import { teamAccount } from '../src/scripts/accounts.js';
import { forgetRoomStaff } from '../src/modules/auth/guards.js';
import { Catalog } from '../src/modules/catalog/catalog.js';
import { Claim, ChatStreak, UserDay, dayBefore, forgetSeason, weekStart } from '../src/modules/growth/growth.js';
import { forgetAgents, helpFor } from '../src/modules/growth/help.js';
import { startMeets, videoId } from '../src/modules/growth/together.js';
import { UserStat } from '../src/modules/engagement/appearance.js';
import { track } from '../src/modules/engagement/engagement.js';
import { reconcile } from '../src/modules/economy/wallet.js';
import { GameSession, tickGames } from '../src/modules/play/games.js';
import { Battle, tickBattles } from '../src/modules/play/battles.js';
import { account, befriend, call, newAdmin, newUser, openChat, openSocket, reset, start, stop, text, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
let owner; let a; let b; let boss; let r;
const key = () => crypto.randomUUID();
const coins = (who, amount) => boss.as('post', '/admin/wallet/adjust', { userId: who.id, amount, reason: 'test coins', idempotencyKey: key() });
const charge = (who, n) => boss.as('post', '/admin/wallet/charge', { account: who.username, coins: n, note: 'cash', idempotencyKey: key() });
const room = async (by, ...people) => { const made = (await by.as('post', '/rooms', { name: `غرفة ${key().slice(0, 6)}` })).data; for (const p of people) await p.as('post', `/rooms/${made.id}/join`); return made; };
const balance = async (who) => (await who.as('get', '/wallet')).data.balance;
const later = (ms) => tickGames(new Date(Date.now() + ms));
beforeEach(async () => {
  await reset(); forgetRoomStaff(); forgetSeason(); forgetAgents();
  [owner, a, b, boss] = [await newUser('المالك'), await newUser('علي'), await newUser('منى'), await newAdmin()];
  r = await room(owner, a, b);
});
const open = async (by, game, options = {}, where = r) => by.as('post', `/games/room/${where.id}`, { game, options });
const act = (who, g, body) => who.as('post', `/games/${g.id}/act`, body);

describe('games in a room', () => {
  it('opens a table, fills it, plays to the end and counts the result', async () => {
    const s = openSocket(b.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: r.id });
    const g = (await open(a, 'connect4')).data;
    expect(g).toMatchObject({ status: 'lobby', game: 'connect4' });
    expect((await a.as('post', `/games/${g.id}/start`)).error.code).toBe('GAME_NEEDS_PLAYERS');
    expect((await s.next('game:update', (x) => x.id === g.id)).players).toHaveLength(1);
    await b.as('post', `/games/${g.id}/join`);
    expect((await owner.as('post', `/games/${g.id}/join`)).error.code).toBe('GAME_FULL');
    expect((await b.as('post', `/games/${g.id}/start`)).error.code).toBe('FORBIDDEN');
    let now = (await a.as('post', `/games/${g.id}/start`)).data;
    const seats = now.view.players.map((p) => (p.user === a.id ? a : b));
    const [first, second] = now.view.turn === 0 ? seats : [seats[1], seats[0]];
    expect((await act(second, g, { type: 'drop', col: 0 })).error.code).toBe('NOT_YOUR_TURN');
    for (let i = 0; i < 3; i += 1) { await act(first, g, { type: 'drop', col: 0 }); await act(second, g, { type: 'drop', col: 1 }); }
    now = (await act(first, g, { type: 'drop', col: 0 })).data;
    expect(now.status).toBe('ended');
    expect(now.result[0]).toMatchObject({ userId: first.id, place: 1 });
    expect(now.view.line).toHaveLength(4);
    expect((await act(second, g, { type: 'drop', col: 1 })).error.code).toBe('GAME_OVER');
    expect((await a.as('get', '/games/leaders')).data).toMatchObject([{ wins: 1, played: 1 }]);
    const said = (await a.as('get', `/rooms/${r.id}/messages`)).data.items.map((m) => m.system?.key);
    expect(said).toEqual(expect.arrayContaining(['game_open', 'game_won']));
    expect((await a.as('get', `/rooms/${r.id}`)).data.playing).toBe(0);
  });
  it('keeps the dice and the hands on the server', async () => {
    const s = openSocket(b.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: r.id });
    const g = (await open(a, 'domino')).data;
    await b.as('post', `/games/${g.id}/join`);
    const mine = (await a.as('post', `/games/${g.id}/start`)).data;
    expect(mine.mine.hand).toHaveLength(7);
    const shown = await s.next('game:update', (x) => x.status === 'live');
    expect(shown.mine).toBeNull();
    expect(JSON.stringify(shown.view)).not.toContain('hand');
    expect((await s.next('game:mine', (x) => x.id === g.id)).mine.hand).toHaveLength(7);
    expect((await owner.as('get', `/games/${g.id}`)).data.mine).toBeNull();
    const l = (await open(a, 'ludo', { tokens: 2 })).data;
    await b.as('post', `/games/${l.id}/join`);
    const live = (await a.as('post', `/games/${l.id}/start`)).data;
    const who = live.view.players[live.view.turn].user === a.id ? a : b;
    const rolled = (await act(who, l, { type: 'roll', dice: 6 })).data;
    expect(rolled.last).toMatchObject({ kind: 'roll' });
    expect(rolled.last.dice).toBeGreaterThan(0);
  });
  it('moves by itself for someone who is away, and drops them in the end', async () => {
    const l = (await open(a, 'ludo', { tokens: 2 })).data;
    await b.as('post', `/games/${l.id}/join`);
    await a.as('post', `/games/${l.id}/start`);
    for (let i = 0; i < 400 && (await GameSession.findById(l.id).lean()).status === 'live'; i += 1) await later((i + 1) * 60_000);
    expect((await GameSession.findById(l.id).lean()).status).toBe('ended');
  });
  it('answers many people at the same moment without losing one', async () => {
    await seedCatalog();
    const g = (await open(a, 'quiz', { rounds: 5, seconds: 20 })).data;
    const live = (await a.as('post', `/games/${g.id}/start`)).data;
    expect(live.view.question.answer).toBeUndefined();
    expect(live.view.question.optionsAr).toHaveLength(4);
    const people = [owner, b, ...await Promise.all(Array.from({ length: 8 }, (_, i) => newUser(`ل${i}`)))];
    for (const p of people.slice(2)) await p.as('post', `/rooms/${r.id}/join`);
    const all = await Promise.all(people.map((p) => act(p, g, { type: 'answer', round: 0, choice: 0 })));
    expect(all.map((x) => x.status)).toEqual(people.map(() => 200));
    expect((await GameSession.findById(g.id).lean()).state.answers).toSatisfy((x) => Object.keys(x).length === 10);
    expect((await act(b, g, { type: 'answer', round: 0, choice: 1 })).error.code).toBe('GAME_MOVE');
    const end = (await act(a, g, { type: 'answer', round: 0, choice: 1 })).data; // the last one to answer opens the result at once
    expect(end.view.phase).toBe('reveal');
    expect(end.view.question.answer).toBeTypeOf('number');
    expect(end.view.picked.reduce((x, y) => x + y)).toBe(11);
  });
  it('plays the secret word without giving it away', async () => {
    await seedCatalog();
    const g = (await open(a, 'word')).data;
    await b.as('post', `/games/${g.id}/join`);
    const s = (await a.as('post', `/games/${g.id}/start`)).data;
    const [teller, other] = s.view.teller === a.id ? [a, b] : [b, a];
    const { word } = (await teller.as('get', `/games/${g.id}`)).data.mine;
    expect((await other.as('get', `/games/${g.id}`)).data.mine).toBeNull();
    expect((await other.as('get', `/games/${g.id}`)).data.view.word).toBeNull();
    expect((await act(teller, g, { type: 'hint', text: `هو ${word.ar}` })).error.code).toBe('SAID_THE_WORD');
    expect((await act(teller, g, { type: 'hint', text: 'يا شرموط' })).error.code).toBe('CONTENT_RESTRICTED');
    expect((await act(teller, g, { type: 'hint', text: 'شيء تعرفه' })).status).toBe(200);
    const done = (await act(other, g, { type: 'guess', text: word.ar.replace(/^ال/, '') })).data;
    expect(done.view).toMatchObject({ phase: 'reveal', solvedBy: other.id, word });
    expect(done.view.scores[other.id]).toBeGreaterThanOrEqual(100);
  });
  it('lets the audience vote on the talent stage, but not for oneself', async () => {
    const g = (await open(a, 'talent')).data;
    await b.as('post', `/games/${g.id}/join`);
    await a.as('post', `/games/${g.id}/start`);
    await act(a, g, { type: 'finish' });
    expect((await act(a, g, { type: 'vote', stars: 10 })).error.code).toBe('GAME_MOVE');
    await act(owner, g, { type: 'vote', stars: 8 });
    await act(b, g, { type: 'vote', stars: 5 });
    await later(21_000);
    expect((await a.as('get', `/games/${g.id}`)).data.view.players[0].score).toBe(6.5);
  });
  it('obeys the creator: off, staff only, one game closed', async () => {
    const rules = (who, body) => who.as('patch', `/games/room/${r.id}`, body);
    expect((await rules(a, { enabled: false })).error.code).toBe('FORBIDDEN');
    const g = (await open(a, 'connect4')).data;
    expect((await rules(owner, { enabled: false })).data).toMatchObject({ open: false, items: [] });
    expect((await GameSession.findById(g.id).lean()).status).toBe('cancelled');
    expect((await open(a, 'connect4')).error.code).toBe('GAMES_OFF');
    await rules(owner, { enabled: true, who: 'staff', off: ['ludo'] });
    expect((await open(a, 'connect4')).error.code).toBe('FORBIDDEN');
    expect((await open(owner, 'ludo')).error.code).toBe('GAMES_OFF');
    expect((await open(owner, 'connect4')).status).toBe(201);
    await updateSettings({ games: { enabled: false } });
    expect((await open(owner, 'connect4')).error.code).toBe('GAMES_OFF');
  });
  it('closes the seat of someone who leaves the room, and respects limits of the team', async () => {
    const g = (await open(a, 'connect4')).data;
    await b.as('post', `/games/${g.id}/join`);
    await a.as('post', `/games/${g.id}/start`);
    await b.as('post', `/rooms/${r.id}/leave`);
    expect((await GameSession.findById(g.id).lean())).toMatchObject({ status: 'ended' });
    expect((await act(b, g, { type: 'drop', col: 1 })).error.code).toBe('NOT_MEMBER');
    await boss.as('post', `/admin/users/${a.id}/limits`, { features: ['games'], reason: 'غش متكرر' });
    expect((await open(a, 'connect4')).error.code).toBe('FEATURE_BLOCKED');
  });
  it('shows the team what is played and lets them stop it', async () => {
    const g = (await open(a, 'connect4')).data;
    expect((await boss.as('get', '/admin/games')).data.live).toMatchObject([{ id: g.id, players: 1 }]);
    expect((await boss.as('post', `/admin/games/${g.id}/stop`, { reason: 'اختبار' })).status).toBe(200);
    expect((await boss.as('get', '/admin/games')).data.live).toHaveLength(0);
  });
});

describe('room against room', () => {
  let other; let chief; let rival;
  beforeEach(async () => { other = await newUser('قائد'); chief = await newUser('ضيف'); rival = await room(other, chief); });
  it('counts gifts and messages of both rooms, and names a winner', async () => {
    await seedCatalog(); await coins(a, 1000);
    expect((await a.as('post', '/battles', { roomId: r.id, rivalId: rival.id, kind: 'pk' })).error.code).toBe('FORBIDDEN');
    expect((await owner.as('get', '/battles/rivals', undefined, { query: { roomId: r.id } })).data.map((x) => x.id)).toEqual([rival.id]);
    const m = (await owner.as('post', '/battles', { roomId: r.id, rivalId: rival.id, kind: 'pk', minutes: 5 })).data;
    expect((await owner.as('post', `/battles/${m.id}/accept`)).error.code).toBe('NOT_MEMBER');
    expect((await other.as('get', `/battles/room/${rival.id}`)).data.invitations).toHaveLength(1);
    const s = openSocket(chief.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: rival.id });
    expect((await other.as('post', `/battles/${m.id}/accept`)).data).toMatchObject({ status: 'live', scores: [0, 0] });
    const rose = await Catalog.gifts.findOne({ nameEn: 'Rose' }).lean();
    await a.as('post', '/gifts/send', { giftId: rose._id, toUserId: b.id, quantity: 3, place: { kind: 'room', id: r.id }, idempotencyKey: key() });
    await chief.as('post', `/rooms/${rival.id}/messages`, text('يلا يا شباب'));
    await chief.as('post', `/rooms/${rival.id}/messages`, text('كمان'));
    expect((await s.next('battle:score', (x) => x.side === 0)).scores[0]).toBe(30);
    expect((await Battle.findById(m.id).lean()).scores).toEqual([30, 1]);
    expect((await a.as('get', `/battles/${m.id}/helpers`)).data[0]).toMatchObject([{ points: 30 }]);
    await tickBattles(new Date(Date.now() + 6 * 60_000));
    const done = (await a.as('get', `/battles/room/${r.id}`)).data;
    expect(done).toMatchObject({ now: null, wins: 1, last: [{ winnerId: r.id, scores: [30, 1] }] });
    expect((await other.as('get', `/rooms/${rival.id}`)).data.battle).toBe(false);
    expect(await balance(a)).toBe(970 + (await Claim.find({ user: a.id }).lean()).reduce((n, c) => n + c.coins, 0));
  });
  it('plays one race in both rooms and adds up the best of each', async () => {
    const m = (await owner.as('post', '/battles', { roomId: r.id, rivalId: rival.id, kind: 'race', options: { goal: 10 } })).data;
    const live = (await other.as('post', `/battles/${m.id}/accept`)).data;
    expect((await a.as('post', `/games/${live.gameId}/join`)).data.players[0].team).toBe(0);
    expect((await chief.as('post', `/games/${live.gameId}/join`)).data.players[1].team).toBe(1);
    await later(31_000);
    for (let i = 0; i < 3; i += 1) { const doc = await GameSession.findById(live.gameId).lean(); const me = doc.state.runners[chief.id]; expect((await act(chief, { id: live.gameId }, { type: 'answer', n: me.n, choice: me.q.answer })).status).toBe(200); }
    const seen = (await a.as('get', `/games/${live.gameId}`)).data;
    expect(seen.teams).toEqual([0, 3]);
    expect(JSON.stringify(seen)).not.toContain('"answer"');
    await later(200_000);
    expect((await Battle.findById(m.id).lean())).toMatchObject({ status: 'ended', scores: [0, 30] });
    expect(String((await Battle.findById(m.id).lean()).winner)).toBe(rival.id);
  });
  it('respects a room that refuses challenges', async () => {
    await other.as('patch', `/games/room/${rival.id}`, { battles: false });
    expect((await owner.as('post', '/battles', { roomId: r.id, rivalId: rival.id, kind: 'pk' })).error.code).toBe('GAMES_OFF');
    await other.as('patch', `/games/room/${rival.id}`, { battles: true });
    const m = (await owner.as('post', '/battles', { roomId: r.id, rivalId: rival.id, kind: 'pk' })).data;
    await other.as('post', `/battles/${m.id}/end`);
    expect((await Battle.findById(m.id).lean()).status).toBe('declined');
  });
});

describe('levels, missions and streaks', () => {
  it('counts the first opening of a day once', async () => {
    const one = openSocket(a.token); await one.ready();
    expect(await one.next('growth:open')).toMatchObject({ points: 10, days: 1 });
    const two = openSocket(a.token); await two.ready();
    expect(await two.silent('growth:open')).toBe(true);
    expect((await UserStat.findOne({ user: a.id }).lean()).c.daysOpen).toBe(1);
  });
  it('raises the level, pays for it once, and stops at the daily cap', async () => {
    await updateSettings({ growth: { xpRoomMessage: 30, dailyCap: 100, levelCoins: 7 } });
    const s = openSocket(a.token); await s.ready(); await s.next('growth:open');
    for (let i = 0; i < 6; i += 1) await a.as('post', `/rooms/${r.id}/messages`, text(`رسالة رقم ${i}`));
    expect((await s.next('level:up', (x) => x.level === 2)).coins).toBe(7);
    const g = (await a.as('get', '/growth')).data;
    expect(g).toMatchObject({ today: 100, cap: 100, level: 2 });
    expect(await balance(a)).toBe(7);
  });
  it('gives a finished mission once', async () => {
    const m = await Catalog.missions.create({ nameAr: 'اكتب', nameEn: 'Write', icon: '', period: 'daily', metric: 'roomMessages', target: 2, coins: 4, points: 10, active: true, order: 0 });
    const claim = () => a.as('post', `/growth/missions/${m._id}/claim`);
    expect((await claim()).error.code).toBe('NOT_AVAILABLE');
    for (const t of ['أهلًا', 'بكم']) await a.as('post', `/rooms/${r.id}/messages`, text(t));
    const both = await Promise.all([claim(), claim()]);
    expect(both.map((x) => x.status).sort()).toEqual([200, 409]);
    expect(await balance(a)).toBe(4);
    expect(await reconcile()).toEqual([]);
  });
  it('builds a streak only when both wrote, and breaks it after a missed day', async () => {
    const chat = await openChat(a, b);
    const say = (who, t) => who.as('post', `/chats/${chat.id}/messages`, text(t));
    await say(a, 'هلا'); await say(a, 'وينك');
    expect((await a.as('get', '/growth/streaks')).data).toEqual([]);
    await say(b, 'موجود');
    expect((await a.as('get', '/growth/streaks')).data).toMatchObject([{ userId: b.id, count: 1, done: true }]);
    const clear = async (day, count) => { const { redis } = await import('../src/lib/infra.js'); for (const k of await redis.keys('streak:*')) await redis.del(k); await ChatStreak.updateMany({}, { day, count, wrote: {} }); };
    await clear(dayBefore(1), 4); await say(a, '١'); await say(b, '٢');
    expect((await b.as('get', '/growth/streaks')).data[0].count).toBe(5);
    await clear(dayBefore(2), 9); await say(a, '١'); await say(b, '٢');
    expect((await b.as('get', '/growth/streaks')).data[0].count).toBe(1);
  });
  it('runs a season with more points and prizes', async () => {
    const season = await Catalog.seasons.create({ nameAr: 'رمضان', nameEn: 'Ramadan', effect: 'lanterns', pointsPercent: 200, startsAt: new Date(Date.now() - 1000), endsAt: new Date(Date.now() + 1e6), active: true, order: 0 });
    const prize = await Catalog['season-rewards'].create({ season: season._id, nameAr: 'فانوس', nameEn: 'Lantern', points: 20, coins: 9, active: true, order: 0 });
    forgetSeason();
    await track(a.id, 'daysOpen');
    const g = (await a.as('get', '/growth')).data;
    expect(g.season).toMatchObject({ points: 20, place: 1, rewards: [{ ready: true }] });
    expect((await a.as('post', `/growth/season/${prize._id}/claim`)).data.season.rewards[0].claimed).toBe(true);
    expect((await a.as('post', `/growth/season/${prize._id}/claim`)).error.code).toBe('CONFLICT');
    expect(await balance(a)).toBe(9);
    expect((await a.as('get', '/growth/season/leaders')).data[0].user.id).toBe(a.id);
  });
});

describe('invitation links', () => {
  const join = (code, ip) => call('post', '/auth/register', { body: account({ inviteCode: code }), ip });
  it('pays the owner of the link, then again when the friend is active', async () => {
    const link = (await a.as('get', '/invite')).data;
    expect((await join('NOPE123', '9.9.9.1')).error.code).toBe('INVITE_CODE');
    const made = await join(link.code.toLowerCase(), '9.9.9.1');
    expect(made.status).toBe(201);
    expect(await balance(a)).toBe(10);
    const me = made.data.user.id;
    expect((await call('get', '/wallet', { token: made.data.tokens.accessToken })).data.balance).toBe(20);
    await UserStat.updateOne({ user: me }, { $set: { 'c.daysOpen': 1, 'c.messages': 5 } }, { upsert: true });
    await track(me, 'daysOpen'); await track(me, 'daysOpen');
    expect(await balance(a)).toBe(50);
    expect((await a.as('get', '/invite')).data).toMatchObject({ joined: 1, active: 1, earned: 50 });
    expect((await a.as('get', '/invite/friends')).data.items[0]).toMatchObject({ status: 'active', coins: 50 });
  });
  it('holds accounts from the same network until the team decides', async () => {
    const link = (await a.as('get', '/invite')).data;
    const { Session } = await import('../src/modules/auth/auth.models.js');
    const { ip } = await Session.findOne({ user: a.id }).lean();
    await join(link.code, ip);
    expect(await balance(a)).toBe(0);
    const row = (await boss.as('get', '/admin/referrals', undefined, { query: { status: 'review' } })).data.items[0];
    expect(row).toMatchObject({ why: 'same_network', inviter: { id: a.id } });
    expect((await boss.as('post', `/admin/referrals/${row.id}`, { accept: true, reason: 'أخوه فعلًا' })).data.status).toBe('joined');
    expect(await balance(a)).toBe(10);
  });
  it('shows a public page that survives a strange name, and remembers the visitor', async () => {
    const request = (await import('supertest')).default; const { createApp } = await import('../src/app.js');
    const web = request(createApp());
    const bad = await newUser('<b>x</b>');
    const link = (await bad.as('get', '/invite')).data;
    const res = await web.get(`/i/${link.code}`);
    expect(res.status).toBe(200); expect(res.text).toContain(link.code); expect(res.text).not.toContain('<b>x</b>');
    expect((await web.get('/i/ZZZZZZZ')).status).toBe(404);
    expect((await web.get('/api/v1/invite/guess')).body.data.code).toBe(link.code);
    await updateSettings({ referral: { androidUrl: 'https://example.com/samar.apk' } });
    expect((await web.get(`/i/${link.code}/android`)).headers.location).toBe('https://example.com/samar.apk');
    expect((await bad.as('get', '/invite')).data).toMatchObject({ visits: 1, downloads: 1 });
  });
});

describe('families', () => {
  const input = { name: 'نجوم الليل', tag: 'نجوم', emblem: 'lion', colors: ['#E9B949', '#3B8BE8'] };
  it('costs coins, takes members, and pays the weekly goal to those who helped', async () => {
    expect((await a.as('post', '/families', { ...input, idempotencyKey: key() })).error.code).toBe('INSUFFICIENT_COINS');
    await coins(a, 600);
    const mine = (await a.as('post', '/families', { ...input, idempotencyKey: key() })).data;
    expect(mine).toMatchObject({ role: 'owner', family: { members: 1 } });
    expect(await balance(a)).toBe(100);
    const f = mine.family.id;
    expect((await b.as('post', `/families/${f}/join`)).data.state).toBe('pending');
    expect((await a.as('get', `/families/${f}`)).data.requests).toHaveLength(1);
    await a.as('post', `/families/${f}/members/${b.id}/accept`);
    expect((await b.as('get', '/users/me')).status).toBe(200);
    expect((await a.as('get', `/users/${b.id}`)).data.look.family).toMatchObject({ tag: 'نجوم' });
    await updateSettings({ families: { weeklyGoal: 10, weeklyCoins: 5 } });
    await track(b.id, 'daysOpen');
    expect((await a.as('get', '/families/mine')).data.goalReady).toBe(false); // the owner did nothing yet
    expect((await b.as('post', '/families/goal')).data).toMatchObject({ goalClaimed: true });
    expect((await b.as('post', '/families/goal')).error.code).toBe('CONFLICT');
    expect((await a.as('delete', `/families/${f}/members/${a.id}`)).error.code).toBe('OWNER_PROTECTED');
    expect((await b.as('delete', `/families/${f}/members/${a.id}`)).error.code).toBe('FORBIDDEN');
    await a.as('put', `/families/${f}/members/${b.id}/role`, { role: 'owner' });
    expect((await a.as('delete', `/families/${f}/members/${a.id}`)).status).toBe(200);
    expect((await owner.as('get', '/families')).data[0]).toMatchObject({ members: 1, week: 10, ownerId: b.id });
    expect((await boss.as('delete', `/admin/families/${f}`, { reason: 'اسم مخالف' })).status).toBe(200);
    expect((await b.as('get', '/families/mine')).data.family).toBeNull();
  });
  it('starts the week on Saturday', () => { expect(weekStart(Date.parse('2026-12-20T12:00:00Z'))).toBe('2026-12-19'); expect(weekStart(Date.parse('2026-12-19T12:00:00Z'))).toBe('2026-12-19'); expect(weekStart(Date.parse('2026-12-18T12:00:00Z'))).toBe('2026-12-12'); });
});

describe('together', () => {
  it('joins two friends in a bond', async () => {
    expect((await a.as('post', `/together/bonds/${b.id}`, { kind: 'duo' })).error.code).toBe('PRIVACY_RESTRICTED');
    await befriend(a, b);
    await a.as('post', `/together/bonds/${b.id}`, { kind: 'duo' });
    const [bond] = (await b.as('get', '/together/bonds')).data;
    expect((await a.as('post', `/together/bonds/${bond.id}/accept`)).error.code).toBe('NOT_FOUND');
    await b.as('post', `/together/bonds/${bond.id}/accept`);
    expect((await owner.as('get', `/together/bonds/${a.id}`)).data).toMatchObject([{ kind: 'duo', days: 1, user: { id: b.id } }]);
    await befriend(a, owner);
    expect((await a.as('post', `/together/bonds/${owner.id}`, { kind: 'duo' })).error.code).toBe('LIMIT_REACHED');
    const s = openSocket(a.token); await s.ready(); await s.ask('space:enter', { kind: 'room', id: r.id });
    const t = openSocket(b.token); await t.ready(); await t.ask('space:enter', { kind: 'room', id: r.id });
    expect((await s.next('room:entrance', (x) => x.user.id === b.id)).partner).toMatchObject({ id: a.id });
  });
  it('announces a meet and tells those who wait', async () => {
    const at = new Date(Date.now() + 3600_000).toISOString();
    expect((await a.as('post', `/together/rooms/${r.id}/meets`, { title: 'سهرة شعر', at })).error.code).toBe('FORBIDDEN');
    const m = (await owner.as('post', `/together/rooms/${r.id}/meets`, { title: 'سهرة شعر', at })).data;
    await a.as('put', `/together/meets/${m.id}/remind`, { on: true });
    await a.as('put', `/together/meets/${m.id}/remind`, { on: true });
    expect((await b.as('get', '/together/meets')).data).toMatchObject([{ title: 'سهرة شعر', count: 2, mine: false }]);
    await startMeets(new Date(Date.now() + 3601_000)); await startMeets(new Date(Date.now() + 3601_000));
    expect((await a.as('get', '/notifications')).data.items.filter((n) => n.data.event === 'meet_start')).toHaveLength(1);
  });
  it('watches one video, steered by staff only', async () => {
    for (const v of ['dQw4w9WgXcQ', 'https://youtu.be/dQw4w9WgXcQ?si=x', 'https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=3', 'https://www.youtube.com/shorts/dQw4w9WgXcQ']) expect(videoId(v)).toBe('dQw4w9WgXcQ');
    for (const v of ['https://evil.com/watch?v=dQw4w9WgXcQ', "x');alert(1)//", 'https://youtube.com/watch?v=short']) expect(videoId(v)).toBeNull();
    expect((await a.as('put', `/together/rooms/${r.id}/watch`, { link: 'dQw4w9WgXcQ' })).error.code).toBe('FORBIDDEN');
    await owner.as('put', `/together/rooms/${r.id}/watch`, { link: 'https://youtu.be/dQw4w9WgXcQ', position: 30 });
    expect((await a.as('get', `/together/rooms/${r.id}/watch`)).data).toMatchObject({ video: 'dQw4w9WgXcQ', playing: true });
    await owner.as('delete', `/together/rooms/${r.id}/watch`);
    expect((await a.as('get', `/together/rooms/${r.id}/watch`)).data).toBeNull();
  });
  it('keeps voice matching closed until it is set up', async () => {
    expect((await a.as('post', '/match/join', { adult: true })).error.code).toBe('NOT_AVAILABLE');
    await updateSettings({ match: { enabled: true } });
    expect((await a.as('post', '/match/join', {})).error.code).toBe('VALIDATION_ERROR');
    expect((await a.as('post', '/match/join', { adult: true })).error.code).toBe('AUDIO_NOT_CONFIGURED');
  });
});

describe('earnings of room creators', () => {
  it('counts bought coins only, and pays once', async () => {
    await seedCatalog(); await updateSettings({ earnings: { enabled: true, percent: 10, cashOut: true, minCoins: 50, coinsPerUnit: 20 } });
    const gift = await Catalog.gifts.findOne({ nameEn: 'Diamond' }).lean(); // 1000
    const send = (quantity) => a.as('post', '/gifts/send', { giftId: gift._id, toUserId: b.id, quantity, place: { kind: 'room', id: r.id }, idempotencyKey: key() });
    await coins(a, 1000); await send(1);
    expect((await owner.as('get', '/earnings')).data.balance).toBe(0); // free coins never become money
    await charge(a, 2000); await send(2);
    expect((await owner.as('get', '/earnings')).data).toMatchObject({ balance: 200, total: 200 });
    const k = key();
    for (let i = 0; i < 2; i += 1) await owner.as('post', '/earnings/to-coins', { coins: 50, idempotencyKey: k });
    expect((await owner.as('get', '/earnings')).data.balance).toBe(150);
    expect((await owner.as('post', '/earnings/payout', { coins: 900, method: 'محفظة', details: '0100', idempotencyKey: key() })).error.code).toBe('LIMIT_REACHED');
    await owner.as('post', '/earnings/payout', { coins: 100, method: 'محفظة', details: '0100', idempotencyKey: key() });
    const [p] = (await boss.as('get', '/admin/earnings/payouts')).data.items;
    expect(p).toMatchObject({ amountMinor: 500, currency: 'EGP', details: '0100' });
    await boss.as('post', `/admin/earnings/payouts/${p.id}`, { paid: false, note: 'رقم خطأ' });
    expect((await boss.as('post', `/admin/earnings/payouts/${p.id}`, { paid: true, note: 'مرة ثانية' })).error.code).toBe('CONFLICT');
    expect((await owner.as('get', '/earnings')).data).toMatchObject({ balance: 150, payouts: [{ status: 'rejected' }] });
    expect(await reconcile()).toEqual([]);
  });
});

describe('help from the customer service account', () => {
  it('answers help, a number and a name, and stays quiet otherwise', async () => {
    await seedCatalog(); await teamAccount({ role: 'support', username: 'samar.merchant', email: 'm@samar.app', name: 'خدمة عملاء سمر' }); forgetAgents();
    const { account: card, topics } = (await a.as('get', '/help')).data;
    expect(card.username).toBe('samar.merchant');
    const chat = (await a.as('post', '/chats', { userId: card.id })).data;
    const say = (t) => a.as('post', `/chats/${chat.id}/messages`, text(t));
    const last = async () => (await a.as('get', `/chats/${chat.id}/messages`)).data.items.map((m) => ({ me: m.senderId === a.id, text: m.text }));
    await say('عندي مشكلة في الشحن');
    expect((await last()).filter((m) => !m.me)).toHaveLength(0);
    await say('Help');
    const said = (await last()).filter((m) => !m.me);
    expect(said).toHaveLength(1); expect(said[0].text).toContain('لودو');
    await say(String(topics.findIndex((t) => t.key === 'ludo') + 1));
    expect((await last()).filter((m) => !m.me).some((m) => m.text.includes('النرد يرميه الخادم'))).toBe(true);
    await say('help دومينو');
    expect((await last()).filter((m) => !m.me)).toHaveLength(3);
    expect((await helpFor('شرح الشطرنج', 'en')).text).toContain('Ludo');
  });
});
