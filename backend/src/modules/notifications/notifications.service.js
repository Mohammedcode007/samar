import mongoose from 'mongoose';
import { Queue, Worker } from 'bullmq';
import { cert, initializeApp } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { env, isTest } from '../../config/env.js';
import { createRedis, logger } from '../../lib/infra.js';
import { emitToUser } from '../../lib/bus.js';
import { NOTIFICATION_KINDS, User } from '../users/user.model.js';
import { Device } from '../auth/auth.models.js';

const { Schema } = mongoose;
const schema = new Schema({
  user: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  kind: { type: String, enum: NOTIFICATION_KINDS, required: true },
  actor: { type: Schema.Types.ObjectId, ref: 'User', default: null },
  data: { type: Schema.Types.Mixed, default: {} },
  readAt: { type: Date, default: null },
}, { timestamps: true, collection: 'notifications', minimize: false });
schema.index({ user: 1, _id: -1 });
schema.index({ user: 1, readAt: 1 });
schema.index({ createdAt: 1 }, { expireAfterSeconds: 90 * 86400 });
export const Notification = mongoose.model('Notification', schema);

const TEXT = {
  friend_request: { ar: 'أرسل لك طلب صداقة', en: 'sent you a friend request' },
  friend_accept: { ar: 'قبل طلب صداقتك', en: 'accepted your friend request' },
  follow: { ar: 'بدأ متابعتك', en: 'started following you' },
  password_changed: { ar: 'تم تغيير كلمة سر حسابك', en: 'Your account password was changed' },
  recovery_code_created: { ar: 'تم إنشاء رمز استرداد جديد لحسابك', en: 'A new recovery code was created for your account' },
  tweet_like: { ar: 'أعجبه منشورك', en: 'liked your post' },
  tweet_comment: { ar: 'علّق على منشورك', en: 'commented on your post' },
  tweet_repost: { ar: 'أعاد نشر منشورك', en: 'reposted your post' },
  mention: { ar: 'أشار إليك', en: 'mentioned you' },
  story_reaction: { ar: 'تفاعل مع قصتك', en: 'reacted to your story' },
  space_invite: { ar: 'دعاك للانضمام', en: 'invited you to join' },
  space_request: { ar: 'يطلب الانضمام', en: 'asked to join' },
  space_approved: { ar: 'تم قبول طلب انضمامك', en: 'Your request to join was approved' },
  space_role: { ar: 'تغيّر دورك', en: 'Your role changed' },
  audio_started: { ar: 'بدأت جلسة صوتية في غرفتك', en: 'A live audio session started in your room' },
  audio_ended: { ar: 'انتهت الجلسة الصوتية', en: 'The live audio session ended' },
  audio_invite: { ar: 'دعاك للتحدث على المسرح', en: 'invited you to speak on stage' },
  audio_accepted: { ar: 'تم قبول رفع يدك', en: 'Your raised hand was accepted' },
  audio_removed: { ar: 'تم إنزالك من المسرح', en: 'You were moved off the stage' },
  gift: { ar: 'أرسل لك هدية', en: 'sent you a gift' },
  coins_added: { ar: 'أُضيفت الكوينز إلى محفظتك', en: 'Coins were added to your wallet' },
  purchase: { ar: 'تمت عملية الشراء', en: 'Your purchase is complete' },
  subscription: { ar: 'تغيّرت حالة اشتراكك', en: 'Your subscription changed' },
  boost_expired: { ar: 'انتهى تعزيز غرفتك', en: 'Your room boost ended' },
  badge: { ar: 'حصلت على شارة جديدة', en: 'You earned a new badge' },
  achievement: { ar: 'حققت إنجازًا جديدًا', en: 'You unlocked an achievement' },
  support_new: { ar: 'عميل يحتاج إلى المساعدة', en: 'Someone needs help' },
  support_reply: { ar: 'رد عليك فريق الدعم', en: 'Support replied to you' },
  announcement: { ar: 'إعلان جديد', en: 'New announcement' },
  battle_invite: { ar: 'غرفة أخرى تتحدى غرفتك', en: 'Another room challenges yours' },
  level_up: { ar: 'وصلت إلى مستوى جديد', en: 'You reached a new level' },
  referral_joined: { ar: 'سجّل صديق من رابطك', en: 'A friend joined with your link' },
  referral_active: { ar: 'أصبح صديقك نشطًا ووصلتك المكافأة', en: 'Your friend is active and your reward is here' },
  family_request: { ar: 'يطلب الانضمام إلى عائلتك', en: 'asked to join your family' },
  family_accepted: { ar: 'تم قبولك في العائلة', en: 'You were accepted into the family' },
  bond_request: { ar: 'يريد ارتباطًا مميزًا معك', en: 'wants a special bond with you' },
  bond_accepted: { ar: 'قبل الارتباط المميز', en: 'accepted your bond' },
  broadcast: { ar: 'رسالة من إدارة سمر', en: 'A message from the Samar team' },
  meet_start: { ar: 'بدأ الموعد الذي تنتظره', en: 'The event you are waiting for has started' },
  withdraw_paid: { ar: 'تم تحويل أرباحك', en: 'Your earnings were paid' },
  withdraw_rejected: { ar: 'لم يتم التحويل، وعادت أرباحك إلى رصيدك', en: 'The payout was refused and your earnings are back' },
  call_incoming: { ar: 'يتصل بك الآن 📞', en: 'is calling you 📞' },
  call_missed: { ar: 'مكالمة فائتة', en: 'Missed call' },
  new_device: { ar: 'دخل جهاز جديد إلى حسابك', en: 'A new device signed in to your account' },
};

