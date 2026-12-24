import http from 'node:http';
import mongoose from 'mongoose';
import { env } from './config/env.js';
import { connectDb, logger, redis } from './lib/infra.js';
import { createApp } from './app.js';
import { attachRealtime } from './realtime/index.js';
import { startPush } from './modules/notifications/notifications.service.js';
import { startGames } from './modules/play/games.js';
import { startMaintenance } from './jobs/maintenance.js';
import { claimExistingNames, cleanHiddenInNames } from './modules/users/nameClaims.js';
import { ensureBot } from './modules/growth/roomBots.js';
import { ensureDesk, ensureRanks } from './modules/growth/ranks.js';

const server = http.createServer(createApp());
await connectDb();
const closeRealtime = await attachRealtime(server);
const closePush = startPush();
const closeJobs = await startMaintenance();
const closeGames = startGames();
// Names from before the one-owner rule are claimed once, oldest account first.
ensureBot().catch((err) => logger.error({ err }, 'making the bot account failed'));
ensureDesk().catch((err) => logger.error({ err }, 'making the «إدارة سمر» account failed'));
ensureRanks().then((n) => n && logger.info({ n }, 'ready-made ranks added'), (err) => logger.error({ err }, 'adding the ready-made ranks failed'));
cleanHiddenInNames().then((n) => n && logger.info({ n }, 'hidden characters taken out of names'), (err) => logger.error({ err }, 'cleaning names failed'));
claimExistingNames().then((n) => n && logger.info({ n }, 'names claimed'), (err) => logger.error({ err }, 'claiming names failed'));

server.listen(env.PORT, () => logger.info(`Samar API on :${env.PORT} — docs at /docs`));

let stopping = false;
async function shutdown(signal) {
  if (stopping) return;
  stopping = true;
  logger.info({ signal }, 'shutting down');
  setTimeout(() => process.exit(1), 15_000).unref();
  closeGames();
  await closeRealtime(); // also stops the HTTP server
  await Promise.allSettled([closePush(), closeJobs()]);
  await mongoose.disconnect();
  redis.disconnect();
  process.exit(0);
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('unhandledRejection', (err) => logger.error({ err }, 'unhandled rejection'));
