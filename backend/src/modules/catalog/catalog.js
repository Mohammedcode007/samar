import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok, page, pageQuery, cursorFilter, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { audit } from '../admin/admin.service.js';

/**
 * Everything the team adds and changes without a new app version. One declaration gives the collection,
 * validation, audited admin endpoints, documentation, and the form in the dashboard.
 */
const text = (max) => z.string().trim().max(max).default('');
const name = { nameAr: z.string().trim().min(1).max(80), nameEn: z.string().trim().min(1).max(80) };
const order = { active: z.boolean().default(true), order: z.number().int().default(0) };
const url = z.union([z.literal(''), z.url({ protocol: /^https$/ })]).default('');
const when = z.union([z.iso.datetime(), z.null()]).default(null);
const window = { startsAt: when, endsAt: when };
const coins = z.number().int().min(0).max(100_000_000);
const color = z.string().regex(/^#[0-9a-fA-F]{6}$/).default('#F5AD4B');
const sku = { skuGoogle: text(150), skuApple: text(150) };
export const RARITIES = ['common', 'uncommon', 'rare', 'epic', 'legendary', 'mythic'];
const rarity = z.enum(RARITIES).default('common');

/** kind → where it is worn. null: owned or granted, never worn. */
export const SLOTS = {
  name_color: 'name_color', message_color: 'message_color', name_animation: 'name_animation', name_style: 'name_style', name_decoration: 'name_decoration',
  frame: 'frame', cover: 'cover', background: 'background', profile_theme: 'profile_theme', profile_effect: 'profile_effect', profile_layout: 'profile_layout',
  status_icon: 'status_icon', name_pet: 'name_pet', profile_music: 'profile_music', entrance: 'entrance', visit_effect: 'visit_effect',
  rank_badge: 'rank_badge', // a VIP crest bought in the store, shown big on the profile
  bubble: 'bubble', message_font: 'message_font', chat_theme: 'chat_theme', wallpaper: 'wallpaper', send_animation: 'send_animation', receive_animation: 'receive_animation',
  read_indicator: 'read_indicator', typing_indicator: 'typing_indicator', audio_effect: 'audio_effect',
  room_theme: 'room:theme', room_decoration: 'room:decoration', room_frame: 'room:frame', room_name: 'room:name', room_badge: 'room:badge',
  entry_message: null, gif_avatar: null, badge: null, sticker_pack: null, reaction_pack: null, publisher: null,
};
/** Animations the app draws itself. A profile effect, an entrance or a gift names one of them. */
export const EFFECTS = ['sparkle', 'hearts', 'petals', 'fireworks', 'confetti', 'stars', 'snow', 'gold_rain', 'butterflies', 'bubbles', 'lightning', 'aurora', 'galaxy', 'fire', 'feathers', 'lanterns', 'crown', 'meteor',
  // Animals and vehicles that cross the whole room (mobile-app/lib/fx/actors.dart).
  'duck', 'bunny', 'kitty', 'puppy', 'panda', 'koala', 'penguin', 'unicorn', 'monkey', 'frog', 'sheep', 'chicken', 'camel', 'owl',
  'lion_roar', 'tiger', 'cheetah', 'wolf', 'bear', 'shark', 'crocodile', 'eagle', 'dragon', 'trex', 'elephant', 'horse_run', 'dolphin',
  'parrot', 'flamingo', 'dove', 'swan', 'giraffe', 'zebra', 'deer', 'kangaroo', 'squirrel', 'fox', 'turtle', 'whale',
  'race_car', 'sports_car', 'moto', 'fire_truck', 'bicycle', 'train', 'plane', 'helicopter', 'rocket'];
/** Sounds the app carries (mobile-app/assets/sounds). Empty: the animal's own sound, or none. */
export const SOUNDS = ['', 'none', 'quack', 'boing', 'meow', 'bark', 'giggle', 'squeak', 'chime', 'laugh', 'ribbit', 'baa', 'cluck', 'gallop', 'hoot', 'roar', 'growl', 'whoosh', 'howl', 'splash', 'snap', 'screech', 'trumpet', 'engine', 'horn', 'siren', 'bell', 'choo', 'jet', 'heli', 'rocket'];
/** Badges the app draws as moving jewels. An empty emblem shows the icon or the picture. */
export const EMBLEMS = ['', 'shield', 'crown', 'star', 'gem', 'wings', 'flame', 'heart', 'moon', 'bolt', 'rose', 'laurel', 'eye', 'sun', 'sword', 'planet', 'lion'];
/** Kinds a person may set for one conversation only. */
export const CHAT_SLOTS = ['chat_theme', 'wallpaper', 'bubble'];

const ARABIC = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/;
/** Letters may be decorated, but must be English ones underneath. */
export const englishOnly = (value) => {
  // NFKC undoes decoration only. foldText would also turn Cyrillic look-alikes into English letters.
  const letters = value.normalize('NFKC').match(/\p{L}/gu) ?? [];
  return letters.length > 0 && letters.every((c) => /[A-Za-z]/.test(c));
};

/** Celebrations the app draws itself (backend/src/art/parties, mobile-app/assets/sounds/party). Another key needs art and sound uploaded. */
export const PARTY_KEYS = ['birthday', 'wedding', 'engagement', 'eid', 'ramadan', 'victory', 'graduation', 'welcome', 'love', 'newyear', 'newbaby', 'anniversary'];

export const RESOURCES = {
  parties: {
    model: 'Party', collection: 'parties', label: 'الاحتفالات', unique: 'key',
    schema: z.object({
      key: z.string().regex(/^[a-z0-9_]{2,30}$/).describe('المعرّف: الاحتفالات الجاهزة لها رسمة وصوت جاهزين، والجديد محتاج رسمة وصوت مرفوعين'),
      ...name, icon: text(16),
      bannerAr: text(80).describe('الكلام على اللافتة بالعربي، و{name} مكان الاسم'), bannerAr2: text(80).describe('اللافتة من غير اسم'),
      bannerEn: text(80), bannerEn2: text(80),
      artUrl: url.describe('العرض الكبير على الشاشة كلها: Lottie (JSON) أو SVG أو صورة متحركة. فاضي = الرسمة الجاهزة'),
      loopUrl: url.describe('الزينة اللي فاضلة فوق الغرفة طول الاحتفال: Lottie أو SVG أو صورة. فاضي = الجاهزة'),
      soundUrl: url.describe('صوت الاحتفال (mp3 أو m4a). فاضي = الصوت الجاهز'),
      color: color, color2: color,
      minutes: z.number().int().min(5).max(720).default(30), staffOnly: z.boolean().default(true).describe('للإدارة بس (لو مش متعلم: أي عضو يقدر)'),
      ...order,
    }),
  },
  'room-categories': { model: 'RoomCategory', collection: 'room_categories', label: 'تصنيفات الغرف', schema: z.object({ ...name, icon: text(16), ...order }) },
  'store-categories': { model: 'StoreCategory', collection: 'store_categories', label: 'أقسام المتجر', unique: 'key', schema: z.object({ key: z.string().regex(/^[a-z_]{2,40}$/), ...name, icon: text(16), ...order }) },
  products: {
    model: 'StoreProduct', collection: 'store_products', label: 'المنتجات',
    schema: z.object({
      ...name, descriptionAr: text(1000), descriptionEn: text(1000), category: z.string().min(1).max(40), kind: z.enum(Object.keys(SLOTS)),
      imageUrl: url,
      artUrl: url.describe('الشكل نفسه، مرفوع: Lottie (JSON) أو PNG/WebP/GIF بخلفية شفافة. للإطار والدخلة وزينة الاسم؛ لو موجود يظهر بدل الرسم الجاهز'),
      soundUrl: url.describe('صوت الدخلة (mp3 أو m4a)'),
      render: z.record(z.string(), z.any()).default({}).describe('شكل المنتج بصيغة JSON، مثل {"type":"gradient","colors":["#F5AD4B","#E0445C"]}'),
      price: coins, salePrice: coins.nullable().default(null), saleStartsAt: when, saleEndsAt: when, rarity,
      ownership: z.enum(['permanent', 'timed', 'consumable']).default('permanent'), durationDays: z.number().int().min(0).max(3650).default(0),
      ...window, limitPerUser: z.number().int().min(0).default(0), stock: z.number().int().min(0).nullable().default(null),
      featured: z.boolean().default(false), exclusive: z.boolean().default(false), seasonal: z.boolean().default(false), vipOnly: z.boolean().default(false),
      badge: id.nullable().default(null), stickerPack: id.nullable().default(null), ...sku, ...order,
    }),
    // A new picture or sound reaches the people already wearing it, not only new buyers.
    changed: async (p) => {
      const Equipped = mongoose.models.UserEquippedItem;
      if (!Equipped) return;
      const set = { 'render.art': p.artUrl || null, 'render.sound': p.soundUrl || null };
      await Equipped.updateMany({ product: p._id }, { $set: set });
    },
    check: async (p) => {
      if (p.ownership === 'timed' && !p.durationDays) return 'durationDays';
      if (['publisher', 'badge'].includes(p.kind) && p.ownership === 'consumable') return 'ownership';
      if (p.kind === 'publisher' && !PUBLISHER_TIERS.includes(p.render?.tier)) return 'render.tier';
      if (p.kind === 'profile_effect' && !EFFECTS.includes(p.render?.effect)) return 'render.effect';
      if (p.kind === 'entrance' && p.render?.effect && !EFFECTS.includes(p.render.effect)) return 'render.effect';
      if (p.kind === 'message_color' && !/^#[0-9a-fA-F]{6}$/.test(p.render?.color ?? '')) return 'render.color';
      if (p.kind === 'sticker_pack' && !await Catalog['sticker-packs'].exists({ _id: p.stickerPack })) return 'stickerPack';
      // Official, security and verification badges can never be sold, whatever the form says.
      if (p.kind === 'badge' && !await Catalog.badges.exists({ _id: p.badge, purchasable: true, official: false })) return 'badge';
      if (['name_style', 'name_decoration'].includes(p.kind)) {
        for (const value of [p.nameEn, p.render?.sample].filter(Boolean)) if (!englishOnly(value)) throw new AppError('NAME_ENGLISH_ONLY');
        if (ARABIC.test(JSON.stringify(p.render ?? {}))) throw new AppError('NAME_ENGLISH_ONLY');
        if (p.kind === 'name_style' && !NAME_STYLES[p.render?.style]) return 'render.style';
      }
      return null;
    },
  },
  'coin-packages': { model: 'CoinPackage', collection: 'coin_packages', label: 'باقات الكوينز', schema: z.object({ ...name, coins: coins.min(1), bonus: coins.default(0), priceMinor: z.number().int().min(0).describe('السعر بأصغر وحدة: 50 جنيهًا = 5000'), currency: z.string().regex(/^[A-Z]{3}$/).default('EGP'), discountPercent: z.number().int().min(0).max(99).default(0), tag: text(30), ...sku, ...window, ...order }) },
  gifts: { model: 'Gift', collection: 'gifts', label: 'الهدايا', schema: z.object({ ...name, icon: text(16), imageUrl: url.describe('صورة متحركة حقيقية للحيوان: WebP أو GIF بخلفية شفافة. لو موجودة تظهر بدل الإيموجي'), animationUrl: url.describe('أو أنيميشن Lottie بصيغة JSON'), price: coins.min(1), rarity, effect: z.enum(EFFECTS).default('sparkle').describe('الحركة التي تظهر في الغرفة عند إرسال الهدية'), seconds: z.number().min(0).max(20).default(0).describe('مدة ظهور الهدية في الغرفة بالثواني (من ٢ إلى ٢٠)؛ ٠ = المدة العادية'), soundUrl: url.describe('صوت خاص بالهدية (mp3 أو m4a)؛ لو موجود يشتغل بدل الصوت الجاهز'), sound: z.enum(SOUNDS).default('').describe('صوت الهدية؛ فارغ = صوت الحيوان نفسه، none = بلا صوت'), plain: z.boolean().default(false).describe('بدون تأثيرات: تظهر الصورة المتحركة والصوت اللي رفعتهم بس، في نص الشاشة، من غير حركة ولا لمعة'), display: z.enum(['small', 'medium', 'large', 'full']).default('medium').describe('حجم الهدية على الشاشة: صغيرة، متوسطة، كبيرة، أو ملء الشاشة'), faces: z.enum(['left', 'right']).default('left').describe('الحيوان في الصورة المتحركة باصص لأي ناحية؟ كل الحيوانات بتعدّي من اليمين لليسار'), category: z.enum(['basic', 'premium', 'animated', 'animals', 'seasonal', 'vip', 'limited']).default('basic'), places: z.array(z.enum(['chat', 'room', 'profile'])).min(1).default(['chat', 'room', 'profile']), limitPerDay: z.number().int().min(0).default(0), ...window, ...order }) },
  'boost-packages': { model: 'BoostPackage', collection: 'boost_packages', label: 'باقات تعزيز الغرف', schema: z.object({ ...name, hours: z.number().int().min(1).max(8760), price: coins.min(1), ...order }) },
  plans: {
    model: 'SubscriptionPlan', collection: 'subscription_plans', label: 'خطط الاشتراك',
    schema: z.object({
      ...name, tier: z.enum(['basic', 'vip', 'premium', 'elite', 'legendary']), price: coins.min(1), days: z.number().int().min(1).max(730).default(30), graceDays: z.number().int().min(0).max(30).default(3),
      benefits: z.object({
        storeDiscountPercent: z.number().int().min(0).max(90).default(0), extraRooms: z.number().int().min(0).max(50).default(0), extraGroups: z.number().int().min(0).max(50).default(0),
        publisherTier: z.enum(['', 'standard', 'premium', 'vip']).default(''), monthlyCoins: z.number().int().min(0).max(1_000_000).default(0), textAr: z.array(z.string().max(120)).max(12).default([]), textEn: z.array(z.string().max(120)).max(12).default([]),
      }).prefault({}),
      badge: id.nullable().default(null), ...sku, ...order,
    }),
  },
  badges: {
    model: 'Badge', collection: 'badges', label: 'الشارات',
    schema: z.object({ ...name, descriptionAr: text(300), descriptionEn: text(300), icon: text(16), emblem: z.enum(EMBLEMS).default('').describe('شارة متحركة يرسمها التطبيق؛ اتركها فارغة لاستخدام الرمز'), colors: z.array(z.string().regex(/^#[0-9a-fA-F]{6}$/)).max(4).default([]).describe('لون المعدن ثم لون الجوهرة، كل لون في سطر'), imageUrl: url, animationUrl: url, color, rarity, category: z.enum(['social', 'activity', 'vip', 'room', 'group', 'event', 'founder', 'seasonal', 'supporter', 'achievement', 'official']).default('social'), scope: z.enum(['global', 'room', 'group']).default('global'), purchasable: z.boolean().default(false), ownerAssignable: z.boolean().default(false), official: z.boolean().default(false), expiresDays: z.number().int().min(0).max(3650).default(0), ...order }),
    check: (b) => (b.official && (b.purchasable || b.ownerAssignable) ? 'official' : null),
  },
  achievements: { model: 'Achievement', collection: 'achievements', label: 'الإنجازات', schema: z.object({ ...name, icon: text(16), metric: z.enum(['messages', 'friends', 'roomsJoined', 'groupsCreated', 'giftsReceived', 'giftsSent', 'streak', 'tweets', 'stories', 'audioMinutes', 'roomMessages']), threshold: z.number().int().min(1), points: z.number().int().min(0).default(10), badge: id.nullable().default(null), ...order }) },
  'sticker-packs': { model: 'StickerPack', collection: 'sticker_packs', label: 'الملصقات', schema: z.object({ ...name, free: z.boolean().default(false), stickers: z.array(z.string().min(1).max(500)).min(1).max(120).describe('رمز تعبيري أو رابط https في كل سطر'), ...order }), check: (p) => (p.stickers.every((s) => s.startsWith('https://') || [...s].length <= 8) ? null : 'stickers') },
  'quiz-questions': {
    model: 'QuizQuestion', collection: 'quiz_questions', label: 'أسئلة المسابقة',
    schema: z.object({ textAr: z.string().trim().min(3).max(250), textEn: text(250), optionsAr: z.array(z.string().trim().min(1).max(80)).min(2).max(4).describe('من إجابتين إلى أربع، كل إجابة في سطر'), optionsEn: z.array(z.string().trim().min(1).max(80)).max(4).default([]).describe('بنفس الترتيب والعدد، أو اتركها فارغة'), answer: z.number().int().min(1).max(4).describe('رقم السطر الصحيح: 1 أو 2 أو 3 أو 4'), category: z.enum(['general', 'geography', 'history', 'science', 'sports', 'arts', 'language', 'egypt']).default('general'), ...order }),
    check: (q) => (q.answer > q.optionsAr.length ? 'answer' : q.optionsEn.length && q.optionsEn.length !== q.optionsAr.length ? 'optionsEn' : null),
  },
  'secret-words': { model: 'SecretWord', collection: 'secret_words', label: 'كلمات لعبة كلمة السر', schema: z.object({ ...name, hint: z.enum(['place', 'animal', 'food', 'thing', 'job', 'person', 'idea']).default('thing').describe('التصنيف الذي يظهر للجميع'), ...order }) },
  missions: { model: 'Mission', collection: 'missions', label: 'المهام', schema: z.object({ ...name, icon: text(16), period: z.enum(['daily', 'weekly']).default('daily'), metric: z.enum(['daysOpen', 'messages', 'roomMessages', 'gamesPlayed', 'gamesWon', 'giftsSent', 'audioMinutes', 'tweets', 'stories', 'chatStreak']), target: z.number().int().min(1).max(100_000), coins: coins.default(0), points: z.number().int().min(0).max(100_000).default(10), ...order }) },
  'level-rewards': { model: 'LevelReward', collection: 'level_rewards', label: 'مكافآت المستويات', schema: z.object({ level: z.number().int().min(2).max(1000), ...name, coins: coins.default(0), badge: id.nullable().default(null), product: id.nullable().default(null), ...order }) },
  seasons: { model: 'Season', collection: 'seasons', label: 'المواسم', schema: z.object({ ...name, descriptionAr: text(500), descriptionEn: text(500), icon: text(16), effect: z.enum(EFFECTS).default('stars').describe('الحركة التي تظهر في الرئيسية طوال الموسم'), color, pointsPercent: z.number().int().min(100).max(500).default(100).describe('100 = عادي، 200 = نقاط مضاعفة'), startsAt: z.iso.datetime(), endsAt: z.iso.datetime(), ...order }), check: (s) => (new Date(s.endsAt) > new Date(s.startsAt) ? null : 'endsAt') },
  'season-rewards': { model: 'SeasonReward', collection: 'season_rewards', label: 'جوائز المواسم', schema: z.object({ season: id, ...name, icon: text(16), points: z.number().int().min(1).max(10_000_000).describe('نقاط الموسم المطلوبة'), coins: coins.default(0), badge: id.nullable().default(null), product: id.nullable().default(null), ...order }), check: async (r) => (await Catalog.seasons.exists({ _id: r.season }) ? null : 'season') },
  'help-topics': { model: 'HelpTopic', collection: 'help_topics', label: 'شرح help في حساب المارشنت', unique: 'key', schema: z.object({ key: z.string().regex(/^[a-z0-9_]{2,40}$/), ...name, icon: text(16), section: z.enum(['app', 'games']).default('app'), textAr: z.string().trim().min(3).max(3000), textEn: z.string().trim().min(3).max(3000), keywords: z.array(z.string().trim().min(1).max(40)).max(30).default([]).describe('كلمات يكتبها المستخدم فيصله هذا الشرح، كلمة في كل سطر'), ...order }) },
  announcements: { model: 'Announcement', collection: 'announcements', label: 'الإعلانات', schema: z.object({ titleAr: z.string().min(1).max(120), titleEn: z.string().min(1).max(120), bodyAr: text(1000), bodyEn: text(1000), imageUrl: url, link: text(300), ...window, ...order }) },
  ranks: {
    model: 'Rank', collection: 'ranks', label: 'الرتب', unique: 'key',
    schema: z.object({
      key: z.string().regex(/^[a-z0-9_]{2,40}$/).describe('اسم قصير بالإنجليزي، مثلًا merchant أو support'), ...name,
      animationUrl: url.describe('رمز الرتبة المتحرك (Lottie JSON)، يظهر في البروفايل'), imageUrl: url.describe('أو صورة (PNG/WebP/GIF)'), color,
      transferCoins: z.boolean().default(false).describe('صاحب الرتبة يقدر يحوّل كوينز لأي حد من شات «إدارة سمر» بكوده السري'),
      dailyLimit: z.number().int().min(0).max(100_000_000).default(0).describe('أقصى كوينز يحوّلها في اليوم (٠ = مفيش تحويل)'),
      ...order,
    }),
  },
  'ranking-art': {
    model: 'RankingArt', collection: 'ranking_art', label: 'زينة صفحة الترتيب', unique: 'place',
    schema: z.object({ place: z.enum(['first', 'second', 'third', 'header']).describe('الأول، التاني، التالت، أو فوق الصفحة'), animationUrl: url.describe('Lottie JSON أو صورة متحركة'), ...order }),
  },
  'saved-replies': { model: 'SavedReply', collection: 'saved_replies', label: 'ردود الدعم الجاهزة', schema: z.object({ title: z.string().min(1).max(80), text: z.string().min(1).max(2000), ...order }) },
  'support-categories': { model: 'SupportCategory', collection: 'support_categories', label: 'أقسام الدعم', unique: 'key', schema: z.object({ key: z.string().regex(/^[a-z_]{2,40}$/), ...name, priority: z.enum(['low', 'normal', 'high', 'urgent']).default('normal'), ...order }) },
};
export const PUBLISHER_TIERS = ['standard', 'premium', 'vip', 'verified', 'creator'];

/** Offsets of Unicode alphabets that have no gaps. */
export const NAME_STYLES = { bold: 0x1d400, bold_italic: 0x1d468, script: 0x1d4d0, fraktur: 0x1d56c, sans: 0x1d5d4, mono: 0x1d670 };
export const stylize = (value, style) => value.replace(/[A-Za-z]/g, (c) => {
  const code = c.charCodeAt(0);
  return String.fromCodePoint(NAME_STYLES[style] + (code < 97 ? code - 65 : code - 97 + 26));
});

const DATES = new Set(['startsAt', 'endsAt', 'saleStartsAt', 'saleEndsAt']);
/** The documents are validated by Zod on every write, so Mongoose only needs loose types. */
export const Catalog = Object.fromEntries(Object.entries(RESOURCES).map(([key, r]) => {
  const fields = Object.fromEntries(Object.keys(r.schema.shape).map((f) => [f, DATES.has(f) ? Date : mongoose.Schema.Types.Mixed]));
  for (const ref of ['badge', 'stickerPack', 'product', 'season']) if (fields[ref]) fields[ref] = mongoose.Schema.Types.ObjectId;
  const schema = new mongoose.Schema({ ...fields, archived: { type: Boolean, default: false } }, { timestamps: true, collection: r.collection, minimize: false });
  if (r.unique) schema.index({ [r.unique]: 1 }, { unique: true, partialFilterExpression: { archived: false } });
  schema.index({ archived: 1, order: 1 });
  return [key, mongoose.model(r.model, schema)];
}));

export const available = (now = new Date()) => ({
  active: true, archived: false,
  $and: [{ $or: [{ startsAt: null }, { startsAt: { $lte: now } }] }, { $or: [{ endsAt: null }, { endsAt: { $gt: now } }] }],
});
export const view = (doc) => { const { _id, __v, archived, skuGoogle, skuApple, ...rest } = doc; return { id: String(_id), ...rest, ...(skuGoogle !== undefined && { skuGoogle, skuApple }) }; };
export const Item = z.looseObject({ id: z.string() });

const api = createApi('Admin catalog', '/api/v1/admin/catalog');
export default api;

const adminView = (d) => ({ ...view(d), archived: d.archived });
async function verify(r, value) {
  const problem = await r.check?.(value);
  if (problem) throw new AppError('VALIDATION_ERROR', { in: 'body', issues: [{ path: problem, message: 'not valid for this item' }] });
}

for (const [key, r] of Object.entries(RESOURCES)) {
  const Model = Catalog[key];
  const patch = z.strictObject(Object.fromEntries(Object.entries(r.schema.shape).map(([k, s]) => [k, (s.def.type === 'default' || s.def.type === 'prefault' ? s.def.innerType : s).optional()])));
  api.route({
    method: 'get', path: `/${key}`, auth: 'admin', permission: 'catalog.read', summary: `List ${key}, with the form description`,
    query: pageQuery(100).extend({ archived: z.enum(['true', 'false']).default('false') }),
    response: page(Item).extend({ label: z.string(), form: z.any() }),
    handler: async ({ query }) => {
      const rows = await Model.find({ archived: query.archived === 'true', ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
      const { items, nextCursor } = paginate(rows, query.limit, '_id');
      return { items: items.map(adminView), nextCursor, label: r.label, form: z.toJSONSchema(r.schema, { io: 'input', unrepresentable: 'any' }) };
    },
  });
  api.route({
    method: 'post', path: `/${key}`, auth: 'admin', permission: 'catalog.write', status: 201, summary: `Add to ${key}`, body: r.schema, response: Item,
    handler: async (ctx) => {
      await verify(r, ctx.body);
      const doc = (await Model.create(ctx.body)).toObject();
      await audit(ctx, `catalog.${key}.create`, { targetType: key, targetId: String(doc._id), after: ctx.body });
      return adminView(doc);
    },
  });
  api.route({
    method: 'patch', path: `/${key}/:id`, auth: 'admin', permission: 'catalog.write', summary: `Change one of ${key}`, params: z.object({ id }), body: patch, response: Item,
    handler: async (ctx) => {
      const before = await Model.findById(ctx.params.id).lean();
      if (!before) throw new AppError('NOT_FOUND');
      await verify(r, { ...before, ...ctx.body });
      const after = await Model.findByIdAndUpdate(before._id, { $set: ctx.body }, { returnDocument: 'after' }).lean();
      await r.changed?.(after);
      await audit(ctx, `catalog.${key}.update`, { targetType: key, targetId: ctx.params.id, before: Object.fromEntries(Object.keys(ctx.body).map((k) => [k, before[k]])), after: ctx.body });
      return adminView(after);
    },
  });
  api.route({
    method: 'delete', path: `/${key}/:id`, auth: 'admin', permission: 'catalog.write', summary: `Remove one of ${key}`,
    description: 'Archived, not erased: people who own it keep it.', params: z.object({ id }), response: ok,
    handler: async (ctx) => {
      if (!await Model.findByIdAndUpdate(ctx.params.id, { archived: true })) throw new AppError('NOT_FOUND');
      await audit(ctx, `catalog.${key}.archive`, { targetType: key, targetId: ctx.params.id });
      return OK;
    },
  });
}
