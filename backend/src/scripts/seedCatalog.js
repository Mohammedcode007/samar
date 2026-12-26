// npm run seed:catalog  →  a starting catalog, so the store, gifts, rooms and support work on day one.
// Safe to run again: it never changes or repeats what is there, it only adds what is missing. Everything can be changed in the dashboard.
import mongoose from 'mongoose';
import { connectDb, redis } from '../lib/infra.js';
import { HELP, LEVELS, MISSIONS, QUESTIONS, WORDS } from './playContent.js';
import { Catalog, RESOURCES } from '../modules/catalog/catalog.js';

const n = (nameAr, nameEn, rest = {}) => ({ nameAr, nameEn, ...rest });
/** The animation of each gift from the first version. */
const FIRST_GIFTS = { Rose: 'petals', Heart: 'hearts', Star: 'stars', Trophy: 'confetti', Crown: 'crown', Diamond: 'sparkle', Rocket: 'meteor', 'Luxury car': 'fireworks', 'Golden lion': 'gold_rain', 'Royal castle': 'fireworks' };
const ordered = (list) => list.map((x, order) => ({ ...x, order }));
async function fill(key, list) {
  const Model = Catalog[key];
  if (await Model.estimatedDocumentCount()) return Model.find().lean();
  const rows = [];
  for (const item of ordered(list)) {
    const value = RESOURCES[key].schema.parse(item);
    const problem = await RESOURCES[key].check?.(value);
    if (problem) throw new Error(`${key}: ${item.nameEn ?? item.title} → ${problem}`);
    rows.push((await Model.create(value)).toObject());
  }
  console.log(`${key}: ${rows.length}`);
  return rows;
}
/** For items that came in a later version: adds each one once, also when the team archived it since. */
async function add(key, list, by = 'nameEn') {
  const Model = Catalog[key];
  const known = new Set(await Model.distinct(by));
  const start = await Model.countDocuments();
  let added = 0;
  for (const item of list.filter((x) => !known.has(x[by]))) {
    const value = RESOURCES[key].schema.parse({ ...item, order: start + added });
    const problem = await RESOURCES[key].check?.(value);
    if (problem) throw new Error(`${key}: ${item.nameEn} → ${problem}`);
    await Model.create(value);
    added += 1;
  }
  if (added) console.log(`${key}: +${added}`);
}
/** A first season of 30 days, so that there is something to play for. The team plans the next ones. */
async function seedSeason() {
  if (await Catalog.seasons.estimatedDocumentCount()) return;
  const season = await Catalog.seasons.create(RESOURCES.seasons.schema.parse({ ...n('موسم البداية', 'Opening season', { icon: '🏮' }), descriptionAr: 'اجمع النقاط من اللعب والكلام وخذ الجوائز قبل نهاية الموسم.', descriptionEn: 'Collect points by playing and talking, and take the prizes before the season ends.', effect: 'lanterns', startsAt: new Date().toISOString(), endsAt: new Date(Date.now() + 30 * 864e5).toISOString() }));
  for (const [i, [points, coins, nameAr, nameEn, icon]] of [[100, 10, 'أول خطوة', 'First step', '🥉'], [500, 30, 'متحمس', 'Keen', '🥈'], [1500, 80, 'نجم الموسم', 'Season star', '🥇'], [4000, 200, 'أسطورة الموسم', 'Season legend', '👑']].entries()) await Catalog['season-rewards'].create(RESOURCES['season-rewards'].schema.parse({ season: String(season._id), points, coins, nameAr, nameEn, icon, order: i }));
  console.log('seasons: 1');
}
export async function seedCatalog() {
  await add('quiz-questions', QUESTIONS, 'textAr');
  await add('secret-words', WORDS, 'nameAr');
  await fill('missions', MISSIONS);
  await add('level-rewards', LEVELS, 'level');
  await add('help-topics', HELP, 'key');
  await seedSeason();
  await fill('room-categories', [n('دردشة', 'Chat', { icon: '💬' }), n('موسيقى', 'Music', { icon: '🎵' }), n('ألعاب', 'Games', { icon: '🎮' }), n('رياضة', 'Sports', { icon: '⚽' }), n('تعليم', 'Learning', { icon: '📚' }), n('شعر وأدب', 'Poetry', { icon: '🖋️' })]);
  await fill('support-categories', [n('مشكلة تقنية', 'Technical problem', { key: 'technical' }), n('مشكلة في الحساب', 'Account', { key: 'account', priority: 'high' }), n('شراء الكوينز', 'Coin purchase', { key: 'coins', priority: 'high' }), n('مشتريات ناقصة', 'Missing purchase', { key: 'missing', priority: 'high' }), n('الهدايا', 'Gifts', { key: 'gifts' }), n('المتجر', 'Store', { key: 'store' }), n('شكوى من غرفة', 'Room complaint', { key: 'room' }), n('شكوى من مجموعة', 'Group complaint', { key: 'group' }), n('إبلاغ عن إساءة', 'Report abuse', { key: 'abuse', priority: 'urgent' }), n('نزاع دفع', 'Payment dispute', { key: 'payment', priority: 'high' }), n('اقتراح', 'Suggestion', { key: 'idea', priority: 'low' }), n('استفسار عام', 'General question', { key: 'general' })]);
  await fill('saved-replies', [{ title: 'طلب تفاصيل', text: 'شكرًا لتواصلك. من فضلك أرسل لقطة شاشة ووقت حدوث المشكلة لنراجعها.' }, { title: 'تم الحل', text: 'تم حل المشكلة. جرّب الآن، ولو تكررت اكتب لنا هنا.' }]);
  await fill('gifts', [n('وردة', 'Rose', { icon: '🌹', price: 10 }), n('قلب', 'Heart', { icon: '❤️', price: 20 }), n('نجمة', 'Star', { icon: '⭐', price: 50 }), n('كأس', 'Trophy', { icon: '🏆', price: 200, category: 'premium', rarity: 'uncommon' }), n('تاج', 'Crown', { icon: '👑', price: 500, category: 'premium', rarity: 'rare' }), n('ألماسة', 'Diamond', { icon: '💎', price: 1000, category: 'animated', rarity: 'rare' }), n('صاروخ', 'Rocket', { icon: '🚀', price: 2500, category: 'animated', rarity: 'epic' }), n('سيارة فاخرة', 'Luxury car', { icon: '🏎️', price: 5000, category: 'animated', rarity: 'epic' }), n('أسد ذهبي', 'Golden lion', { icon: '🦁', price: 10000, category: 'vip', rarity: 'legendary' }), n('قلعة ملكية', 'Royal castle', { icon: '🏰', price: 25000, category: 'animated', rarity: 'mythic' })].map((x) => ({ ...x, effect: FIRST_GIFTS[x.nameEn] })));
  await fill('coin-packages', [['صغيرة', 'Small', 100, 0, 1500], ['أساسية', 'Basic', 500, 25, 6500], ['الأكثر طلبًا', 'Popular', 1200, 100, 14000], ['مميزة', 'Premium', 3000, 350, 32000], ['كبيرة', 'Large', 7000, 1000, 70000], ['VIP', 'VIP', 15000, 3000, 140000]].map(([a, e, coins, bonus, priceMinor], i) => n(a, e, { coins, bonus, priceMinor, tag: i === 2 ? 'popular' : '', skuGoogle: `coins_${coins}`, skuApple: `coins_${coins}` })));
  await fill('boost-packages', [['ساعة', '1 hour', 1, 50], ['٦ ساعات', '6 hours', 6, 250], ['١٢ ساعة', '12 hours', 12, 450], ['يوم', '24 hours', 24, 800], ['٣ أيام', '3 days', 72, 2000], ['أسبوع', '7 days', 168, 4000]].map(([a, e, hours, price]) => n(a, e, { hours, price })));
  const badges = await fill('badges', [
    n('أول رسالة', 'First message', { icon: '✉️', category: 'achievement' }), n('اجتماعي', 'Social', { icon: '🤝', category: 'social', rarity: 'uncommon' }), n('ساهر الشهر', 'Month of nights', { icon: '🌙', category: 'activity', rarity: 'epic' }), n('كريم', 'Generous', { icon: '🎁', category: 'supporter', rarity: 'rare' }),
    n('داعم', 'Supporter', { icon: '💛', category: 'supporter', rarity: 'rare', purchasable: true }), n('VIP', 'VIP', { icon: '👑', category: 'vip', rarity: 'epic' }), n('مؤسس', 'Founder', { icon: '🏛️', category: 'founder', rarity: 'legendary' }), n('فريق سمر', 'Samar staff', { icon: '🛡️', category: 'official', rarity: 'mythic', official: true, color: '#7FD6AE' }),
    ...[['بطل الغرفة', 'Room champion', '🏆'], ['أسطورة الغرفة', 'Room legend', '🔥'], ['أفضل مساهم', 'Top contributor', '🌟'], ['ضيف خاص', 'Special guest', '🎤'], ['عضو موثوق', 'Trusted member', '✅']].map(([a, e, icon]) => n(a, e, { icon, category: 'room', scope: 'room', ownerAssignable: true })),
    ...[['عضو مؤسس', 'Founding member', '🌱'], ['أفضل مساهم', 'Top contributor', '🌟'], ['داعم المجموعة', 'Group supporter', '💚']].map(([a, e, icon]) => n(a, e, { icon, category: 'group', scope: 'group', ownerAssignable: true })),
  ]);
  const badge = (en) => badges.find((b) => b.nameEn === en)?._id.toString() ?? null;
  await fill('achievements', [['أول رسالة', 'First message', '✉️', 'messages', 1, 'First message'], ['١٠٠ رسالة', '100 messages', '💬', 'messages', 100], ['١٠٠٠ رسالة', '1,000 messages', '📣', 'messages', 1000], ['أول صديق', 'First friend', '🤝', 'friends', 1], ['٥٠ صديقًا', '50 friends', '🎉', 'friends', 50, 'Social'], ['أول غرفة', 'First room', '🚪', 'roomsJoined', 1], ['أول مجموعة', 'First group', '👥', 'groupsCreated', 1], ['أول هدية', 'First gift', '🎁', 'giftsReceived', 1], ['كريم', 'Generous', '💝', 'giftsSent', 50, 'Generous'], ['٧ أيام متتالية', '7 day streak', '🔥', 'streak', 7], ['٣٠ يومًا متتالية', '30 day streak', '🌙', 'streak', 30, 'Month of nights']].map(([a, e, icon, metric, threshold, b]) => n(a, e, { icon, metric, threshold, points: Math.min(500, 10 + threshold), badge: b ? badge(b) : null })));
  const [faces] = await fill('sticker-packs', [n('وجوه', 'Faces', { free: true, stickers: ['😀', '😂', '🥰', '😎', '🤔', '😴', '😭', '😡', '🥳', '🤯', '😇', '🙈'] }), n('سهرة', 'Night out', { stickers: ['🌙', '⭐', '🕯️', '☕', '🎶', '🎤', '🪩', '🔥', '🌃', '🍿'] })]);
  const night = await Catalog['sticker-packs'].findOne({ free: false }).lean();
  await fill('store-categories', [['names', 'الأسماء', 'Names', '🔤'], ['frames', 'إطارات الصورة', 'Frames', '🖼️'], ['covers', 'الأغلفة والخلفيات', 'Covers and backgrounds', '🌌'], ['effects', 'التأثيرات', 'Effects', '✨'], ['chat', 'المحادثات', 'Chat', '💬'], ['stickers', 'الملصقات', 'Stickers', '😀'], ['badges', 'الشارات', 'Badges', '🏅'], ['rooms', 'الغرف', 'Rooms', '🎪'], ['publishing', 'النشر', 'Publishing', '📰']].map(([key, a, e, icon]) => n(a, e, { key, icon })));
  const g = (...colors) => ({ type: 'gradient', colors });
  await fill('products', [
    n('اسم بلون الفانوس', 'Lantern name', { category: 'names', kind: 'name_color', render: g('#F5AD4B'), price: 150, featured: true }), n('اسم بتدرج الغروب', 'Sunset name', { category: 'names', kind: 'name_color', render: g('#F5AD4B', '#E0445C'), price: 400, rarity: 'rare', featured: true }), n('اسم يلمع', 'Shimmer name', { category: 'names', kind: 'name_animation', render: { type: 'shimmer' }, price: 900, rarity: 'epic' }),
    n('خط عريض', 'Bold Name', { category: 'names', kind: 'name_style', render: { style: 'bold', sample: 'Samar' }, price: 200 }), n('خط رقعة', 'Script Name', { category: 'names', kind: 'name_style', render: { style: 'script', sample: 'Samar' }, price: 500, rarity: 'rare' }), n('خط قوطي', 'Gothic Name', { category: 'names', kind: 'name_style', render: { style: 'fraktur', sample: 'Samar' }, price: 500, rarity: 'rare' }),
    n('إطار ذهبي', 'Gold frame', { category: 'frames', kind: 'frame', render: { type: 'ring', colors: ['#F7C27A', '#8A5200'] }, price: 300 }), n('إطار زمردي', 'Emerald frame', { category: 'frames', kind: 'frame', render: { type: 'ring', colors: ['#7FD6AE', '#17694A'] }, price: 300 }), n('إطار دوّار', 'Spinning frame', { category: 'frames', kind: 'frame', render: { type: 'ring', colors: ['#F5AD4B', '#E0445C', '#7FD6AE'], spin: true }, price: 1200, rarity: 'epic', exclusive: true }), n('إطار VIP', 'VIP frame', { category: 'frames', kind: 'frame', render: { type: 'ring', colors: ['#FFFFFF', '#F5AD4B'], spin: true }, price: 800, rarity: 'legendary', vipOnly: true }),
    n('غلاف الليل', 'Night cover', { category: 'covers', kind: 'cover', render: g('#0C1715', '#27403A'), price: 250 }), n('غلاف الغروب', 'Sunset cover', { category: 'covers', kind: 'cover', render: g('#E0445C', '#F5AD4B'), price: 350 }), n('خلفية البحر', 'Sea background', { category: 'covers', kind: 'background', render: g('#0E3B43', '#12211E'), price: 350 }),
    n('دخول بالصاروخ', 'Rocket entrance', { category: 'effects', kind: 'entrance', render: { type: 'emoji', value: '🚀' }, price: 700, rarity: 'rare' }), n('دخول ملكي', 'Royal entrance', { category: 'effects', kind: 'entrance', render: { type: 'emoji', value: '👑' }, price: 1500, rarity: 'epic' }), n('زيارة بالورد', 'Roses on visit', { category: 'effects', kind: 'visit_effect', render: { type: 'emoji', value: '🌹' }, price: 400 }), n('أيقونة قمر', 'Moon status', { category: 'effects', kind: 'status_icon', render: { type: 'emoji', value: '🌙' }, price: 100 }),
    n('فقاعات زمردية', 'Emerald bubbles', { category: 'chat', kind: 'bubble', render: g('#17694A', '#2E8B67'), price: 200 }), n('فقاعات الغروب', 'Sunset bubbles', { category: 'chat', kind: 'bubble', render: g('#B3261E', '#C65A11'), price: 350, rarity: 'rare' }), n('خلفية سماء الليل', 'Night sky wallpaper', { category: 'chat', kind: 'wallpaper', render: g('#0C1715', '#1B2A4A'), price: 250 }),
    ...(night ? [n('ملصقات السهرة', 'Night out stickers', { category: 'stickers', kind: 'sticker_pack', stickerPack: String(night._id), price: 200 })] : []), ...(badge('Supporter') ? [n('شارة داعم', 'Supporter badge', { category: 'badges', kind: 'badge', badge: badge('Supporter'), price: 1000, rarity: 'rare' })] : []),
    n('ثيم غرفة الغروب', 'Sunset room', { category: 'rooms', kind: 'room_theme', render: g('#3A1520', '#12211E'), price: 600 }), n('تصريح نشر ٣٠ يومًا', 'Publishing pass, 30 days', { category: 'publishing', kind: 'publisher', render: { tier: 'standard' }, ownership: 'timed', durationDays: 30, price: 500, featured: true }),
  ]);
  await fill('plans', [['basic', 'أساسية', 'Basic', 300, 5, 0, 0, '', 0], ['vip', 'VIP', 'VIP', 900, 10, 1, 5, 'standard', 50], ['premium', 'مميزة', 'Premium', 1800, 15, 2, 10, 'premium', 150], ['elite', 'النخبة', 'Elite', 3500, 20, 4, 20, 'premium', 400], ['legendary', 'الأسطورية', 'Legendary', 8000, 30, 8, 40, 'vip', 1000]].map(([tier, a, e, price, storeDiscountPercent, extraRooms, extraGroups, publisherTier, monthlyCoins]) => n(a, e, { tier, price, badge: tier === 'basic' ? null : badge('VIP'), skuGoogle: `sub_${tier}`, skuApple: `sub_${tier}`, benefits: { storeDiscountPercent, extraRooms, extraGroups, publisherTier, monthlyCoins, textAr: [`خصم ${storeDiscountPercent}% في المتجر`, ...(extraRooms ? [`${extraRooms} غرف إضافية`] : []), ...(publisherTier ? ['نشر المنشورات'] : []), ...(monthlyCoins ? [`${monthlyCoins} كوين هدية`] : [])], textEn: [`${storeDiscountPercent}% off in the store`, ...(extraRooms ? [`${extraRooms} extra rooms`] : []), ...(publisherTier ? ['Publish posts'] : []), ...(monthlyCoins ? [`${monthlyCoins} bonus coins`] : [])] } })));
  await seedLuxury(n, g);
  await seedJewels(n);
  await seedAnimals(n);
  await seedRoomLooks(n);
  await seedPetsAndFrames(n);
  await seedParties();
  return faces;
}

