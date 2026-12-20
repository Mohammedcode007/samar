// npm run openapi  →  writes openapi.json without starting the server
import { writeFileSync } from 'node:fs';
import { env } from '../config/env.js';
import { redis } from '../lib/infra.js';
import '../app.js';
import { buildOpenapi } from '../lib/openapi.js';

const spec = buildOpenapi(env.APP_BASE_URL);
writeFileSync('openapi.json', `${JSON.stringify(spec, null, 2)}\n`);
console.log(`openapi.json: ${Object.values(spec.paths).reduce((n, p) => n + Object.keys(p).length, 0)} endpoints`);
redis.disconnect();
