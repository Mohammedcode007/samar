import crypto from 'node:crypto';
import { redis, sameId, logger } from '../../lib/infra.js';
import { foldText, nameKey, parseDisplayName } from '../../lib/names.js';
import { afterMessage, answerAs } from '../chats/chat.service.js';
import { getSettings } from '../settings/settings.js';
import { rooms } from '../spaces/rooms.js';
import { botsArrive, botsLeave } from '../spaces/here.js';
import { User } from '../users/user.model.js';
import { claimNames, releaseNames } from '../users/nameClaims.js';

/**
 * The "bot" account. Someone writes "help" to it in a private chat, and it walks them through putting accounts
 * into a room they created (a name for the room, how many, what kind of names), or taking them out again.
 * Only the person who created the room may do either. The accounts never write, never receive messages or
 * gifts, and show 🤖 next to their names unless the team turns that off.
 */

// ---------- Names ----------
const AR = ['أحمد', 'محمد', 'محمود', 'عمر', 'يوسف', 'علي', 'كريم', 'مصطفى', 'خالد', 'زياد', 'حسن', 'آدم', 'ياسين', 'مازن', 'طارق', 'سارة', 'نور', 'مريم', 'منة', 'ملك', 'هنا', 'جنى', 'ليلى', 'ياسمين', 'رنا', 'سلمى', 'دينا', 'روان', 'فرح', 'شهد'];
const AR_MORE = ['القمر', 'الأسمر', 'المصري', 'النجم', 'الهادي', 'البرنس', 'الجميل', 'العسل', 'الورد', 'السكر', 'الشقي', 'الطيب', 'الفارس', 'الأمير', 'الملاك'];
const EN = ['Sara', 'Nour', 'Lina', 'Omar', 'Adam', 'Yara', 'Malak', 'Ziad', 'Jana', 'Karim', 'Mona', 'Hady', 'Rana', 'Youssef', 'Salma', 'Tamer', 'Hana', 'Ali', 'Mariam', 'Seif'];
const EN_MORE = ['Star', 'Moon', 'King', 'Queen', 'Angel', 'Prince', 'Rose', 'Boss', 'Sky', 'Love'];
const AR_WRAP = [['𓆩', '𓆪'], ['『', '』'], ['✿', '✿'], ['⚘', '⚘'], ['♡', '♡'], ['꧁', '꧂'], ['☾', '☽'], ['❀', '❀']];
const EN_WRAP = [['꧁', '꧂'], ['★', '★'], ['『', '』'], ['⚡', '⚡'], ['✦', '✦'], ['♛', ''], ['༺', '༻']];

// Letters of a few Unicode alphabets that look decorated. They fold back to plain letters for the name rules.
const ALPHABETS = [
  [0x1d4d0, 0x1d4ea], // bold script
  [0x1d56c, 0x1d586], // bold fraktur
  [0x1d538, 0x1d552], // double-struck (a few holes are filled below)
  [0x1d5d4, 0x1d5ee], // sans bold
];
const HOLES = { 0x1d53a: 'ℂ', 0x1d53f: 'ℍ', 0x1d545: 'ℕ', 0x1d547: 'ℙ', 0x1d548: 'ℚ', 0x1d549: 'ℝ', 0x1d551: 'ℤ' };
export function fancy(word, alphabet) {
  const [upper, lower] = ALPHABETS[alphabet % ALPHABETS.length];
  return [...word].map((ch) => {
    const c = ch.charCodeAt(0);
    const code = c >= 65 && c <= 90 ? upper + c - 65 : c >= 97 && c <= 122 ? lower + c - 97 : null;
    return code === null ? ch : HOLES[code] ?? String.fromCodePoint(code);
  }).join('');
}
const pick = (list) => list[crypto.randomInt(list.length)];
const stretch = (word) => [...word].map((ch, i, all) => (i < all.length - 1 && /[بتثجحخسشصضطظعغفقكلمنهي]/.test(ch) && crypto.randomInt(3) === 0 ? `${ch}ـ` : ch)).join('');

export const STYLES = { 1: 'arabic', 2: 'english', 3: 'arabicFancy', 4: 'mixed' };
export function makeName(style) {
  const kind = style === 'mixed' ? pick(['arabic', 'english', 'arabicFancy']) : style;
  if (kind === 'arabic') return crypto.randomInt(2) ? `${pick(AR)} ${pick(AR_MORE)}` : pick(AR);
  if (kind === 'english') {
    const [a, b] = pick(EN_WRAP);
    const word = crypto.randomInt(2) ? `${pick(EN)} ${pick(EN_MORE)}` : pick(EN);
    return `${a} ${fancy(word, crypto.randomInt(4))} ${b}`.trim();
  }
  const [a, b] = pick(AR_WRAP);
  return `${a}${stretch(pick(AR))}${b}`;
}

