import mongoose from 'mongoose';
import { z } from 'zod';

// One switch for each place and kind: privateVideo, roomsFiles, groupsVoice…
export const SEND_PLACES = ['private', 'rooms', 'groups'];
export const SEND_KINDS = ['images', 'video', 'voice', 'files'];
const sendSwitches = Object.fromEntries(SEND_PLACES.flatMap((p) => SEND_KINDS.map((k) => [`${p}${k[0].toUpperCase()}${k.slice(1)}`, z.boolean().default(true)])));

const words = z.array(z.string().trim().min(1).max(60)).max(5000);

/** The whole runtime configuration. Defaults live here; the dashboard stores overrides. */
export const settingsSchema = z.object({
  app: z.object({
    nameAr: z.string().min(1).max(40).default('سمر'),
    nameEn: z.string().min(1).max(40).default('Samar'),
    maintenance: z.boolean().default(false),
    minAppVersion: z.string().regex(/^\d+\.\d+\.\d+$/).default('0.1.0'),
  }).prefault({}),
  registration: z.object({
    enabled: z.boolean().default(true),
    maxPerIpPerHour: z.number().int().min(1).max(10000).default(10),
    uniqueNames: z.boolean().default(true).describe('one owner for every name: no username or display name may look like another person\'s'),
    nameMin: z.number().int().min(1).max(10).default(2),
    nameMax: z.number().int().min(10).max(60).default(30),
    bannedWords: words.default(['fuck', 'fucker', 'bitch', 'whore', 'nigger', 'شرموط', 'شرموطه', 'متناك', 'متناكه', 'خول', 'كس امك', 'كسمك', 'عرص', 'قحبه']),
    renamesPerMonth: z.number().int().min(0).max(30).default(3), // changes of the display name in any 30 days; the username never changes
    renamePrice: z.number().int().min(0).max(1_000_000).default(100), // coins for each change; 0 is free
    reservedWords: words.default(['admin', 'administrator', 'moderator', 'official', 'support', 'staff', 'samar team', 'samar official', 'ادمن', 'الادمن', 'الاداره', 'ادارة سمر', 'فريق سمر', 'الدعم', 'الدعم الفني', 'مشرف عام', 'رسمي']),
  }).prefault({}),
  messages: z.object({
    maxLength: z.number().int().min(100).max(20000).default(4000),
    perMinute: z.number().int().min(5).max(600).default(60),
    editWindowMinutes: z.number().int().min(0).max(10080).default(15),
    deleteWindowMinutes: z.number().int().min(0).max(43200).default(2880),
    maxPinned: z.number().int().min(1).max(50).default(5),
    keepDays: z.number().int().min(0).max(3650).default(30).describe('Private messages leave the server after this many days; the phones keep them. 0 = keep on the server'),
  }).prefault({}),
  e2e: z.object({
    backupMb: z.number().int().min(1).max(100).default(20),
  }).prefault({}),
  uploads: z.object({
    imageMb: z.number().min(1).max(50).default(10),
    videoMb: z.number().min(1).max(500).default(50),
    audioMb: z.number().min(1).max(100).default(20),
    documentMb: z.number().min(1).max(100).default(25),
  }).prefault({}),
  social: z.object({
    maxFriends: z.number().int().min(10).max(10000).default(2000),
    requestsPerDay: z.number().int().min(1).max(1000).default(50),
    waves: z.boolean().default(true), // "say hi 👋" from the daily card and from profiles
    wavesPerDay: z.number().int().min(1).max(500).default(40),
    dailyCard: z.number().int().min(3).max(20).default(8), // people on the daily card
  }).prefault({}),
  rooms: z.object({
    creation: z.enum(['everyone', 'vip', 'admins']).default('everyone'),
    uniqueNames: z.boolean().default(true), // no two active rooms with the same name
    maxOwned: z.number().int().min(1).max(100).default(2),
    maxMembers: z.number().int().min(10).max(100000).default(1000),
    boostedSlots: z.number().int().min(1).max(20).default(5),
    dmInvites: z.boolean().default(true), // invitations arrive as a card in the private chat
  }).prefault({}),
  groups: z.object({
    creation: z.enum(['everyone', 'vip', 'admins']).default('everyone'),
    maxOwned: z.number().int().min(1).max(100).default(10),
    maxMembers: z.number().int().min(5).max(5000).default(500),
    keepDays: z.number().int().min(0).max(3650).default(15), // messages of groups are erased from the server after this; 0 keeps them
    dmInvites: z.boolean().default(true),
  }).prefault({}),
  audio: z.object({
    enabled: z.boolean().default(true),
    defaultSeats: z.number().int().min(2).max(20).default(8),
    maxSeats: z.number().int().min(2).max(20).default(12),
    maxSessionMinutes: z.number().int().min(10).max(1440).default(360),
  }).prefault({}),
  economy: z.object({
    giftRewardPercent: z.number().int().min(0).max(100).default(0),
    maxBoostHours: z.number().int().min(1).max(8760).default(720),
    signupCoins: z.number().int().min(0).max(10000).default(0),
    dailyCoins: z.array(z.number().int().min(0).max(10000)).min(1).max(30).default([5, 5, 10, 10, 15, 15, 40]), // one per day in a row; [0] turns it off
    bigGiftCoins: z.number().int().min(0).max(100_000_000).default(5000), // gifts from here up are told to everyone; 0 turns it off
  }).prefault({}),
  stories: z.object({
    enabled: z.boolean().default(true),
    perDay: z.number().int().min(1).max(200).default(20),
    archive: z.boolean().default(true),
    highlights: z.boolean().default(true),
  }).prefault({}),
  tweets: z.object({
    perDay: z.number().int().min(1).max(500).default(30),
    maxLength: z.number().int().min(50).max(5000).default(500),
    editWindowMinutes: z.number().int().min(0).max(10080).default(30),
    videoUploads: z.boolean().default(true),
    videoSeconds: z.number().int().min(5).max(600).default(180), // the longest video a post may carry
    enabled: z.boolean().default(true).describe('Off: nobody can publish a post; reading still works'),
    cooldownMinutes: z.number().int().min(0).max(1440).default(15).describe('Minutes between two posts of one person; 0 = no wait'),
  }).prefault({}),
  // What may be sent where. Text always may; these are the heavier kinds.
  translation: z.object({
    enabled: z.boolean().default(true).describe('The "translate" button; it works on the phone itself, no text leaves it'),
  }).prefault({}),
  send: z.object(sendSwitches).prefault({}),
  support: z.object({
    autoReplyAr: z.string().max(1000).default('وصلتنا رسالتك، وسيرد عليك أحد أفراد الفريق قريبًا.'),
    autoReplyEn: z.string().max(1000).default('We got your message. Someone from the team will reply soon.'),
    maxOpenPerUser: z.number().int().min(1).max(20).default(3),
  }).prefault({}),
  games: z.object({
    enabled: z.boolean().default(true),
    off: words.default([]), // keys of games that are closed everywhere
    perRoom: z.number().int().min(1).max(10).default(3), // tables at the same time in one room
    battles: z.boolean().default(true),
    battleMinutes: z.number().int().min(1).max(60).default(10),
    teamTop: z.number().int().min(1).max(50).default(5), // how many of the best players count for a room
  }).prefault({}),
  // «ساحة سمر»: the card game of the rooms. Coins buy and level up chosen cards at fixed prices;
  // winners get coins from Samar. No one stakes anything.
  arena: z.object({
    winCoins: z.number().int().min(0).max(10_000).default(25),
    secondCoins: z.number().int().min(0).max(10_000).default(10),
    dailyCoinCap: z.number().int().min(0).max(100_000).default(150),
    keysPerWin: z.number().int().min(0).max(10).default(1),
    dailyKeyCap: z.number().int().min(0).max(50).default(3),
    priceFactor: z.number().min(0.1).max(10).default(1), // multiplies every card price and upgrade
  }).prefault({}),
  growth: z.object({
    xpOpen: z.number().int().min(0).max(1000).default(10),
    xpMessage: z.number().int().min(0).max(100).default(1),
    xpRoomMessage: z.number().int().min(0).max(100).default(1),
    xpStreak: z.number().int().min(0).max(1000).default(10),
    xpGame: z.number().int().min(0).max(1000).default(5),
    xpWin: z.number().int().min(0).max(1000).default(15),
    xpGift: z.number().int().min(0).max(1000).default(5),
    xpMinute: z.number().int().min(0).max(100).default(1),
    dailyCap: z.number().int().min(0).max(100000).default(500), // from talking, playing and gifts; 0 has no cap
    levelCoins: z.number().int().min(0).max(100000).default(10), // for each new level, next to what the list of level rewards gives
  }).prefault({}),
  referral: z.object({
    enabled: z.boolean().default(true),
    coinsOnSignup: z.number().int().min(0).max(100000).default(10), // to the owner of the link, when someone installs and registers
    coinsWhenActive: z.number().int().min(0).max(100000).default(40), // and again when that person really uses the app
    coinsForFriend: z.number().int().min(0).max(100000).default(20),
    activeDays: z.number().int().min(1).max(30).default(2),
    activeMessages: z.number().int().min(0).max(1000).default(5),
    maxPerDay: z.number().int().min(1).max(10000).default(20),
    reviewSameNetwork: z.boolean().default(true), // same network as the owner of the link: waits for the team
    siteUrl: z.union([z.literal(''), z.url({ protocol: /^https?$/ })]).default(''), // how phones reach this server; empty uses APP_BASE_URL
    androidUrl: z.union([z.literal(''), z.url({ protocol: /^https?$/ })]).default(''),
    iosUrl: z.union([z.literal(''), z.url({ protocol: /^https?$/ })]).default(''),
    shareAr: z.string().max(300).default('تعال نسهر على سمر: غرف وألعاب وهدايا. حمّله من هنا:'),
    shareEn: z.string().max(300).default('Join me on Samar: rooms, games and gifts. Download it here:'),
  }).prefault({}),
  families: z.object({
    enabled: z.boolean().default(true),
    price: z.number().int().min(0).max(1_000_000).default(500),
    maxMembers: z.number().int().min(5).max(1000).default(50),
    weeklyGoal: z.number().int().min(1).max(10_000_000).default(2000),
    weeklyCoins: z.number().int().min(0).max(100000).default(30), // for each member who helped, when the family reaches the goal
  }).prefault({}),
  earnings: z.object({
    enabled: z.boolean().default(false),
    percent: z.number().int().min(0).max(80).default(10), // of gifts paid with bought coins, to the creator of the room
    minCoins: z.number().int().min(1).max(10_000_000).default(1000),
    coinsPerUnit: z.number().int().min(1).max(1_000_000).default(20), // coins that make one unit of the currency
    currency: z.string().regex(/^[A-Z]{3}$/).default('EGP'),
    cashOut: z.boolean().default(false), // off: earnings can only become coins
  }).prefault({}),
  match: z.object({
    enabled: z.boolean().default(false),
    minutes: z.number().int().min(1).max(15).default(3),
    perDay: z.number().int().min(1).max(500).default(20),
  }).prefault({}),
  bots: z.object({
    enabled: z.boolean().default(true), // the "bot" account fills a room with accounts for its creator
    maxPerRoom: z.number().int().min(1).max(15).default(15),
    badge: z.boolean().default(true), // 🤖 next to their names, so people know who is real
  }).prefault({}),
  calls: z.object({
    voice: z.boolean().default(true), // private voice calls
    video: z.boolean().default(true), // private video calls
    quality: z.union([z.literal(360), z.literal(540), z.literal(720)]).default(540), // the most a camera sends, in lines
    maxVideoLive: z.number().int().min(0).max(10000).default(50), // video calls at once on this server; 0 = no limit
    maxMinutes: z.number().int().min(0).max(600).default(60), // a call ends by itself after this; 0 = no limit
    ringSeconds: z.number().int().min(10).max(120).default(40),
  }).prefault({}),
  music: z.object({
    enabled: z.boolean().default(true), // "شغل اسم الأغنية" in rooms
    perUserHour: z.number().int().min(1).max(100).default(10),
    maxQueue: z.number().int().min(1).max(50).default(20),
    maxMinutes: z.number().int().min(1).max(60).default(10),
  }).prefault({}),
  lively: z.object({
    radio: z.boolean().default(true), // song links played together in rooms
    radioQueue: z.number().int().min(1).max(100).default(30),
    radioPerUser: z.number().int().min(1).max(20).default(5), // waiting songs per person (staff: no limit)
    radioStreamMinutes: z.number().int().min(5).max(600).default(120), // an endless stream gives way after this
    hearts: z.boolean().default(true),
    heatGoal: z.number().int().min(20).max(100000).default(300), // hearts that set off the fireworks
    heatMinutes: z.number().int().min(1).max(120).default(10), // a quiet room cools down
    parties: z.boolean().default(true), // celebrations: birthday, wedding, eid…
    partyGapMinutes: z.number().int().min(0).max(1440).default(2), // between two celebrations of one room
    soundboard: z.boolean().default(true), // applause, zaghrouta, darbuka… heard by the whole room
    soundGapMs: z.number().int().min(300).max(60000).default(1500), // one sound at a time in a room
  }).prefault({}),
  together: z.object({
    watch: z.boolean().default(true),
    meets: z.boolean().default(true),
    bonds: z.boolean().default(true),
  }).prefault({}),
  moderation: z.object({
    blockedDomains: words.default([]),
  }).prefault({}),
});

