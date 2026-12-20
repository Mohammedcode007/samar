import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate } from '../../lib/infra.js';

const { Schema } = mongoose;
const pollSchema = new Schema({
  owner: { type: Schema.Types.ObjectId, required: true }, question: String,
  options: [new Schema({ text: String, votes: { type: Number, default: 0 } })], // ten at most
  multiple: Boolean, closesAt: { type: Date, default: null }, voters: { type: Number, default: 0 },
  place: { kind: String, id: Schema.Types.ObjectId },
}, { timestamps: true, collection: 'polls' });
export const Poll = mongoose.model('Poll', pollSchema);
const voteSchema = new Schema({ poll: Schema.Types.ObjectId, user: Schema.Types.ObjectId, options: [Schema.Types.ObjectId] }, { timestamps: true, collection: 'poll_votes' });
voteSchema.index({ poll: 1, user: 1 }, { unique: true });
const Vote = mongoose.model('PollVote', voteSchema);

export const PollInput = z.object({ question: z.string().trim().min(1).max(300), options: z.array(z.string().trim().min(1).max(120)).min(2).max(10), multiple: z.boolean().default(false), closesInHours: z.number().int().min(1).max(720).nullable().default(null) });
export const PollDto = z.object({ id: z.string(), question: z.string(), multiple: z.boolean(), closesAt: z.string().nullable(), voters: z.number(), options: z.array(z.object({ id: z.string(), text: z.string(), votes: z.number() })), mine: z.array(z.string()) });

export const createPoll = async (owner, input, place, session) => (await Poll.create([{ owner, place, question: input.question, multiple: input.multiple, options: input.options.map((text) => ({ text })), closesAt: input.closesInHours ? new Date(Date.now() + input.closesInHours * 36e5) : null }], { session }))[0];

/** viewer null: the neutral form for broadcasts. */
export async function pollMap(viewer, ids) {
  const list = ids.filter(Boolean);
  if (!list.length) return new Map();
  const [polls, votes] = await Promise.all([Poll.find({ _id: { $in: list } }).lean(), viewer ? Vote.find({ poll: { $in: list }, user: viewer }).lean() : []]);
  const mine = new Map(votes.map((v) => [String(v.poll), v.options]));
  return new Map(polls.map((p) => [String(p._id), { id: p._id, question: p.question, multiple: p.multiple, closesAt: p.closesAt, voters: p.voters, options: p.options.map((o) => ({ id: o._id, text: o.text, votes: o.votes })), mine: mine.get(String(p._id)) ?? [] }]));
}

/** place kind → (user, id) => throws unless the user may take part; returns a function that tells the others. */
export const pollPlaces = {};

const api = createApi('Polls', '/api/v1/polls');
export default api;
api.route({
  method: 'put', path: '/:id/vote', summary: 'Vote, change my vote, or remove it with an empty list', limit: [60, 60], params: z.object({ id }), body: z.object({ options: z.array(id).max(10) }), response: PollDto,
  handler: async ({ user, params, body }) => {
    const poll = await Poll.findById(params.id).lean();
    if (!poll) throw new AppError('NOT_FOUND');
    const tell = await pollPlaces[poll.place.kind](user, poll.place.id);
    if (poll.closesAt && poll.closesAt < new Date()) throw new AppError('POLL_CLOSED');
    const valid = new Set(poll.options.map((o) => String(o._id)));
    const chosen = [...new Set(body.options)];
    if (chosen.some((o) => !valid.has(o)) || (!poll.multiple && chosen.length > 1)) throw new AppError('VALIDATION_ERROR');
    const run = () => inTransaction(async (session) => {
      const before = await Vote.findOneAndUpdate({ poll: poll._id, user: user._id }, { options: chosen }, { upsert: true, session }).lean();
      const change = (list, by) => (list?.length ? Poll.updateOne({ _id: poll._id }, { $inc: { 'options.$[o].votes': by } }, { arrayFilters: [{ 'o._id': { $in: list } }], session }) : null);
      await change(before?.options, -1);
      await change(chosen.map((o) => new mongoose.Types.ObjectId(o)), 1);
      const diff = (chosen.length ? 1 : 0) - (before?.options.length ? 1 : 0);
      if (diff) await Poll.updateOne({ _id: poll._id }, { $inc: { voters: diff } }, { session });
    });
    await run().catch((err) => { if (isDuplicate(err)) return run(); throw err; });
    const neutral = (await pollMap(null, [poll._id])).get(String(poll._id));
    tell?.('poll:update', JSON.parse(JSON.stringify({ poll: neutral })));
    return (await pollMap(user._id, [poll._id])).get(String(poll._id));
  },
});
