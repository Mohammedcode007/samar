import { Server } from 'socket.io';
import { createAdapter } from '@socket.io/redis-adapter';
import { z } from 'zod';
import { AppError, langOf } from '../config/errors.js';
import { env } from '../config/env.js';
import { logger, redis, sameId } from '../lib/infra.js';
import { attachIo, emitPresence, emitToUser } from '../lib/bus.js';
import { rateLimit } from '../lib/rateLimit.js';
import { callOverSocket, id } from '../lib/http.js';
import { assertUsable, authenticateUser } from '../modules/auth/guards.js';
import { Admin, Session, can } from '../modules/auth/auth.models.js';
import { entryMessageOf } from '../modules/economy/store.js';
import { getSettings } from '../modules/settings/settings.js';
import { User } from '../modules/users/user.model.js';
import { cardsByIds, publicCards } from '../modules/users/users.dto.js';
import { SendInput, toMessages } from '../modules/chats/chat.dto.js';
import * as chat from '../modules/chats/chat.service.js';
import { rooms } from '../modules/spaces/rooms.js';
import { groups } from '../modules/spaces/groups.js';
import { partnerIn } from '../modules/growth/together.js';
import { opened } from '../modules/growth/growth.js';
import { leave, touch } from './presence.js';
import { arrive, depart, stillHere } from '../modules/spaces/here.js';

const spaces = { room: rooms, group: groups };
const place = z.object({ kind: z.enum(['room', 'group']), id });

/**
 * Client → server events. Every one is acknowledged with { ok: true, data } or { ok: false, error }.
 * `limit` is [count, seconds] per user.
 */
export const CLIENT_EVENTS = {
  /**
   * Any endpoint of the API over the open connection: same validation, permissions and limits, without a new
   * request each time. Files still go straight to storage, and signing in happens before a socket exists.
   */
  api: {
    limit: [900, 60],
    schema: z.object({ method: z.enum(['get', 'post', 'put', 'patch', 'delete']), path: z.string().regex(/^\/[\w\-./%]{1,300}$/), lang: z.enum(['ar', 'en']).optional(), query: z.record(z.string(), z.any()).nullish(), body: z.any().optional() }),
    run: async (ctx, call) => {
      if ((await getSettings()).app.maintenance) throw new AppError('MAINTENANCE');
      const session = await Session.findById(ctx.session._id).lean();
      if (!session || session.revokedAt) throw new AppError('SESSION_REVOKED');
      assertUsable(ctx.user);
      return callOverSocket({ user: ctx.user, session, ip: ctx.ip, lang: call.lang ?? ctx.lang }, { ...call, query: call.query ?? undefined, body: call.body ?? undefined });
    },
  },
  'message:send': {
    limit: [120, 60],
    schema: z.object({ conversationId: id, message: SendInput }),
    run: async ({ user }, { conversationId, message }) => {
      const sent = await chat.sendMessage(user, conversationId, message);
      return (await toMessages(user._id, [sent.message]))[0];
    },
  },
  'message:delivered': {
    limit: [600, 60],
    schema: z.object({ conversationId: id, seq: z.number().int().min(0) }),
    run: ({ user }, p) => chat.markReceipt(user, p.conversationId, 'delivered', p.seq),
  },
  'message:read': {
    limit: [600, 60],
    schema: z.object({ conversationId: id, seq: z.number().int().min(0) }),
    run: ({ user }, p) => chat.markReceipt(user, p.conversationId, 'read', p.seq),
  },
  'typing:set': {
    limit: [120, 60],
    schema: z.object({ conversationId: id, typing: z.boolean() }),
    run: async ({ user }, p) => {
      const conv = await chat.getConversation(user._id, p.conversationId);
      const peer = chat.peerOf(conv, user._id);
      await chat.assertCanMessage(user, peer); // a blocked person must not see typing
      if (user.showTyping === false) return;
      emitToUser(peer, 'typing:update', { ...p, userId: String(user._id) });
    },
  },
  'presence:watch': {
    limit: [120, 60],
    schema: z.object({ userIds: z.array(id).max(100) }),
    run: async ({ user, socket }, { userIds }) => {
      for (const room of socket.rooms) if (room.startsWith('presence:')) socket.leave(room);
      const cards = await cardsByIds(user._id, [...new Set(userIds)]);
      const open = cards.filter((c) => c.online !== null);
      await socket.join(open.map((c) => `presence:${c.id}`));
      return open.map((c) => ({ userId: c.id, online: c.online, lastSeenAt: c.lastSeenAt }));
    },
  },
  'space:enter': {
    limit: [120, 60],
    schema: place,
    run: async ({ user, socket }, p) => {
      // Members only, so a guest never receives what is said inside.
      const { member } = await spaces[p.kind].enter(user._id, p.id);
      await socket.join(spaces[p.kind].channel(p.id));
      if (p.kind === 'room') await arrive(p.id, user._id, socket.id);
      // Others see the entrance effect the person bought, at most once in ten minutes.
      if (p.kind === 'room' && member && await redis.set(`entrance:${p.id}:${user._id}`, '1', 'EX', 600, 'NX')) {
        const card = (await publicCards([user._id])).get(String(user._id));
        const entry = await entryMessageOf(user);
        const partner = await partnerIn(user._id, p.id);
        if (card.look.items.entrance || entry || card.look.vip || partner) io().to(`room:${p.id}`).emit('room:entrance', { id: p.id, user: card, entry, partner });
      }
    },
  },
  'space:leave': {
    limit: [120, 60],
    schema: place,
    run: async ({ user, socket }, p) => {
      await socket.leave(spaces[p.kind].channel(p.id));
      if (p.kind === 'room') await depart(p.id, user._id, socket.id);
    },
  },
  'space:typing': {
    limit: [60, 60],
    schema: place,
    run: async ({ user, socket }, p) => {
      await spaces[p.kind].enter(user._id, p.id);
      if (user.showTyping === false) return;
      socket.to(spaces[p.kind].channel(p.id)).emit('space:typing', { ...p, userId: String(user._id), name: user.displayName });
    },
  },
  'auth:refresh': {
    limit: [30, 60],
    schema: z.object({ accessToken: z.string().max(2000) }),
    run: async (ctx, { accessToken }) => {
      const next = await authenticateUser(accessToken);
      if (!sameId(next.session._id, ctx.session._id)) throw new AppError('UNAUTHENTICATED');
      ctx.setExpiry(next.expiresAt);
    },
  },
};

