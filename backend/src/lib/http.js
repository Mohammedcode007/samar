import { Router } from 'express';
import { z } from 'zod';
import { AppError, langOf } from '../config/errors.js';
import { isTest } from '../config/env.js';
import { rateLimit } from './rateLimit.js';
import { assertMay, featureOf } from '../modules/auth/limits.js';
import { requireUser, requireAdmin, staffOf } from '../modules/auth/guards.js';

export const id = z.string().regex(/^[a-f0-9]{24}$/i, 'invalid id');
export const ok = z.object({ ok: z.literal(true) });
export const OK = { ok: true };
export const page = (item) => z.object({ items: z.array(item), nextCursor: z.string().nullable() });
export const pageQuery = (max = 50) => z.object({
  cursor: z.string().max(200).optional(),
  limit: z.coerce.number().int().min(1).max(max).default(Math.min(20, max)),
});

/** Every declared route; the OpenAPI document is generated from this list, so it cannot drift. */
export const registry = [];

/**
 * Declares one endpoint: validation, authentication, permission, rate limit and documentation together.
 * The handler receives validated input and returns the payload for `data`.
 */
export function createApi(tag, base) {
  const router = Router({ mergeParams: true });
  const calls = [];
  const route = (def) => {
    const { method, path, auth = 'user', permission, limit, status = 200, response, handler } = def;
    if (!response) throw new Error(`${method} ${base}${path} has no response schema`);
    registry.push({ tag, ...def, auth, status, fullPath: `${base}${path}`.replace(/\/$/, '') });

    /** The same steps whether the call came over HTTP or over the socket. */
    const feature = featureOf(method, `${base}${path}`.replace(/\/$/, ''));
    const run = async (ctx, input) => {
      if (feature && ctx.user) assertMay(ctx.user, feature);
      if (limit) {
        const who = ctx.user?._id ?? ctx.admin?._id ?? ctx.ip;
        await rateLimit(`${method}:${base}${path}:${who}`, limit[0], limit[1]);
      }
      for (const part of ['params', 'query', 'body']) {
        if (!def[part]) continue;
        const parsed = def[part].safeParse(input[part] ?? {});
        if (!parsed.success) throw new AppError('VALIDATION_ERROR', { in: part, issues: parsed.error.issues.map((i) => ({ path: i.path.join('.'), message: i.message })) });
        ctx[part] = parsed.data;
      }
      const data = await handler(ctx);
      // Under test, prove that what we send matches what we document.
      if (isTest) response.parse(JSON.parse(JSON.stringify(data)));
      return data;
    };
    router[method](path, async (req, res) => {
      const ctx = { ip: req.ip, lang: langOf(req.get('accept-language')) };
      if (auth === 'user') Object.assign(ctx, await requireUser(req));
      if (auth === 'admin') Object.assign(ctx, await requireAdmin(req, permission));
      res.status(status).json({ data: await run(ctx, req) });
    });
    const names = [];
    const pattern = new RegExp(`^${(base + path).replace(/\/$/, '').replace(/:(\w+)/g, (_, n) => { names.push(n); return '([^/]+)'; })}$`);
    calls.push({ method, auth, permission, pattern, names, run });
  };
  return { router, route, base, calls };
}

let socketCalls = [];
/** The app's routers in their order, so both doors always reach the same handler. */
export const openToSocket = (apis) => { socketCalls = apis.flatMap((a) => a.calls); };

/**
 * One endpoint, called over the open socket. `ctx` holds the user and session that the socket already proved.
 * Signing in stays on HTTP, because a socket exists only after it.
 */
export async function callOverSocket(ctx, { method, path, query, body }) {
  const full = `/api/v1${path}`.replace(/\/$/, '');
  for (const c of socketCalls) {
    const found = c.method === method && c.pattern.exec(full);
    if (!found) continue;
    if (c.auth === 'admin') Object.assign(ctx, await staffOf(ctx.user, ctx.session, c.permission));
    else if (c.auth === 'public' && path.startsWith('/auth')) break;
    let params;
    try {
      params = Object.fromEntries(c.names.map((n, i) => [n, decodeURIComponent(found[i + 1])]));
    } catch {
      throw new AppError('VALIDATION_ERROR');
    }
    return c.run(ctx, { params, query, body });
  }
  throw new AppError('NOT_FOUND');
}

/** Keyset pagination on (field desc, _id desc). Cursor is opaque to clients. */
export function cursorFilter(cursor, field) {
  if (!cursor) return {};
  try {
    const [value, lastId] = JSON.parse(Buffer.from(cursor, 'base64url').toString());
    const parsedId = id.parse(lastId);
    if (field === '_id') return { _id: { $lt: parsedId } };
    const at = new Date(z.iso.datetime().parse(value));
    return { $or: [{ [field]: { $lt: at } }, { [field]: at, _id: { $lt: parsedId } }] };
  } catch {
    throw new AppError('VALIDATION_ERROR', { in: 'query', issues: [{ path: 'cursor', message: 'invalid cursor' }] });
  }
}

/** Query with limit+1, then pass the rows here. */
export function paginate(rows, limit, field) {
  const items = rows.slice(0, limit);
  const last = items.at(-1);
  const nextCursor = rows.length > limit
    ? Buffer.from(JSON.stringify([field === '_id' ? null : last[field], last._id])).toString('base64url')
    : null;
  return { items, nextCursor };
}

export function errorHandler(logger) {
  return (err, req, res, _next) => {
    let error = err;
    if (!(error instanceof AppError)) {
      if (err.type === 'entity.parse.failed') error = new AppError('VALIDATION_ERROR');
      else if (err.type === 'entity.too.large') error = new AppError('FILE_TOO_LARGE');
      else {
        logger.error({ err, path: req.path }, 'unhandled error');
        if (isTest) console.error(err);
        error = new AppError('INTERNAL_ERROR');
      }
    }
    if (error.details?.retryAfter) res.set('Retry-After', String(error.details.retryAfter));
    res.status(error.status).json(error.toBody(langOf(req.get('accept-language'))));
  };
}
