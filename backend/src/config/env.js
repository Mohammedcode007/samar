import { z } from 'zod';

const optional = z.string().trim().optional().transform((v) => v || undefined);
const secret = z.string().min(32, 'must be at least 32 characters');

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'staging', 'production']).default('development'),
  PORT: z.coerce.number().int().default(4000),
  LOG_LEVEL: z.string().default('info'),
  TRUST_PROXY: z.coerce.number().int().min(0).default(0),
  MONGODB_URI: z.string().min(1),
  REDIS_URL: z.string().min(1),
  JWT_ACCESS_SECRET: secret,
  JWT_REFRESH_SECRET: secret,
  JWT_ADMIN_SECRET: secret,
  APP_BASE_URL: z.string().default('http://localhost:4000'),
  WEB_DOMAIN: optional, // the website's own address, such as www.example.com; without it the site lives at /site
  ADMIN_BASE_URL: z.string().default('http://localhost:3000'),
  CORS_ORIGINS: z.string().default('').transform((v) => v.split(',').map((s) => s.trim()).filter(Boolean)),
  CLOUDINARY_CLOUD_NAME: optional,
  CLOUDINARY_API_KEY: optional,
  CLOUDINARY_API_SECRET: optional,
  FIREBASE_SERVICE_ACCOUNT: optional,
  LIVEKIT_URL: optional,
  LIVEKIT_API_KEY: optional,
  LIVEKIT_API_SECRET: optional,
  YOUTUBE_API_KEY: optional, // YouTube Data API v3, for "شغل …" in rooms; songs play in YouTube's own player
  GOOGLE_PLAY_PACKAGE: optional,
  GOOGLE_PLAY_SERVICE_ACCOUNT: optional,
  APPLE_BUNDLE_ID: optional,
  APPLE_APP_ID: optional,
  APPLE_ROOT_CERTS_DIR: optional,
  APPLE_ENVIRONMENT: z.enum(['Sandbox', 'Production']).default('Production'),
  WEB_PAYMENT_SECRET: optional,
  WEB_CHECKOUT_URL: optional,
  TRANSLATE_URL: optional,
  TRANSLATE_API_KEY: optional,
  TRANSLATE_LANGUAGES: z.string().default('ar,en'),
}).refine(
  (e) => new Set([e.JWT_ACCESS_SECRET, e.JWT_REFRESH_SECRET, e.JWT_ADMIN_SECRET]).size === 3,
  { message: 'JWT secrets must all be different', path: ['JWT_ACCESS_SECRET'] },
);

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  console.error(`Invalid environment configuration:\n${z.prettifyError(parsed.error)}`);
  process.exit(1);
}

export const env = parsed.data;
export const isTest = env.NODE_ENV === 'test';