// ---------- The accounts ----------
async function newAccount(room, owner, style, registration) {
  for (let tries = 0; tries < 25; tries += 1) {
    let raw = makeName(style);
    if (tries > 8) raw = `${raw} ${crypto.randomInt(10, 99)}`;
    let parsed;
    try { parsed = parseDisplayName(raw, registration); } catch { continue; }
    const username = `bot${crypto.randomBytes(5).toString('hex')}`;
    const _id = new User.base.Types.ObjectId();
    try {
      await claimNames(_id, [[username, 'USERNAME_TAKEN'], [parsed.name, 'NAME_TAKEN']]);
    } catch {
      await releaseNames(_id);
      continue;
    }
    const female = /[ةىاء]$|Sara|Nour|Lina|Yara|Malak|Jana|Mona|Rana|Salma|Hana|Mariam|مريم|نور|ملك|هنا|جنى|ليلى|ياسمين|سارة|دينا|روان|فرح|شهد|منة|رنا|سلمى/.test(raw);
    return User.create({ _id, publicId: String(crypto.randomInt(100_000_000, 1_000_000_000)), username, displayName: parsed.name, nameKey: parsed.key, country: room.country ?? owner.country ?? null, gender: female ? 'female' : 'male', lang: 'ar', botRole: 'member', botOwner: owner._id, botRoom: room._id, roomPresence: true, privacy: { messages: 'nobody', calls: 'nobody', gifts: 'nobody', invites: 'nobody' } });
  }
  return null;
}

/** Puts up to `count` accounts in a room. Returns how many went in. */
export async function fillRoom(room, owner, count, style) {
  const { bots, registration } = await getSettings();
  const room0 = await rooms.Space.findById(room._id).lean();
  const already = await User.countDocuments({ botRoom: room._id, botRole: 'member', status: 'active' });
  const n = Math.max(0, Math.min(count, bots.maxPerRoom - already));
  const made = [];
  for (let i = 0; i < n; i += 1) {
    const u = await newAccount(room0, owner, style, registration);
    if (!u) break;
    try {
      await rooms.join(u.toObject(), room0._id, { invited: true });
      made.push(u._id);
    } catch (err) {
      // The room is full, or closed: the account is not kept.
      await User.deleteOne({ _id: u._id });
      await releaseNames(u._id);
      logger.info({ err: err.code ?? err.message }, 'room account could not join');
      break;
    }
  }
  await botsArrive(room0._id, made);
  return made.length;
}

/** Takes every account out of a room, and erases them. Returns how many. */
export async function emptyRoom(room) {
  const ids = await User.find({ botRoom: room._id, botRole: 'member' }).distinct('_id');
  await botsLeave(room._id, ids);
  for (const id of ids) {
    await rooms.dropMember(room, id).catch(() => {});
    await User.updateOne({ _id: id }, { status: 'deleted', botRoom: null, displayName: 'حساب محذوف', nameKey: `deleted${id}` });
    await releaseNames(id);
  }
  return ids.length;
}

// ---------- The "bot" account ----------
let helperId = null;
/** The account people write to, made once. */
export async function ensureBot() {
  const found = await User.findOne({ botRole: 'helper' }).select('_id').lean();
  if (found) { helperId = found._id; return found._id; }
  const _id = new User.base.Types.ObjectId();
  const username = await User.exists({ username: 'bot' }) ? `samar_bot${crypto.randomInt(100, 999)}` : 'bot';
  const displayName = 'Samar Bot 🤖';
  await claimNames(_id, [[username, 'USERNAME_TAKEN'], [displayName, 'NAME_TAKEN']]).catch(() => {});
  await User.create({ _id, publicId: String(crypto.randomInt(100_000_000, 1_000_000_000)), username, displayName, nameKey: nameKey(displayName), verified: true, botRole: 'helper', bio: 'اكتبلي help 🤖', privacy: { messages: 'everyone' } });
  helperId = _id;
  return _id;
}

const digits = (t) => t.replace(/[٠-٩]/g, (d) => String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).trim();
const is = (t, ...words) => words.some((w) => foldText(t) === foldText(w));

const MENU = `أهلاً 👋 أنا بوت سمر 🤖
أقدر أدخّل حسابات لغرفتك عشان تبقى عامرة، وأخرّجهم وقت ما تحب.
ابعت رقم:
1️⃣ إدخال حسابات للغرفة
2️⃣ إخراج الحسابات من الغرفة
3️⃣ غرفي اللي فيها حسابات
ابعت «إلغاء» في أي وقت عشان تبدأ من الأول.
⚠️ اللي أنشأ الغرفة بس هو اللي يقدر يدخّل أو يخرّج.`;
const STYLE_ASK = `شكل الأسماء إيه؟ ابعت رقم:
1️⃣ عربي (زي: نور القمر)
2️⃣ إنجليزي مزخرف (زي: ꧁ 𝓢𝓪𝓻𝓪 ꧂)
3️⃣ عربي مزخرف (زي: 𓆩نـور𓆪)
4️⃣ مشكّل`;

async function myRoom(user, text) {
  const mine = await rooms.Space.find({ status: 'active', $or: [{ creator: user._id }, { creator: null, owner: user._id }] }).select('name country maxMembers creator owner').lean();
  const q = foldText(text).trim();
  return mine.find((r) => foldText(r.name).trim() === q) ?? mine.find((r) => foldText(r.name).includes(q)) ?? null;
}