let queue = null;
/** Queues a push. Never throws: a push problem must not fail the action that caused it. */
export async function queuePush(job) {
  try {
    await queue?.add('push', job, { attempts: 4, backoff: { type: 'exponential', delay: 2000 }, removeOnComplete: true, removeOnFail: 500 });
  } catch (err) {
    logger.error({ err }, 'push was not queued');
  }
}

/** Saves an in-app notification, sends it live, and queues the phone push. */
export async function notify({ user, kind, actor = null, data = {} }) {
  const doc = await Notification.create({ user, kind, actor, data });
  emitToUser(user, 'notification:new', { id: doc._id, kind });
  await queuePush({ user: String(user), kind, actor: actor && String(actor), event: data.event, body: data.text, data: { route: data.route ?? '/notifications' } });
}

/** Quiet hours may cross midnight, e.g. 23:00 → 07:00. */
export function inQuietHours(prefs, now = new Date()) {
  const { quietStart: start, quietEnd: end, timeZone } = prefs ?? {};
  if (start == null || end == null || start === end) return false;
  const [h, m] = new Intl.DateTimeFormat('en-GB', { timeZone: timeZone ?? 'Africa/Cairo', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(now).split(':').map(Number);
  const minute = h * 60 + m;
  return start < end ? minute >= start && minute < end : minute >= start || minute < end;
}

/** The app makes one Android channel per sound, because Android fixes a channel's sound once it exists. */
export const toneChannel = (tone) => `samar_${tone ?? 'default'}`;

export async function buildPush(job, now = new Date()) {
  const user = await User.findById(job.user).lean();
  if (!user || user.status !== 'active' || user.notifications?.disabled?.includes(job.kind)) return null;
  // Security alerts are the one thing quiet hours do not hold back.
  if (job.kind !== 'security' && inQuietHours(user.notifications, now)) return null;
  const tokens = await Device.distinct('pushToken', { user: job.user, revokedAt: null, pushToken: { $ne: null } });
  if (!tokens.length) return null;
  const actor = job.actor && await User.findById(job.actor).select('displayName avatarUrl').lean();
  const text = job.body ?? TEXT[job.event ?? job.kind]?.[user.lang] ?? '';
  const tone = (job.kind === 'message' ? user.notifications?.messageTone ?? 'pop' : user.notifications?.noticeTone ?? 'chime');
  return {
    tokens,
    notification: { title: actor?.displayName ?? (user.lang === 'ar' ? 'سمر' : 'Samar'), body: text },
    data: { kind: job.kind, ...job.data },
    android: { priority: 'high', collapseKey: job.collapse, notification: { tag: job.collapse, channelId: toneChannel(tone) } },
    apns: { payload: { aps: { ...(tone !== 'none' && { sound: 'default' }), ...(job.collapse && { threadId: job.collapse }) } } },
  };
}

let messaging = null;
async function deliver(job) {
  const message = await buildPush(job);
  if (!message || !messaging) return;
  const result = await messaging.sendEachForMulticast(message);
  const dead = message.tokens.filter((_, i) => ['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(result.responses[i].error?.code));
  if (dead.length) await Device.updateMany({ pushToken: { $in: dead } }, { pushToken: null });
}

export function startPush() {
  if (isTest) return async () => {};
  if (env.FIREBASE_SERVICE_ACCOUNT) {
    // A wrong key turns push off; it must not keep the whole server down.
    try {
      const account = JSON.parse(Buffer.from(env.FIREBASE_SERVICE_ACCOUNT, 'base64').toString());
      messaging = getMessaging(initializeApp({ credential: cert(account) }));
      logger.info({ project: account.project_id }, 'phone push is on');
    } catch (err) { logger.error({ err: err.message }, 'FIREBASE_SERVICE_ACCOUNT is not valid: phone push is off'); }
  } else logger.warn('FIREBASE_SERVICE_ACCOUNT is empty: phone push is off');
  const connection = createRedis({ maxRetriesPerRequest: null });
  queue = new Queue('push', { connection });
  const worker = new Worker('push', (job) => deliver(job.data), { connection: createRedis({ maxRetriesPerRequest: null }), concurrency: 20 });
  worker.on('failed', (job, err) => logger.error({ err, id: job?.id }, 'push failed'));
  return async () => { await worker.close(); await queue.close(); };
}