async function seedParties() {
  // Celebrations (v7.15): art in backend/src/art/parties, sounds in the app.
  const party = (key, nameAr, nameEn, icon, bannerAr, bannerAr2, bannerEn, bannerEn2, color, color2) => ({ key, nameAr, nameEn, icon, bannerAr, bannerAr2, bannerEn, bannerEn2, color, color2 });
  await add('parties', [
    party('birthday', 'عيد ميلاد', 'Birthday', '🎂', 'عيد ميلاد سعيد يا {name}', 'عيد ميلاد سعيد', 'Happy birthday {name}', 'Happy birthday', '#FF4FB4', '#FFD25A'),
    party('wedding', 'فرح', 'Wedding', '💍', 'ألف مبروك يا {name}', 'ألف مبروك للعرسان', 'Congratulations {name}', 'Congratulations', '#F3C75A', '#FFFFFF'),
    party('engagement', 'خطوبة', 'Engagement', '💎', 'مبروك الخطوبة يا {name}', 'مبروك الخطوبة', 'Happy engagement {name}', 'Happy engagement', '#FF8FB8', '#7FD3FF'),
    party('eid', 'عيد', 'Eid', '🌙', 'كل سنة وانت طيب يا {name}', 'عيد سعيد وكل سنة وانتوا طيبين', 'Eid Mubarak {name}', 'Eid Mubarak', '#FFD25A', '#3FD0FF'),
    party('ramadan', 'رمضان', 'Ramadan', '🏮', 'رمضان كريم يا {name}', 'رمضان كريم', 'Ramadan Kareem {name}', 'Ramadan Kareem', '#FFB33C', '#B57BFF'),
    party('victory', 'فوز', 'Victory', '🏆', 'مبروك الفوز يا {name}', 'مبروك الفوز', 'Well done {name}', 'Victory!', '#FFD25A', '#FF4D6A'),
    party('graduation', 'تخرج', 'Graduation', '🎓', 'مبروك التخرج يا {name}', 'مبروك التخرج', 'Happy graduation {name}', 'Happy graduation', '#3FD0FF', '#FFD25A'),
    party('welcome', 'ترحيب', 'Welcome', '💐', 'أهلاً وسهلاً يا {name}', 'أهلاً بيكم في الغرفة', 'Welcome {name}', 'Welcome to the room', '#B57BFF', '#FF8FB8'),
    party('love', 'حب وتقدير', 'Love', '💖', 'بنحبك يا {name}', 'بنحبكم كلكم', 'We love you {name}', 'We love you all', '#FF2E55', '#FF8FB8'),
    party('newyear', 'سنة جديدة', 'New year', '🎆', 'سنة سعيدة يا {name}', 'سنة جديدة سعيدة', 'Happy new year {name}', 'Happy new year', '#6C7CFF', '#FFD25A'),
    party('newbaby', 'مولود جديد', 'New baby', '🍼', 'يتربى في عزك يا {name}', 'مبروك المولود', 'Congratulations {name}', 'Welcome little one', '#9CD7FF', '#FFD1E0'),
    party('anniversary', 'ذكرى سنوية', 'Anniversary', '🥂', 'كل سنة وانتوا مع بعض يا {name}', 'ذكرى سعيدة', 'Happy anniversary {name}', 'Happy anniversary', '#F3C75A', '#FF8FB8'),
  ], 'key');
}