/** One step of the talk. Returns the answer. */
export async function talk(user, text) {
  const key = `roombot:${user._id}`;
  const state = JSON.parse(await redis.get(key) ?? 'null');
  const save = (s) => redis.set(key, JSON.stringify(s), 'EX', 1800);
  const t = digits(text);
  const { bots } = await getSettings();
  if (!bots.enabled) return 'الخدمة دي مقفولة دلوقتي من إدارة سمر.';
  if (is(t, 'help', 'مساعدة', 'مساعده', 'start', 'ابدأ', 'ابدا', 'menu', 'القائمة', 'القايمة')) {
    await save({ step: 'menu' });
    return MENU;
  }
  if (is(t, 'الغاء', 'إلغاء', 'cancel', 'خروج')) {
    await redis.del(key);
    return 'تمام، اتلغى. ابعت help لما تحب 🤖';
  }
  // A number from the menu works even after the menu timed out.
  const current = state ?? (['1', '2', '3'].includes(t) ? { step: 'menu' } : null);
  if (!current) return 'ابعت help عشان أشرحلك 🤖';
  return step(user, current, t, text, save, key, bots);
}

async function step(user, state, choice, text, save, key, bots) {
  switch (state.step) {
    case 'menu':
      if (choice === '1') { await save({ step: 'room', mode: 'add' }); return 'اكتب اسم الغرفة اللي إنت عاملها 🏠'; }
      if (choice === '2') { await save({ step: 'room', mode: 'remove' }); return 'اكتب اسم الغرفة اللي عايز تخرّج منها الحسابات'; }
      if (choice === '3') {
        const ids = await User.find({ botOwner: user._id, botRole: 'member', status: 'active' }).distinct('botRoom');
        const list = await rooms.Space.find({ _id: { $in: ids } }).select('name').lean();
        const lines = await Promise.all(list.map(async (r) => `• ${r.name}: ${await User.countDocuments({ botRoom: r._id, status: 'active' })} حساب`));
        return lines.length ? `غرفك اللي فيها حسابات:\n${lines.join('\n')}` : 'مفيش أي غرفة من غرفك فيها حسابات دلوقتي.';
      }
      return 'ابعت رقم من 1 لـ 3، أو «إلغاء».';
    case 'room': {
      const room = await myRoom(user, text);
      if (!room) return 'ملقيتش غرفة إنت اللي أنشأتها بالاسم ده. اكتب الاسم تاني، أو «إلغاء».';
      if (state.mode === 'remove') {
        await redis.del(key);
        const n = await emptyRoom(room);
        return n ? `تمام ✅ خرّجت ${n} حساب من غرفة «${room.name}».` : `غرفة «${room.name}» مفيهاش حسابات.`;
      }
      const already = await User.countDocuments({ botRoom: room._id, botRole: 'member', status: 'active' });
      const room_left = bots.maxPerRoom - already;
      if (room_left <= 0) { await redis.del(key); return `غرفة «${room.name}» فيها ${already} حساب، وده الحد الأقصى. ابعت help وخرّجهم الأول لو عايز تغيّرهم.`; }
      await save({ step: 'count', mode: 'add', room: String(room._id), name: room.name, max: room_left });
      return `كام حساب تحب أدخّل غرفة «${room.name}»؟ ابعت رقم من 1 لـ ${room_left}`;
    }
    case 'count': {
      const n = Number(choice);
      if (!Number.isInteger(n) || n < 1 || n > state.max) return `ابعت رقم من 1 لـ ${state.max}`;
      await save({ ...state, step: 'style', count: n });
      return STYLE_ASK;
    }
    case 'style': {
      const style = STYLES[choice];
      if (!style) return 'ابعت رقم من 1 لـ 4';
      await redis.del(key);
      const room = await rooms.Space.findById(state.room).lean();
      if (!room || room.status !== 'active' || !sameId(room.creator ?? room.owner, user._id)) return 'الغرفة دي مبقتش موجودة، أو مبقتش إنت صاحبها.';
      const n = await fillRoom(room, user, state.count, style);
      if (!n) return 'معرفتش أدخّل حسابات. ممكن تكون الغرفة مليانة أو مقفولة.';
      return `تمام ✅ دخّلت ${n} حساب غرفة «${room.name}» 🎉\nعشان تخرّجهم: ابعت help وبعدين 2.`;
    }
    default:
      await redis.del(key);
      return MENU;
  }
}

afterMessage.push(async ({ user, peerId, conv, message }) => {
  if (message.type !== 'text' || !helperId || !sameId(peerId, helperId)) return;
  const answer = await talk(user, message.text ?? '');
  if (answer) await answerAs(peerId, conv, answer, `roombot-${message._id}`);
});

// When the creator empties the members list, the room's accounts go with it for good.
rooms.clearSteps.push(async (room, ids) => {
  if (await User.exists({ _id: { $in: ids }, botRole: 'member', botRoom: room._id })) await emptyRoom(room);
});
