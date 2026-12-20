import mongoose from 'mongoose';
import { z } from 'zod';
import { id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { getSettings } from '../settings/settings.js';
import { defineSpace } from './space.js';

const { Schema } = mongoose;
const eventSchema = new Schema({ group: { type: Schema.Types.ObjectId, required: true }, by: Schema.Types.ObjectId, title: String, details: String, place: String, at: Date, going: { type: Number, default: 0 }, cancelled: { type: Boolean, default: false } }, { timestamps: true, collection: 'group_events' });
eventSchema.index({ group: 1, at: 1 });
const GroupEvent = mongoose.model('GroupEvent', eventSchema);
const rsvpSchema = new Schema({ event: Schema.Types.ObjectId, user: Schema.Types.ObjectId }, { collection: 'group_event_rsvps' });
rsvpSchema.index({ event: 1, user: 1 }, { unique: true });
const Rsvp = mongoose.model('GroupEventRsvp', rsvpSchema);

/** Private: never listed, never ranked, never boosted, no live audio. Those fields do not exist here. */
export const groups = defineSpace({
  kind: 'group', plural: 'groups', tag: 'Groups',
  roles: { owner: 4, admin: 3, moderator: 2, member: 1 },
  defaults: { editInfo: 3, invite: 1, approve: 2, deleteMessages: 2, pin: 2, mute: 2, kick: 2, ban: 3, assignRoles: 3, assignBadges: 4, announce: 3, viewLog: 3 },
  joinMode: 'invite',
  announceJoin: true,
  guardOn: false, // private: its creator decides
  guardRank: 4, // the creator
  extra: {},
  input: {},
  view: { keepDays: z.number().describe('messages older than this are erased from the server; 0 = kept') },
  extraView: async () => { const { keepDays } = (await getSettings()).groups; return () => ({ keepDays }); },
  guestRead: () => false,
  routes: {
    after({ api, enter, can, systemMessage }) {
      const EventDto = z.object({ id: z.string(), title: z.string(), details: z.string(), place: z.string(), at: z.string(), going: z.number(), mine: z.boolean(), by: UserCard.nullable(), cancelled: z.boolean() });
      const toEvents = async (viewer, rows) => {
        const [cards, mine] = await Promise.all([cardMap(viewer, rows.map((e) => e.by)), Rsvp.find({ user: viewer, event: { $in: rows.map((e) => e._id) } }).distinct('event')]);
        const set = new Set(mine.map(String));
        return rows.map((e) => ({ id: e._id, title: e.title, details: e.details, place: e.place, at: e.at, going: e.going, mine: set.has(String(e._id)), by: cards.get(String(e.by)) ?? null, cancelled: e.cancelled }));
      };
      const byId = z.object({ id });
      const byEvent = z.object({ id, eventId: id });
      api.route({ method: 'get', path: '/:id/events', summary: 'Coming group events', params: byId, response: z.array(EventDto), handler: async ({ user, params }) => { await enter(user._id, params.id); return toEvents(user._id, await GroupEvent.find({ group: params.id, cancelled: false, at: { $gt: new Date(Date.now() - 36e5 * 6) } }).sort({ at: 1 }).limit(50).lean()); } });
      api.route({
        method: 'post', path: '/:id/events', summary: 'Create an event', status: 201, params: byId, body: z.object({ title: z.string().trim().min(2).max(100), details: z.string().trim().max(1000).default(''), place: z.string().trim().max(150).default(''), at: z.iso.datetime() }), response: EventDto,
        handler: async ({ user, params, body }) => {
          const { space } = await enter(user._id, params.id, { action: 'announce' });
          const event = (await GroupEvent.create({ ...body, group: space._id, by: user._id })).toObject();
          await systemMessage(space, user._id, 'event', body.title);
          return (await toEvents(user._id, [event]))[0];
        },
      });
      api.route({
        method: 'put', path: '/:id/events/:eventId/going', summary: 'I am coming, or not', params: byEvent, body: z.object({ going: z.boolean() }), response: ok,
        handler: async ({ user, params, body }) => {
          await enter(user._id, params.id);
          if (!await GroupEvent.exists({ _id: params.eventId, group: params.id, cancelled: false })) throw new AppError('NOT_FOUND');
          const key = { event: params.eventId, user: user._id };
          const changed = body.going ? (await Rsvp.updateOne(key, {}, { upsert: true })).upsertedCount : -(await Rsvp.deleteOne(key)).deletedCount;
          if (changed) await GroupEvent.updateOne({ _id: params.eventId }, { $inc: { going: changed } });
          return OK;
        },
      });
      api.route({
        method: 'delete', path: '/:id/events/:eventId', summary: 'Cancel an event', params: byEvent, response: ok,
        handler: async ({ user, params }) => {
          const { space, member } = await enter(user._id, params.id);
          const done = await GroupEvent.findOneAndUpdate({ _id: params.eventId, group: params.id, ...(!can(space, member, 'announce') && { by: user._id }) }, { cancelled: true });
          if (!done) throw new AppError('NOT_FOUND');
          return OK;
        },
      });
    },
  },
});

/** Groups keep their messages for a set number of days. Runs every hour. */
export async function purgeGroupMessages(now = new Date()) {
  const { keepDays } = (await getSettings()).groups;
  return keepDays ? groups.purgeBefore(new Date(now - keepDays * 864e5)) : 0;
}