/** The second collection: animations, entry messages, colors, moving pictures and a much longer gift list. */
async function seedLuxury(n, g) {
  for (const [nameEn, effect] of Object.entries(FIRST_GIFTS)) await Catalog.gifts.updateOne({ nameEn, effect: { $exists: false } }, { effect });
  await add('gifts', [
    ['قهوة', 'Coffee', '☕', 5, 'bubbles'], ['شوكولاتة', 'Chocolate', '🍫', 15, 'hearts'], ['مصافحة', 'Handshake', '🤝', 15, 'sparkle'], ['آيس كريم', 'Ice cream', '🍦', 25, 'snow'], ['ورد التوليب', 'Tulips', '🌷', 30, 'petals'], ['فانوس', 'Lantern', '🏮', 40, 'lanterns'], ['بالون', 'Balloon', '🎈', 40, 'bubbles'], ['قبلة', 'Kiss', '💋', 60, 'hearts'], ['دبدوب', 'Teddy bear', '🧸', 80, 'hearts'], ['كعكة', 'Cake', '🎂', 100, 'confetti'], ['باقة ورد', 'Bouquet', '💐', 120, 'petals'], ['جيتار', 'Guitar', '🎸', 150, 'stars'], ['فراشة', 'Butterfly', '🦋', 180, 'butterflies'],
    ['ميكروفون ذهبي', 'Golden microphone', '🎤', 250, 'gold_rain', 'premium', 'uncommon'], ['عطر فاخر', 'Fine perfume', '🧴', 300, 'sparkle', 'premium', 'uncommon'], ['طاووس', 'Peacock', '🦚', 400, 'feathers', 'premium', 'uncommon'], ['خاتم', 'Ring', '💍', 600, 'sparkle', 'premium', 'rare'], ['ساعة ذهبية', 'Gold watch', '⌚', 800, 'gold_rain', 'premium', 'rare'], ['بجعة', 'Swan', '🦢', 900, 'feathers', 'premium', 'rare'],
    ['برق', 'Lightning', '⚡', 1200, 'lightning', 'animated', 'rare'], ['دراجة نارية', 'Motorbike', '🏍️', 1500, 'fire', 'animated', 'rare'], ['حصان عربي', 'Arabian horse', '🐎', 1800, 'gold_rain', 'animated', 'epic'], ['دولفين', 'Dolphin', '🐬', 2000, 'bubbles', 'animated', 'epic'], ['شهاب', 'Meteor', '☄️', 3000, 'meteor', 'animated', 'epic'], ['صقر', 'Falcon', '🦅', 3500, 'feathers', 'animated', 'epic'], ['يخت', 'Yacht', '🛥️', 6000, 'fireworks', 'animated', 'epic'], ['طائرة خاصة', 'Private jet', '🛩️', 8000, 'confetti', 'animated', 'legendary'], ['تنين', 'Dragon', '🐉', 12000, 'fire', 'animated', 'legendary'], ['عنقاء', 'Phoenix', '🔥', 15000, 'fire', 'animated', 'legendary'], ['كوكب', 'Planet', '🪐', 18000, 'galaxy', 'animated', 'legendary'],
    ['الأهرامات', 'Pyramids', '🔺', 20000, 'gold_rain', 'animated', 'mythic'], ['مجرة', 'Galaxy', '🌌', 30000, 'galaxy', 'animated', 'mythic'], ['عرش الملوك', 'Throne of kings', '🪑', 40000, 'crown', 'vip', 'mythic'], ['ملك الليل', 'King of the night', '🤴', 50000, 'aurora', 'vip', 'mythic'],
  ].map(([a, e, icon, price, effect, category, rarity]) => n(a, e, { icon, price, effect, ...(category && { category, rarity }) })));
  await add('store-categories', [['entries', 'الدخول للغرف', 'Entrances', '🚪'], ['profile', 'البروفايل', 'Profile', '🪞']].map(([key, a, e, icon]) => n(a, e, { key, icon })), 'key');
  const sold = [['نجم سمر', 'Samar star', '🌟', 400, '#E9B949'], ['القلب الذهبي', 'Golden heart', '💛', 400, '#F2C75C'], ['الملك', 'The King', '🤴', 1500, '#D9A441'], ['الملكة', 'The Queen', '👸', 1500, '#D98AB5'], ['الأسطورة', 'The Legend', '🔥', 3000, '#E5673C'], ['الماس', 'Diamond club', '💎', 5000, '#7FC7E8']];
  await add('badges', sold.map(([a, e, icon, , color], i) => n(a, e, { icon, color, category: 'supporter', rarity: ['uncommon', 'uncommon', 'rare', 'rare', 'epic', 'legendary'][i], purchasable: true })));
  const badgeId = async (nameEn) => (await Catalog.badges.findOne({ nameEn, purchasable: true, official: false }).lean())?._id.toString() ?? null;
  const ring = (style, ...colors) => ({ type: 'ring', style, colors });
  const list = [
    // Frames
    ['إطار النيون', 'Neon frame', 'frames', 'frame', ring('neon', '#4DE1FF', '#B36BFF'), 900, 'rare'], ['إطار اللهب', 'Flame frame', 'frames', 'frame', ring('flame', '#FFD36B', '#F0532D'), 1400, 'epic'], ['إطار النجوم', 'Starry frame', 'frames', 'frame', ring('stars', '#F2D79B', '#8FB7FF'), 1400, 'epic'], ['إطار الورد', 'Rose frame', 'frames', 'frame', ring('petals', '#F7A8C4', '#C2416B'), 1100, 'rare'], ['إطار الأجنحة', 'Winged frame', 'frames', 'frame', ring('wings', '#FFF3D1', '#D9A441'), 2200, 'legendary'], ['إطار التاج الملكي', 'Royal crown frame', 'frames', 'frame', ring('crown', '#F8DE9A', '#B98532'), 3000, 'legendary'], ['إطار الماس', 'Diamond frame', 'frames', 'frame', ring('diamond', '#FFFFFF', '#7FC7E8'), 4500, 'mythic'],
    // Names and messages
    ['اسم ذهبي', 'Golden name', 'names', 'name_color', g('#F8DE9A', '#C8923A'), 600, 'rare'], ['اسم المحيط', 'Ocean name', 'names', 'name_color', g('#5FD3F3', '#3F7BE0'), 400, 'uncommon'], ['اسم الورد', 'Rose name', 'names', 'name_color', g('#FFA9C6', '#D9447E'), 400, 'uncommon'], ['اسم الزمرد', 'Emerald name', 'names', 'name_color', g('#7FE3B0', '#1F9A67'), 400, 'uncommon'], ['اسم قوس قزح', 'Rainbow name', 'names', 'name_color', g('#FF7A7A', '#FFC861', '#6FE39A', '#63B8FF', '#C08BFF'), 1500, 'epic'],
    ...[['ذهبي', 'Gold', '#D9A441'], ['سماوي', 'Sky', '#3FA9E0'], ['وردي', 'Pink', '#E0588F'], ['زمردي', 'Emerald', '#2FA36B'], ['بنفسجي', 'Violet', '#9B6BE0'], ['مرجاني', 'Coral', '#E8704F']].map(([a, e, color]) => [`رسائل بلون ${a}`, `${e} messages`, 'chat', 'message_color', { color }, 250, 'common']),
    // Rooms: entrances and words
    ['رسالة دخول خاصة', 'Custom entry message', 'entries', 'entry_message', {}, 1000, 'rare', { featured: true, descriptionAr: 'اكتب جملتك واختر لونها، وتظهر للجميع كلما دخلت غرفة. مجانية لأعضاء VIP.', descriptionEn: 'Write your own line and pick its color. Everyone sees it when you enter a room. Free for VIP.' }],
    ['دخول الألعاب النارية', 'Fireworks entrance', 'entries', 'entrance', { type: 'emoji', value: '🎆', effect: 'fireworks' }, 1200, 'epic'], ['دخول الأسد', 'Lion entrance', 'entries', 'entrance', { type: 'emoji', value: '🦁', effect: 'gold_rain' }, 2500, 'legendary'], ['دخول العنقاء', 'Phoenix entrance', 'entries', 'entrance', { type: 'emoji', value: '🔥', effect: 'fire' }, 3500, 'legendary'], ['دخول المجرة', 'Galaxy entrance', 'entries', 'entrance', { type: 'emoji', value: '🌌', effect: 'galaxy' }, 4000, 'mythic'], ['دخول الفراشات', 'Butterfly entrance', 'entries', 'entrance', { type: 'emoji', value: '🦋', effect: 'butterflies' }, 900, 'rare'],
    // Profile
    ['صورة شخصية متحركة', 'Animated profile picture', 'profile', 'gif_avatar', {}, 1500, 'epic', { featured: true, descriptionAr: 'ارفع صورة GIF لتكون صورتك الشخصية، وتتحرك في كل مكان.', descriptionEn: 'Upload a GIF as your profile picture. It moves everywhere.' }],
    ...[['ألعاب نارية', 'Fireworks', 'fireworks', 1200, 'rare'], ['قلوب طائرة', 'Flying hearts', 'hearts', 600, 'uncommon'], ['بتلات الورد', 'Rose petals', 'petals', 600, 'uncommon'], ['نجوم ساقطة', 'Falling stars', 'stars', 700, 'uncommon'], ['ثلج هادئ', 'Quiet snow', 'snow', 500, 'common'], ['مطر ذهبي', 'Golden rain', 'gold_rain', 1800, 'epic'], ['فراشات', 'Butterflies', 'butterflies', 900, 'rare'], ['فقاعات', 'Bubbles', 'bubbles', 500, 'common'], ['برق', 'Lightning', 'lightning', 1600, 'epic'], ['شفق قطبي', 'Northern lights', 'aurora', 2000, 'epic'], ['مجرة', 'Galaxy', 'galaxy', 3000, 'legendary'], ['لهب', 'Fire', 'fire', 1600, 'epic'], ['ريش ملائكي', 'Angel feathers', 'feathers', 1000, 'rare'], ['فوانيس السماء', 'Sky lanterns', 'lanterns', 1300, 'rare'], ['قصاصات احتفال', 'Party confetti', 'confetti', 600, 'uncommon'], ['شهب', 'Meteor shower', 'meteor', 1500, 'epic'], ['تتويج', 'Coronation', 'crown', 3500, 'legendary']].map(([a, e, effect, price, rarity]) => [`بروفايل: ${a}`, `Profile: ${e}`, 'profile', 'profile_effect', { type: 'fx', effect }, price, rarity]),
    ['غلاف ذهب الليل', 'Midnight gold cover', 'covers', 'cover', g('#0E1320', '#3A2E14', '#C8923A'), 900, 'rare'], ['غلاف الشفق', 'Aurora cover', 'covers', 'cover', g('#0B1B2B', '#1E6B6B', '#7A4FC2'), 900, 'rare'], ['غرفة ملكية', 'Royal room', 'rooms', 'room_theme', g('#1A1430', '#3B2A12'), 1500, 'epic'], ['غرفة المحيط', 'Ocean room', 'rooms', 'room_theme', g('#08202E', '#0E4A5C'), 900, 'rare'],
  ].map(([a, e, category, kind, render, price, rarity, more]) => n(a, e, { category, kind, render, price, rarity, ...more }));
  for (const [a, e, , price] of sold) list.push(n(`شارة ${a}`, `${e} badge`, { category: 'badges', kind: 'badge', badge: await badgeId(e), price }));
  list.push(n('تصريح نشر ٩٠ يومًا', 'Publishing pass, 90 days', { category: 'publishing', kind: 'publisher', render: { tier: 'premium' }, ownership: 'timed', durationDays: 90, price: 1200, rarity: 'rare' }));
  await add('products', list);
}

