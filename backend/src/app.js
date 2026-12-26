import express from 'express';
import { fileURLToPath } from 'node:url';
import helmet from 'helmet';
import cors from 'cors';
import compression from 'compression';
import { pinoHttp } from 'pino-http';
import swaggerUi from 'swagger-ui-express';
import mongoose from 'mongoose';
import { z } from 'zod';
import { env, isTest } from './config/env.js';
import { AppError } from './config/errors.js';
import { logger, redis } from './lib/infra.js';
import { createApi, errorHandler, openToSocket } from './lib/http.js';
import { buildOpenapi } from './lib/openapi.js';
import { SEND_KINDS, SEND_PLACES, getSettings } from './modules/settings/settings.js';
import { provider } from './modules/media/media.service.js';
import auth from './modules/auth/auth.routes.js';
import users from './modules/users/users.routes.js';
import social from './modules/social/social.routes.js';
import chats from './modules/chats/chat.routes.js';
import media from './modules/media/media.routes.js';
import notifications from './modules/notifications/notifications.routes.js';
import reports from './modules/reports/reports.js';
import admin from './modules/admin/admin.routes.js';
import catalog from './modules/catalog/catalog.js';
import engagement, { adminBadges } from './modules/engagement/engagement.js';
import wallet, { adminWallet } from './modules/economy/wallet.js';
import subscriptions, { adminSubscriptions } from './modules/economy/subscriptions.js';
import store from './modules/economy/store.js';
import gifts from './modules/economy/gifts.js';
import payments, { adminPayments, webhooks } from './modules/economy/payments.js';
import polls from './modules/polls/polls.js';
import { rooms } from './modules/spaces/rooms.js';
import { groups } from './modules/spaces/groups.js';
import audio, { livekit, livekitWebhook } from './modules/spaces/audio.js';
import tools, { scheduled, translateLanguages } from './modules/extras/extras.js';
import stories from './modules/stories/stories.js';
import tweets from './modules/tweets/tweets.js';
import shareTweets from './modules/tweets/share.js';
import support, { adminSupport } from './modules/support/support.js';
import search from './modules/search/search.js';
import platform from './modules/admin/platform.routes.js';
import announcements from './modules/admin/announcements.js';
import broadcasts from './modules/admin/broadcasts.js';
import music from './modules/growth/music.js';
import './modules/growth/roomBots.js'; // the "bot" account answers in private chats
import games from './modules/play/games.js';
import battles from './modules/play/battles.js';
import adminPlay from './modules/play/admin.js';
import growth from './modules/growth/growth.js';
import referral, { adminReferrals, publicPages } from './modules/growth/referral.js';
import families, { adminFamilies } from './modules/growth/families.js';
import together, { watchPages } from './modules/growth/together.js';
import lively from './modules/growth/lively.js';
import match from './modules/growth/match.js';
import earnings, { adminEarnings } from './modules/growth/earnings.js';
import help from './modules/growth/help.js';
import ranks, { adminRanks } from './modules/growth/ranks.js';
import arena from './modules/play/arena.js';
import calls, { adminCalls } from './modules/chats/calls.js';
import e2e from './modules/chats/e2e.js';
import { adminSite, sitePages } from './modules/site/site.js';
import './modules/reports/targets.js';