/** The caller's address, trusting exactly as many proxies as HTTP does. */
function addressOf(socket) {
  const chain = [...String(socket.handshake.headers['x-forwarded-for'] ?? '').split(',').map((s) => s.trim()).filter(Boolean), socket.handshake.address];
  return chain[Math.max(0, chain.length - 1 - env.TRUST_PROXY)];
}

/** How long a lost connection keeps its place in the rooms, waiting for the phone to come back. */
export const roomGrace = { ms: 45_000 }; // tests make it short

let server;
const io = () => server;

export async function attachRealtime(httpServer) {
  const io = new Server(httpServer, {
    cors: { origin: env.CORS_ORIGINS },
    maxHttpBufferSize: 256 * 1024, // text only: files go to Cloudinary
    perMessageDeflate: { threshold: 2048 }, // long lists travel compressed
    // Patient with weak phone networks: a slow answer is not a lost connection (the defaults of Socket.IO).
    pingInterval: 25_000,
    pingTimeout: 20_000,
    transports: ['websocket', 'polling'],
  });
  const [pub, sub] = [redis.duplicate(), redis.duplicate()];
  io.adapter(createAdapter(pub, sub));
  attachIo(io);
  server = io;

  const fail = (err, lang) => {
    if (!(err instanceof AppError)) logger.error({ err }, 'socket event failed');
    const known = err instanceof AppError ? err : new AppError('INTERNAL_ERROR');
    return { ...known.toBody(lang).error, status: known.status };
  };

  io.use(async (socket, next) => {
    const lang = langOf(socket.handshake.auth?.lang);
    try {
      if ((await getSettings()).app.maintenance) throw new AppError('MAINTENANCE');
      const proven = await authenticateUser(socket.handshake.auth?.token);
      socket.data = { userId: String(proven.user._id), lang }; // shared between instances, so only what they need
      socket.proven = { ...proven, ip: addressOf(socket) };
      next();
    } catch (err) {
      const body = fail(err, lang);
      next(Object.assign(new Error(body.code), { data: body }));
    }
  });

  io.on('connection', async (socket) => {
    const { user, session, expiresAt, ip } = socket.proven;
    const { lang } = socket.data;
    const userId = String(user._id);

    // A socket never outlives its access token unless the app refreshes it.
    let expiry;
    const setExpiry = (at) => {
      clearTimeout(expiry);
      expiry = setTimeout(() => socket.disconnect(true), Math.max(0, at - Date.now()));
      expiry.unref();
    };
    setExpiry(expiresAt);
    const openRooms = () => [...socket.rooms].filter((r) => /^room:[a-f0-9]{24}$/.test(r)).map((r) => r.slice(5));
    const heartbeat = setInterval(() => {
      touch(userId, socket.id).catch(() => {});
      stillHere(openRooms(), userId, socket.id).catch(() => {});
    }, 25_000);
    heartbeat.unref();

    // The app asks this every few seconds: no answer means the connection is gone, so it shows the reconnect bar.
    socket.on('sys:ping', (_payload, ack) => { if (typeof ack === 'function') ack({ ok: true }); });

    // Handlers are registered before the first await, so an early event is not lost.
    for (const [event, def] of Object.entries(CLIENT_EVENTS)) {
      socket.on(event, async (payload, ack) => {
        const reply = typeof ack === 'function' ? ack : () => {};
        try {
          await rateLimit(`ws:${event}:${userId}`, ...def.limit);
          const parsed = def.schema.safeParse(payload);
          if (!parsed.success) throw new AppError('VALIDATION_ERROR', { issues: parsed.error.issues.map((i) => ({ path: i.path.join('.'), message: i.message })) });
          // Fresh copy: privacy and restrictions may have changed since connecting.
          const fresh = await User.findById(userId).lean();
          const data = await def.run({ user: fresh, session, socket, setExpiry, ip, lang }, parsed.data);
          reply({ ok: true, data: data === undefined ? null : JSON.parse(JSON.stringify(data)) });
        } catch (err) {
          reply({ ok: false, error: fail(err, lang) });
        }
      });
    }

    // The rooms are read before the socket forgets them. A dropped connection usually comes back in a few
    // seconds: the person stays in the room for a short grace, so a weak network does not write
    // "went out … came in" again and again. If they do not come back, they leave when it ends.
    socket.on('disconnecting', () => {
      const left = openRooms();
      if (!left.length) return;
      setTimeout(() => {
        for (const roomId of left) depart(roomId, userId, socket.id).catch((err) => logger.error({ err }, 'room exit failed'));
      }, roomGrace.ms).unref();
    });
    socket.on('disconnect', async () => {
      clearTimeout(expiry);
      clearInterval(heartbeat);
      try {
        if (await leave(userId, socket.id)) {
          const lastSeenAt = new Date();
          await User.updateOne({ _id: userId }, { lastSeenAt });
          emitPresence(userId, { userId, online: false });
        }
      } catch (err) {
        logger.error({ err }, 'disconnect cleanup failed');
      }
    });

    // Private groups are always live; a public room only while it is open on the screen.
    const mine = await groups.Member.find({ user: userId, state: 'active' }).limit(500).distinct('space');
    await socket.join([`user:${userId}`, `session:${session._id}`, ...mine.map(groups.channel)]);
    const team = await Admin.findOne({ user: userId, active: true }).lean();
    if (team && can(team, 'support.read')) await socket.join('staff:support');
    if (await touch(userId, socket.id)) {
      await User.updateOne({ _id: userId }, { lastSeenAt: new Date() });
      emitPresence(userId, { userId, online: true });
    }
    socket.emit('ready', { userId });
    await opened(userId);
  });

  return async () => {
    await io.close();
    pub.disconnect();
    sub.disconnect();
  };
}