/** The third collection: badges drawn as moving jewels beside the name. */
async function seedJewels(n) {
  const list = [
    ['درع الفارس', 'Knight shield', 'shield', '🛡️', 800, 'uncommon', '#D5DCE8', '#4E79C9'], ['نجمة المساء', 'Evening star', 'star', '⭐', 800, 'uncommon', '#F8DE9A', '#8FB7FF'], ['القلب الياقوتي', 'Ruby heart', 'heart', '❤️', 900, 'uncommon', '#FFC6D3', '#D8365F'], ['هلال الليل', 'Night crescent', 'moon', '🌙', 900, 'uncommon', '#F2D79B', '#33457F'],
    ['وردة القصر', 'Palace rose', 'rose', '🌹', 1200, 'rare', '#F7A8C4', '#B92C57'], ['الصاعقة', 'Thunderbolt', 'bolt', '⚡', 1400, 'rare', '#FFE27A', '#5B6BE0'], ['إكليل النصر', 'Victory laurel', 'laurel', '🏆', 1600, 'rare', '#E9C765', '#2F8F5B'], ['شمس الملوك', 'Sun of kings', 'sun', '☀️', 1800, 'rare', '#FFD36B', '#E8772E'],
    ['اللهب الخالد', 'Eternal flame', 'flame', '🔥', 2200, 'epic', '#FFD36B', '#F0532D'], ['عين حورس', 'Eye of Horus', 'eye', '👁️', 2600, 'epic', '#E9C765', '#1FA3A0'], ['السيفان', 'Twin swords', 'sword', '⚔️', 2800, 'epic', '#E6ECF5', '#A63A4A'], ['كوكب زحل', 'Saturn', 'planet', '🪐', 3200, 'epic', '#F0C98A', '#7A5BD0'],
    ['الأجنحة الذهبية', 'Golden wings', 'wings', '🪽', 4500, 'legendary', '#F8DE9A', '#D8365F'], ['أسد سمر', 'Lion of Samar', 'lion', '🦁', 6000, 'legendary', '#F0BE5A', '#8A4B1E'], ['التاج الإمبراطوري', 'Imperial crown', 'crown', '👑', 9000, 'mythic', '#F8DE9A', '#D8365F'], ['ماسة الخلود', 'Eternal diamond', 'gem', '💎', 12000, 'mythic', '#FFFFFF', '#63C8F0'],
  ];
  await add('badges', list.map(([a, e, emblem, icon, , rarity, ...colors]) => n(a, e, { emblem, icon, rarity, colors, color: colors[0], category: 'supporter', purchasable: true })));
  const products = [];
  for (const [a, e, , , price, rarity] of list) products.push(n(`شارة ${a}`, `${e} jewel`, { category: 'badges', kind: 'badge', badge: String((await Catalog.badges.findOne({ nameEn: e, official: false }).lean())._id), price, rarity, featured: rarity === 'mythic' }));
  await add('products', products);
}
if (process.argv[1]?.endsWith('seedCatalog.js')) {
  await connectDb();
  await seedCatalog();
  await mongoose.disconnect();
  redis.disconnect();
  console.log('Catalog is ready.');
}

