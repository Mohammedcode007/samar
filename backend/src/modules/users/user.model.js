import mongoose from 'mongoose';

const { Schema } = mongoose;

export const AUDIENCES = ['everyone', 'friends', 'nobody'];
export const PRIVACY_DEFAULTS = {
  profile: 'everyone',
  messages: 'everyone',
  stories: 'friends',
  online: 'everyone',
  lastSeen: 'friends',
  friendList: 'everyone',
  visitors: 'nobody',
  tweetComments: 'everyone',
  gifts: 'everyone',
  gender: 'nobody',
  spending: 'everyone', // my place in the list of top buyers
  calls: 'friends', // who may ring me in a private chat
  videoCalls: 'friends', // who may ring me with the camera on
  invites: 'everyone', // who may invite me into a room or a group
};
export const NOTIFICATION_KINDS = ['message', 'friend_request', 'friend_accept', 'follow', 'security', 'mention', 'room', 'group', 'audio', 'story', 'tweet', 'gift', 'coins', 'store', 'boost', 'badge', 'support', 'announcement', 'growth', 'family', 'meet', 'call'];

/** Sounds the app carries for messages and for other notices (mobile-app/assets/sounds/tones, Android res/raw). */
export const MESSAGE_TONES = ['pop', 'bubble', 'ding', 'chirp', 'drop'];
export const NOTICE_TONES = ['chime', 'bell', 'harp', 'rise', 'soft'];
export const TONES = ['default', 'none', ...MESSAGE_TONES, ...NOTICE_TONES];

const audience = (value) => ({ type: String, enum: AUDIENCES, default: value });

const userSchema = new Schema({
  publicId: { type: String, required: true, unique: true }, // short number people can read out
  username: { type: String, required: true, unique: true },
  displayName: { type: String, required: true },
  nameKey: { type: String, required: true, index: true },
  avatarUrl: { type: String, default: null },
  avatarMedia: { type: Schema.Types.ObjectId, ref: 'Media', default: null },
  coverUrl: { type: String, default: null },
  coverMedia: { type: Schema.Types.ObjectId, ref: 'Media', default: null },
  bio: { type: String, default: '' },
  country: { type: String, default: null }, // ISO 3166-1 alpha-2
  city: { type: String, default: null },
  gender: { type: String, enum: ['male', 'female', null], default: null },
  lang: { type: String, enum: ['ar', 'en'], default: 'ar' },
  verified: { type: Boolean, default: false },

  privacy: Object.fromEntries(Object.entries(PRIVACY_DEFAULTS).map(([k, v]) => [k, audience(v)])),
  readReceipts: { type: Boolean, default: true }, // off: nobody sees that I read, and I do not see that others read
  showTyping: { type: Boolean, default: true },
  roomPresence: { type: Boolean, default: true }, // the line "… came in" when I open a room
  inviteBlocks: { type: [Schema.Types.ObjectId], default: [] }, // people whose invitations I never want to get
  notifications: {
    disabled: { type: [{ type: String, enum: NOTIFICATION_KINDS }], default: [] },
    quietStart: { type: Number, default: null }, // minutes from midnight, user's time zone
    quietEnd: { type: Number, default: null },
    timeZone: { type: String, default: 'Africa/Cairo' },
    messageTone: { type: String, enum: TONES, default: 'pop' },
    noticeTone: { type: String, enum: TONES, default: 'chime' },
    inAppSound: { type: Boolean, default: true }, // a short sound inside the app too, when something arrives
    vibrate: { type: Boolean, default: true },
  },

  status: { type: String, enum: ['active', 'suspended', 'banned', 'deleted'], default: 'active', index: true },
  suspendedUntil: { type: Date, default: null },
  statusReason: { type: String, default: null },
  limits: { type: Schema.Types.Mixed, default: {} }, // feature → { until, reason }, set by the team
  messagingRestrictedUntil: { type: Date, default: null },

  passwordHash: { type: String, default: null, select: false },
  passwordSetAt: { type: Date, default: null }, // null: an account from before passwords
  recoveryHash: { type: String, default: null, select: false },
  recoverySetAt: { type: Date, default: null },
  usernameChangedAt: { type: Date, default: null },
  nameChanges: { type: [Date], default: [] }, // when the display name was changed, for the monthly limit
  renameCount: { type: Number, default: 0 },
  // Accounts the server runs: 'helper' is the bot people write to; 'member' fills a room for its creator.
  nameMark: { type: String, default: null }, // what stands beside the name: auto (null), none, pet, status, family, vip or badge:<id>
  botRole: { type: String, enum: [null, 'helper', 'member', 'desk'], default: null },
  rank: { type: Schema.Types.ObjectId, default: null }, // from the dashboard (ranks); shown on the profile
  transferPinHash: { type: String, default: null, select: false }, // the code a transfer rank types in «إدارة سمر»
  botOwner: { type: Schema.Types.ObjectId, default: null },
  botRoom: { type: Schema.Types.ObjectId, default: null, index: true },
  lastSeenAt: { type: Date, default: Date.now, index: true },
  entryMessage: { text: { type: String, default: '' }, color: { type: String, default: '#F2D79B' } }, // shown in rooms while VIP or the pass lasts
  pinnedTweet: { type: Schema.Types.ObjectId, default: null },
}, { timestamps: true, collection: 'users', minimize: false });

userSchema.index({ createdAt: -1 });
userSchema.index({ country: 1, lastSeenAt: -1 });

export const User = mongoose.model('User', userSchema);

const visitSchema = new Schema({
  owner: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  visitor: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  count: { type: Number, default: 0 },
  lastAt: { type: Date, default: Date.now },
}, { collection: 'profile_visits' });
visitSchema.index({ owner: 1, visitor: 1 }, { unique: true });
visitSchema.index({ owner: 1, lastAt: -1, _id: -1 });
export const ProfileVisit = mongoose.model('ProfileVisit', visitSchema);
