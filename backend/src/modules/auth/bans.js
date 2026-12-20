import mongoose from 'mongoose';
import { AppError } from '../../config/errors.js';

const { Schema } = mongoose;
/** Many homes and phones can share one address, so a network ban always has an end and stops sign-in only. */
const schema = new Schema({ ip: { type: String, required: true, unique: true }, until: { type: Date, required: true }, reason: String, user: Schema.Types.ObjectId, by: Schema.Types.ObjectId }, { timestamps: true, collection: 'network_bans' });
schema.index({ until: 1 }, { expireAfterSeconds: 0 });
export const NetworkBan = mongoose.model('NetworkBan', schema);

export async function assertNetwork(ip) {
  const ban = ip && await NetworkBan.findOne({ ip, until: { $gt: new Date() } }).lean();
  if (ban) throw new AppError('NETWORK_BANNED', { until: ban.until });
}
