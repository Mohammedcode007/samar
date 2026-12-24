import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { isDuplicate, sameId } from '../../lib/infra.js';
import { User } from '../users/user.model.js';
import { Message } from '../chats/chat.models.js';
import { getConversation, visible } from '../chats/chat.service.js';
import { openWithKey } from '../chats/e2e.js';

const { Schema } = mongoose;
export const REASONS = ['spam', 'harassment', 'hate', 'sexual', 'violence', 'impersonation', 'scam', 'other'];

const schema = new Schema({
  reporter: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  targetType: { type: String, enum: ['user', 'message', 'room', 'group', 'room_message', 'group_message', 'story', 'tweet', 'comment'], required: true },
  targetId: { type: Schema.Types.ObjectId, required: true },
  reportedUser: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  reason: { type: String, enum: REASONS, required: true },
  details: { type: String, default: '' },
  snapshot: { type: Schema.Types.Mixed, default: null }, // evidence survives later edits and deletes
  status: { type: String, enum: ['open', 'actioned', 'dismissed'], default: 'open' },
  resolvedBy: { type: Schema.Types.ObjectId, ref: 'Admin', default: null },
  resolvedAt: { type: Date, default: null },
  note: { type: String, default: '' },
}, { timestamps: true, collection: 'reports' });
schema.index({ status: 1, _id: -1 });
schema.index({ reportedUser: 1, _id: -1 });
// One open report per person per target; they can report again after it is resolved.
schema.index({ reporter: 1, targetType: 1, targetId: 1 }, { unique: true, partialFilterExpression: { status: 'open' } });
export const Report = mongoose.model('Report', schema);

/** target type → (user, id) => { owner, snapshot }, or throws when this person may not see the target. Filled in app.js. */
export const reportTargets = {};

const api = createApi('Reports', '/api/v1/reports');
export default api;

api.route({
  method: 'post', path: '/', summary: 'Report a person, message, room, group, story, post or comment', limit: [20, 3600], status: 201, response: ok,
  body: z.object({ targetType: z.enum(schema.path('targetType').enumValues), targetId: id, reason: z.enum(REASONS), details: z.string().trim().max(1000).default(''), messageKey: z.string().regex(/^[A-Za-z0-9_-]{43}$/).optional().describe('Encrypted private message: its key, so the team can read exactly what was sent') }),
  handler: async ({ user, body }) => {
    let reportedUser = body.targetId;
    let snapshot = null;
    if (body.targetType === 'message') {
      const message = await Message.findById(body.targetId).lean();
      if (!message) throw new AppError('NOT_FOUND');
      const conv = await getConversation(user._id, message.conversation); // only a member can report it
      if (!await Message.exists({ _id: message._id, ...visible(conv, user._id) })) throw new AppError('NOT_FOUND');
      reportedUser = message.sender;
      snapshot = { type: message.type, text: message.text, media: message.media, sentAt: message.createdAt };
      if (message.type === 'sealed') {
        // Opened with the key the reporter gave; it fails unless this is exactly what the sender stored.
        const opened = body.messageKey && message.sealed ? openWithKey(message.sealed, body.messageKey) : null;
        snapshot = opened
          ? { type: opened.type ?? 'text', text: String(opened.text ?? '').slice(0, 20000), media: message.media, encrypted: true, verified: true, sentAt: message.createdAt }
          : { type: 'sealed', text: '', media: message.media, encrypted: true, verified: false, sentAt: message.createdAt };
      }
    } else if (reportTargets[body.targetType]) {
      const found = await reportTargets[body.targetType](user, body.targetId);
      reportedUser = found.owner;
      snapshot = JSON.parse(JSON.stringify(found.snapshot));
    } else {
      const target = await User.findById(body.targetId).select('displayName username bio avatarUrl').lean();
      if (!target) throw new AppError('USER_NOT_FOUND');
      snapshot = { displayName: target.displayName, username: target.username, bio: target.bio, avatarUrl: target.avatarUrl };
    }
    if (sameId(reportedUser, user._id)) throw new AppError('CANNOT_TARGET_SELF');
    try {
      await Report.create({ ...body, reporter: user._id, reportedUser, snapshot });
    } catch (err) {
      if (isDuplicate(err)) throw new AppError('CONFLICT');
      throw err;
    }
    return OK;
  },
});