/** The fourth collection: animals and vehicles that cross the whole room, most of them with a sound. */
async function seedAnimals(n) {
  // Gifts from before that are animals or vehicles move like them now, unless the team chose another animation since.
  const moved = [['Rocket', 'meteor', 'rocket'], ['Luxury car', 'fireworks', 'race_car'], ['Golden lion', 'gold_rain', 'lion_roar'], ['Arabian horse', 'gold_rain', 'horse_run'], ['Motorbike', 'fire', 'moto'], ['Dolphin', 'bubbles', 'dolphin']];
  for (const [nameEn, from, effect] of moved) await Catalog.gifts.updateOne({ nameEn, effect: from }, { effect });
  await add('gifts', [
    // Cute
    ['بطوط صغيرة', 'Little ducks', '🦆', 60, 'duck', 'common'], ['أرنوب نطاط', 'Hopping bunny', '🐰', 80, 'bunny', 'common'], ['قطة كيوت', 'Cute kitty', '🐱', 100, 'kitty', 'common'],
    ['كلب لطيف', 'Sweet puppy', '🐶', 120, 'puppy', 'uncommon'], ['بطاريق', 'Penguins', '🐧', 180, 'penguin', 'uncommon'], ['كوالا', 'Koala', '🐨', 250, 'koala', 'uncommon'],
    ['باندا بترقص', 'Dancing panda', '🐼', 350, 'panda', 'rare'], ['يونيكورن', 'Unicorn', '🦄', 4000, 'unicorn', 'legendary'],
    // Funny
    ['فرخة مستعجلة', 'Hurried hen', '🐔', 50, 'chicken', 'common'], ['ضفدع', 'Frog', '🐸', 70, 'frog', 'common'], ['خرفان', 'Sheep', '🐑', 90, 'sheep', 'common'],
    ['قرد مجنون', 'Crazy monkey', '🐒', 150, 'monkey', 'uncommon'], ['بومة', 'Owl', '🦉', 200, 'owl', 'uncommon'], ['جمل', 'Camel', '🐪', 400, 'camel', 'rare'],
    // Fierce
    ['أسد يزأر', 'Roaring lion', '🦁', 2500, 'lion_roar', 'legendary'], ['نمر', 'Tiger', '🐯', 2200, 'tiger', 'epic'], ['فهد سريع', 'Cheetah', '🐆', 1600, 'cheetah', 'epic'],
    ['ذئب يعوي', 'Howling wolf', '🐺', 1200, 'wolf', 'rare'], ['دب', 'Bear', '🐻', 900, 'bear', 'rare'], ['قرش', 'Shark', '🦈', 1400, 'shark', 'epic'], ['تمساح', 'Crocodile', '🐊', 1000, 'crocodile', 'rare'],
    ['نسر', 'Eagle', '🦅', 1800, 'eagle', 'epic'], ['فيل', 'Elephant', '🐘', 3500, 'elephant', 'legendary'], ['حصان جامح', 'Wild horse', '🐎', 2000, 'horse_run', 'epic'],
    ['ديناصور', 'T-Rex', '🦖', 8000, 'trex', 'mythic'], ['تنين النار', 'Fire dragon', '🐉', 12000, 'dragon', 'mythic'],
    // Vehicles
    ['عجلة', 'Bicycle', '🚲', 60, 'bicycle', 'common'], ['عربية رياضية', 'Sports car', '🚗', 700, 'sports_car', 'rare'], ['عربية مطافي', 'Fire truck', '🚒', 800, 'fire_truck', 'rare'],
    ['عربية سباق', 'Race car', '🏎️', 1500, 'race_car', 'epic'], ['قطر', 'Steam train', '🚂', 2000, 'train', 'epic'], ['هليكوبتر', 'Helicopter', '🚁', 2600, 'helicopter', 'epic'],
    ['طيارة', 'Airplane', '✈️', 3000, 'plane', 'legendary'], ['صاروخ الفضاء', 'Space rocket', '🚀', 5000, 'rocket', 'legendary'],
    // Birds and more animals (v6.6)
    ['ببغاء', 'Parrot', '🦜', 150, 'parrot', 'uncommon'], ['حمامة السلام', 'Dove of peace', '🕊️', 120, 'dove', 'uncommon'], ['سنجاب', 'Squirrel', '🐿️', 90, 'squirrel', 'common'],
    ['سلحفاة مستعجلة', 'Hurried turtle', '🐢', 70, 'turtle', 'common'], ['ثعلب', 'Fox', '🦊', 450, 'fox', 'rare'], ['كنغر', 'Kangaroo', '🦘', 600, 'kangaroo', 'rare'],
    ['فلامنجو', 'Flamingo', '🦩', 700, 'flamingo', 'rare'], ['بجعة', 'Swan', '🦢', 900, 'swan', 'rare'], ['غزال', 'Deer', '🦌', 1100, 'deer', 'epic'],
    ['حمير وحشية', 'Zebras', '🦓', 1300, 'zebra', 'epic'], ['زرافة', 'Giraffe', '🦒', 3000, 'giraffe', 'legendary'], ['حوت', 'Whale', '🐋', 6000, 'whale', 'mythic'],
  ].map(([a, e, icon, price, effect, rarity]) => n(a, e, { icon, price, effect, rarity, category: 'animals', places: ['chat', 'room', 'profile'] })));
}