const unwrap = (s) => (s.def.type === 'prefault' ? s.def.innerType : s);
/** Same shape, everything optional and no defaults filled in: used for PATCH. */
export const settingsPatch = z.strictObject(Object.fromEntries(
  Object.entries(settingsSchema.shape).map(([section, s]) => [
    section,
    z.strictObject(Object.fromEntries(Object.entries(unwrap(s).shape).map(([k, f]) => [k, f.def.innerType.optional()]))).optional(),
  ]),
));

export const SystemSetting = mongoose.model('SystemSetting', new mongoose.Schema({
  _id: { type: String, default: 'global' },
  values: { type: mongoose.Schema.Types.Mixed, default: {} },
}, { timestamps: true, collection: 'system_settings', minimize: false }));

// Short local cache: another instance sees a dashboard change within 10 seconds.
let cached = null;
let cachedAt = 0;
export const clearSettingsCache = () => { cached = null; };

export async function getSettings() {
  if (cached && Date.now() - cachedAt < 10_000) return cached;
  const doc = await SystemSetting.findById('global').lean();
  cached = settingsSchema.parse(doc?.values ?? {});
  cachedAt = Date.now();
  return cached;
}

export async function updateSettings(patch) {
  const set = {};
  for (const [section, fields] of Object.entries(patch)) {
    for (const [key, value] of Object.entries(fields ?? {})) if (value !== undefined) set[`values.${section}.${key}`] = value;
  }
  if (Object.keys(set).length) await SystemSetting.updateOne({ _id: 'global' }, { $set: set }, { upsert: true });
  clearSettingsCache();
  return getSettings();
}