const system = createApi('System', '/api/v1');
system.route({
  method: 'get', path: '/config', auth: 'public', summary: 'What the app needs before sign-in',
  response: z.object({
    app: z.object({ nameAr: z.string(), nameEn: z.string(), maintenance: z.boolean(), minAppVersion: z.string() }),
    registration: z.object({ enabled: z.boolean(), nameMin: z.number(), nameMax: z.number() }),
    messages: z.object({ maxLength: z.number(), editWindowMinutes: z.number(), deleteWindowMinutes: z.number() }),
    features: z.object({ translateLanguages: z.array(z.string()), send: z.record(z.string(), z.record(z.string(), z.boolean())).describe('place → kind → allowed'), tweets: z.object({ enabled: z.boolean(), cooldownMinutes: z.number() }), e2e: z.boolean(), audio: z.boolean(), calls: z.boolean(), video: z.boolean(), stories: z.boolean(), translation: z.boolean(), games: z.boolean(), invite: z.boolean(), families: z.boolean(), match: z.boolean(), earnings: z.boolean(), watch: z.boolean(), meets: z.boolean(), bonds: z.boolean() }),
    uploads: z.object({ enabled: z.boolean(), imageMb: z.number(), videoMb: z.number(), audioMb: z.number(), documentMb: z.number() }),
  }),
  handler: async () => {
    const { send, tweets: tw, translation: tr, app, registration: r, messages: m, uploads, audio: a, stories: s, games: g, referral: i, families: f, match: v, earnings: e, together: t, calls: c } = await getSettings();
    return {
      app, registration: { enabled: r.enabled, nameMin: r.nameMin, nameMax: r.nameMax },
      messages: { maxLength: m.maxLength, editWindowMinutes: m.editWindowMinutes, deleteWindowMinutes: m.deleteWindowMinutes },
      features: { translateLanguages: translateLanguages(), send: Object.fromEntries(SEND_PLACES.map((p) => [p, Object.fromEntries(SEND_KINDS.map((k) => [k, send[`${p}${k[0].toUpperCase()}${k.slice(1)}`]]))])), tweets: { enabled: tw.enabled, cooldownMinutes: tw.cooldownMinutes }, e2e: true, audio: a.enabled && livekit.configured(), calls: c.voice && livekit.configured(), video: c.voice && c.video && livekit.configured(), stories: s.enabled, translation: tr.enabled && Boolean(env.TRANSLATE_URL), games: g.enabled, invite: i.enabled, families: f.enabled, match: v.enabled && livekit.configured(), earnings: e.enabled, ...t },
      uploads: { enabled: provider.configured(), ...uploads },
    };
  },
});

export const modules = [system, auth, users, social, chats, calls, e2e, media, notifications, reports, engagement, wallet, payments, subscriptions, store, gifts, polls, audio, rooms.api, groups.api, stories, tweets, shareTweets, support, search, scheduled, tools, announcements, music,
  games, battles, growth, referral, families, together, lively, match, earnings, help, ranks, adminRanks, arena, adminPlay, adminReferrals, adminFamilies, adminEarnings, adminCalls, adminSite,
  catalog, adminBadges, adminWallet, adminPayments, adminSubscriptions, adminSupport, broadcasts, platform, admin];

export function createApp() {
  const app = express();
  app.set('trust proxy', env.TRUST_PROXY);
  app.disable('x-powered-by');
  app.use(helmet());
  app.use(cors({ origin: env.CORS_ORIGINS, maxAge: 600 }));
  app.use(compression());
  // Webhook signatures cover the raw bytes, so these come before the JSON parser.
  app.use('/webhooks', webhooks, livekitWebhook);
  app.use(express.json({ limit: '256kb' }));
  if (!isTest) app.use(pinoHttp({ logger, autoLogging: { ignore: (req) => req.url.startsWith('/health') } }));

  app.get('/health/live', (_req, res) => res.json({ status: 'ok' }));
  app.get('/health/ready', async (_req, res) => {
    const mongo = mongoose.connection.readyState === 1;
    const cache = await redis.ping().then(() => true, () => false);
    res.status(mongo && cache ? 200 : 503).json({ status: mongo && cache ? 'ok' : 'unavailable', mongo, redis: cache });
  });

  const spec = buildOpenapi(env.APP_BASE_URL);
  app.get('/docs.json', (_req, res) => res.json(spec));
  app.use('/docs', swaggerUi.serve, swaggerUi.setup(spec));

  // Moving symbols made for Samar (ranks, leaderboard). Phones and the dashboard load them from here.
  app.use('/art', express.static(fileURLToPath(new URL('./art', import.meta.url)), { maxAge: '7d', setHeaders: (res) => res.set('Cross-Origin-Resource-Policy', 'cross-origin') }));
  app.use(publicPages, watchPages, sitePages);
  for (const m of modules) app.use(m.base, m.router);
  openToSocket(modules);
  app.use((_req, _res, next) => next(new AppError('NOT_FOUND')));
  app.use(errorHandler(logger));
  return app;
}
