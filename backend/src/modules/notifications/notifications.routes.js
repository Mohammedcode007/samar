import { z } from 'zod';
import { createApi, cursorFilter, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { Notification } from './notifications.service.js';

const api = createApi('Notifications', '/api/v1/notifications');
export default api;

const NotificationDto = z.object({
  id: z.string(), kind: z.string(), actor: UserCard.nullable(), data: z.record(z.string(), z.any()), read: z.boolean(), createdAt: z.string(),
});

api.route({
  method: 'get', path: '/', summary: 'Notification history (kept 90 days)', query: pageQuery(),
  response: page(NotificationDto).extend({ unread: z.number() }),
  handler: async ({ user, query }) => {
    const [rows, unread] = await Promise.all([
      Notification.find({ user: user._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(),
      Notification.countDocuments({ user: user._id, readAt: null }),
    ]);
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    const cards = await cardMap(user._id, items.map((n) => n.actor).filter(Boolean));
    return {
      items: items.map((n) => ({ id: n._id, kind: n.kind, actor: cards.get(String(n.actor)) ?? null, data: n.data ?? {}, read: Boolean(n.readAt), createdAt: n.createdAt })),
      nextCursor, unread,
    };
  },
});

api.route({
  method: 'post', path: '/read', summary: 'Mark everything as read', response: ok,
  handler: async ({ user }) => {
    await Notification.updateMany({ user: user._id, readAt: null }, { readAt: new Date() });
    return OK;
  },
});