/** The fifth collection: looks for a room, shown in the list of rooms (a frame, the colors of its name, a badge). */
async function seedRoomLooks(n) {
  const frame = (style, colors) => ({ type: 'frame', style, colors });
  const name = (colors, shine = false) => ({ type: 'gradient', colors, shine });
  const badge = (value, glow) => ({ type: 'emoji', value, glow });
  await add('products', [
    ['إطار ذهبي', 'Gold frame', 'room_frame', frame('gold', ['#F7D774', '#B8862E', '#FFF1B8']), 800, 'rare'],
    ['إطار نيون', 'Neon frame', 'room_frame', frame('neon', ['#3DF2FF', '#B04FD8', '#3DF2FF']), 1200, 'epic'],
    ['إطار النار', 'Fire frame', 'room_frame', frame('fire', ['#FF3D2E', '#FF9F2E', '#FFE15A']), 2000, 'epic'],
    ['إطار الماس', 'Diamond frame', 'room_frame', frame('diamond', ['#E8F7FF', '#8FD3FF', '#FFFFFF', '#B9A7FF']), 3500, 'legendary'],
    ['إطار قوس قزح', 'Rainbow frame', 'room_frame', frame('rainbow', ['#FF5A5A', '#FFB13D', '#FFE15A', '#5BD67A', '#4FA7E0', '#B58BF5']), 5000, 'mythic'],
    ['اسم ذهبي لامع', 'Shining gold name', 'room_name', name(['#FFE8A3', '#D4A23A', '#FFF6D5'], true), 600, 'rare'],
    ['اسم الغروب', 'Sunset name', 'room_name', name(['#FF8A3D', '#FF4F8B']), 500, 'uncommon'],
    ['اسم الشفق', 'Aurora name', 'room_name', name(['#5BE3A6', '#6C7CFF', '#C56CFF'], true), 900, 'epic'],
    ['اسم ملكي', 'Royal name', 'room_name', name(['#B58BF5', '#F2C12E'], true), 1500, 'legendary'],
    ['شارة التاج', 'Crown badge', 'room_badge', badge('👑', '#F2C12E'), 500, 'rare'],
    ['شارة النار', 'Fire badge', 'room_badge', badge('🔥', '#FF6A2E'), 300, 'uncommon'],
    ['شارة الماسة', 'Diamond badge', 'room_badge', badge('💎', '#8FD3FF'), 1000, 'epic'],
    ['شارة النجمة', 'Star badge', 'room_badge', badge('⭐', '#FFE15A'), 300, 'uncommon'],
    ['شارة الأسد', 'Lion badge', 'room_badge', badge('🦁', '#E0A55C'), 800, 'rare'],
    ['شارة القلب', 'Heart badge', 'room_badge', badge('💖', '#FF5A9E'), 300, 'uncommon'],
    ['شارة الموسيقى', 'Music badge', 'room_badge', badge('🎵', '#B04FD8'), 300, 'uncommon'],
  ].map(([a, e, kind, render, price, rarity]) => n(`غرفة: ${a}`, `Room: ${e}`, { category: 'rooms', kind, render, price, rarity })));
}

