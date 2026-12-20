import { z } from 'zod';
import { registry } from './http.js';
import { ERRORS } from '../config/errors.js';

const json = (schema, io) => {
  const { $schema, ...rest } = z.toJSONSchema(schema, { target: 'openapi-3.0', io, unrepresentable: 'any' });
  return rest;
};

const errorBody = {
  type: 'object',
  properties: {
    error: {
      type: 'object',
      properties: {
        code: { type: 'string', enum: Object.keys(ERRORS) },
        message: { type: 'string', description: 'Localized by Accept-Language (ar default, en)' },
        details: { type: 'object' },
      },
      required: ['code', 'message'],
    },
  },
};

export function buildOpenapi(serverUrl) {
  const paths = {};
  for (const r of registry) {
    const url = r.fullPath.replace(/:(\w+)/g, '{$1}');
    const parameters = [];
    for (const where of ['params', 'query']) {
      if (!r[where]) continue;
      const s = json(r[where], 'input');
      for (const [name, schema] of Object.entries(s.properties ?? {})) {
        parameters.push({ name, in: where === 'params' ? 'path' : 'query', required: where === 'params' || (s.required ?? []).includes(name), schema });
      }
    }
    const err = (description) => ({ description, content: { 'application/json': { schema: { $ref: '#/components/schemas/Error' } } } });
    const notes = [
      r.description,
      r.permission && `Admin permission: \`${r.permission}\`.`,
      r.limit && `Rate limit: ${r.limit[0]} requests per ${r.limit[1]} seconds.`,
      r.query?.shape?.cursor && 'Cursor pagination: send `nextCursor` from the previous page as `cursor`; `null` means the end.',
    ].filter(Boolean).join('\n\n');
    (paths[url] ??= {})[r.method] = {
      tags: [r.tag],
      summary: r.summary,
      ...(notes && { description: notes }),
      ...(parameters.length && { parameters }),
      ...(r.body && { requestBody: { required: true, content: { 'application/json': { schema: json(r.body, 'input') } } } }),
      security: r.auth === 'public' ? [] : [{ [r.auth === 'admin' ? 'adminToken' : 'userToken']: [] }],
      responses: {
        [r.status]: { description: 'Success', content: { 'application/json': { schema: { type: 'object', properties: { data: json(r.response, 'output') }, required: ['data'] } } } },
        ...((r.body || r.query || r.params) && { 400: err('VALIDATION_ERROR') }),
        ...(r.auth !== 'public' && { 401: err('UNAUTHENTICATED or SESSION_REVOKED'), 403: err('FORBIDDEN, PRIVACY_RESTRICTED or account status') }),
        ...(r.limit && { 429: err('RATE_LIMITED') }),
      },
    };
  }
  return {
    openapi: '3.0.3',
    info: { title: 'Samar API', version: '0.1.0', description: 'Every response is `{ data }` or `{ error: { code, message, details } }`.' },
    servers: [{ url: serverUrl }],
    paths,
    components: {
      schemas: { Error: errorBody },
      securitySchemes: {
        userToken: { type: 'http', scheme: 'bearer', bearerFormat: 'JWT' },
        adminToken: { type: 'http', scheme: 'bearer', bearerFormat: 'JWT' },
      },
    },
  };
}
