import mongoose from 'mongoose';

const { Schema } = mongoose;
const user = { type: Schema.Types.ObjectId, ref: 'User', required: true };

const memberSchema = new Schema({
  user,
  unread: { type: Number, default: 0 },
  readSeq: { type: Number, default: 0 },
  deliveredSeq: { type: Number, default: 0 },
  clearedSeq: { type: Number, default: 0 }, // "delete chat" hides everything up to here, for this member only
  archived: { type: Boolean, default: false },
  pinned: { type: Boolean, default: false },
  mutedUntil: { type: Date, default: null },
}, { _id: false });

const conversationSchema = new Schema({
  pair: { type: String, required: true, unique: true },
  members: { type: [memberSchema], required: true }, // always exactly two
  lastSeq: { type: Number, default: 0 },
  lastMessage: { type: Schema.Types.ObjectId, ref: 'PrivateMessage', default: null },
  lastMessageAt: { type: Date, default: Date.now },
  disappearingSeconds: { type: Number, default: 0 },
}, { timestamps: true, collection: 'private_conversations' });
conversationSchema.index({ 'members.user': 1, lastMessageAt: -1, _id: -1 });
export const Conversation = mongoose.model('PrivateConversation', conversationSchema);

export const MESSAGE_TYPES = ['text', 'image', 'video', 'voice', 'audio', 'document', 'location', 'contact', 'sticker', 'poll'];

const messageSchema = new Schema({
  conversation: { type: Schema.Types.ObjectId, ref: 'PrivateConversation', required: true },
  seq: { type: Number, required: true }, // order and receipts; grows by one inside a conversation
  sender: user,
  clientId: { type: String, required: true }, // made by the phone: a retry can never create a second message
  type: { type: String, enum: [...MESSAGE_TYPES, 'sealed', 'gift', 'system', 'invite', 'tweet'], required: true },
  text: { type: String, default: '' },
  searchKey: { type: String, default: '' },
  style: { bold: Boolean, italic: Boolean, color: String },
  media: { type: Schema.Types.ObjectId, ref: 'Media', default: null },
  location: { lat: Number, lng: Number, label: String },
  contact: { type: Schema.Types.ObjectId, ref: 'User', default: null },
  replyTo: { type: Schema.Types.ObjectId, ref: 'PrivateMessage', default: null },
  sticker: { type: String, default: null },
  poll: { type: Schema.Types.ObjectId, ref: 'Poll', default: null },
  gift: { type: Schema.Types.Mixed, default: null },
  tweet: { type: Schema.Types.Mixed, default: null }, // a shared post as it was then: { id, text, author: { id, name, avatarUrl }, imageUrl }
  invite: { type: Schema.Types.Mixed, default: null }, // { kind, id, to, name, imageUrl, status: open|accepted|declined|cancelled }
  sealed: { type: Schema.Types.Mixed, default: null }, // encrypted on the phones; see e2e.js
  viewOnce: { type: Boolean, default: false },
  viewedAt: { type: Date, default: null },
  forwarded: { type: Boolean, default: false },
  system: { key: String, value: Schema.Types.Mixed },
  reactions: { type: [new Schema({ user, emoji: String }, { _id: false })], default: [] }, // two at most
  pinnedAt: { type: Date, default: null },
  editedAt: { type: Date, default: null },
  deletedAt: { type: Date, default: null },
  hiddenFor: { type: [Schema.Types.ObjectId], default: [] }, // two at most
  expiresAt: { type: Date, default: null },
}, { timestamps: true, collection: 'private_messages' });
messageSchema.index({ conversation: 1, seq: -1 }, { unique: true });
messageSchema.index({ sender: 1, clientId: 1 }, { unique: true });
messageSchema.index({ conversation: 1, pinnedAt: -1 }, { partialFilterExpression: { pinnedAt: { $type: 'date' } } });
// The minute job deletes expired messages with their files; this index is the safety net an hour later.
messageSchema.index({ expiresAt: 1 }, { expireAfterSeconds: 3600 });
export const Message = mongoose.model('PrivateMessage', messageSchema);