/** Animals, birds and reptiles that stand beside a name, and more frames for the picture, some of them moving. */
async function seedPetsAndFrames(n) {
  await add('store-categories', [n('حيوانات جنب الاسم', 'Pets beside the name', { key: 'pets', icon: '🦁' })]);
  const pet = (value, motion, glow) => ({ type: 'pet', value, motion, glow });
  const pets = [
    // Animals walk and breathe.
    ['أسد', 'Lion', pet('🦁', 'bob', '#F0B44C'), 1200, 'epic'], ['نمر', 'Tiger', pet('🐯', 'bob', '#F08A3C'), 1200, 'epic'], ['فهد', 'Leopard', pet('🐆', 'run', '#E8C25A'), 1500, 'epic'],
    ['ذئب', 'Wolf', pet('🐺', 'bob', '#9FB4D9'), 900, 'rare'], ['ثعلب', 'Fox', pet('🦊', 'hop', '#F07A2E'), 700, 'rare'], ['باندا', 'Panda', pet('🐼', 'bob', '#E6E6E6'), 600, 'uncommon'],
    ['كوالا', 'Koala', pet('🐨', 'bob', '#B9C2CF'), 500, 'uncommon'], ['فيل', 'Elephant', pet('🐘', 'bob', '#A9B6C9'), 800, 'rare'], ['حصان', 'Horse', pet('🐎', 'run', '#C9925A'), 1000, 'rare'],
    ['يونيكورن', 'Unicorn', pet('🦄', 'float', '#E7A6FF'), 2500, 'legendary'], ['قطة', 'Kitten', pet('🐱', 'hop', '#FFC48A'), 300, 'common'], ['جرو', 'Puppy', pet('🐶', 'hop', '#E0B07A'), 300, 'common'],
    ['أرنب', 'Bunny', pet('🐰', 'hop', '#FFD1E0'), 300, 'common'], ['سنجاب', 'Squirrel', pet('🐿️', 'hop', '#C98A4A'), 400, 'uncommon'],
    // Birds beat their wings.
    ['نسر', 'Eagle', pet('🦅', 'flap', '#D9A441'), 1500, 'epic'], ['بومة', 'Owl', pet('🦉', 'flap', '#C9A27A'), 700, 'rare'], ['ببغاء', 'Parrot', pet('🦜', 'flap', '#5BD67A'), 700, 'rare'],
    ['طاووس', 'Peacock', pet('🦚', 'float', '#3FC7B8'), 2000, 'legendary'], ['بجعة', 'Swan', pet('🦢', 'float', '#FFFFFF'), 900, 'rare'], ['حمامة', 'Dove', pet('🕊️', 'flap', '#E8F1FF'), 500, 'uncommon'],
    ['فلامنجو', 'Flamingo', pet('🦩', 'float', '#FF8FB8'), 800, 'rare'], ['بطريق', 'Penguin', pet('🐧', 'hop', '#8FB7FF'), 500, 'uncommon'],
    // Reptiles sway.
    ['تنين', 'Dragon', pet('🐉', 'float', '#5BD67A'), 3000, 'mythic'], ['ديناصور', 'T-Rex', pet('🦖', 'run', '#7BC96F'), 2000, 'legendary'], ['تمساح', 'Crocodile', pet('🐊', 'sway', '#4FAF6A'), 1000, 'rare'],
    ['ثعبان', 'Snake', pet('🐍', 'sway', '#8FD14F'), 800, 'rare'], ['سحلية', 'Lizard', pet('🦎', 'sway', '#6FD08C'), 500, 'uncommon'], ['سلحفاة', 'Turtle', pet('🐢', 'sway', '#5BB37A'), 400, 'uncommon'],
    ['دولفين', 'Dolphin', pet('🐬', 'float', '#4FA7E0'), 900, 'rare'],
  ];
  await add('products', pets.map(([a, e, render, price, rarity]) => n(a, e, { category: 'pets', kind: 'name_pet', render, price, rarity })));
  const ring = (style, colors, spin = false) => ({ type: 'ring', style, colors, spin });
  await add('products', [
    ['إطار فضي', 'Silver frame', ring('ring', ['#FFFFFF', '#9AA4B5']), 300, 'common'],
    ['إطار ياقوتي', 'Ruby frame', ring('ring', ['#FF6B81', '#8A1730']), 400, 'uncommon'],
    ['إطار سماوي', 'Sapphire frame', ring('ring', ['#8FD3FF', '#1F4FA8']), 400, 'uncommon'],
    ['إطار ذهب وردي', 'Rose gold frame', ring('ring', ['#F7C6B5', '#B76E79', '#F7C6B5'], true), 700, 'rare'],
    ['إطار القلوب', 'Hearts frame', ring('hearts', ['#FF8FB8', '#E0445C']), 1300, 'epic'],
    ['إطار المدار', 'Orbit frame', ring('orbit', ['#8FD3FF', '#B58BF5', '#FFFFFF']), 1500, 'epic'],
    ['إطار البرق', 'Lightning frame', ring('lightning', ['#FFF36B', '#4DE1FF']), 1800, 'epic'],
    ['إطار الشفق', 'Aurora frame', ring('aurora', ['#5BE3A6', '#6C7CFF', '#C56CFF']), 2200, 'legendary'],
    ['إطار الثلج', 'Snow frame', ring('snow', ['#E8F7FF', '#8FC7E8']), 1200, 'rare'],
    ['إطار المجرة', 'Galaxy frame', ring('galaxy', ['#2B1B5E', '#B58BF5', '#FFE8A3']), 3500, 'mythic'],
  ].map(([a, e, render, price, rarity]) => n(a, e, { category: 'frames', kind: 'frame', render, price, rarity })));
}
