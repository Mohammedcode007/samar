import { z } from 'zod';
import { createApi, id } from '../../lib/http.js';
import { PURPOSES, confirmUpload, signUpload } from './media.service.js';

const api = createApi('Media', '/api/v1/media');
export default api;

export const MediaDto = z.object({
  id: z.string(), kind: z.enum(['image', 'video', 'audio', 'document', 'animation', 'sealed']), url: z.string(), thumbUrl: z.string().nullable(),
  name: z.string().nullable(), mime: z.string().nullable(), bytes: z.number().nullable(),
  width: z.number().nullable(), height: z.number().nullable(), duration: z.number().nullable(),
});
export const toMedia = (m) => ({
  id: m._id, kind: m.kind, url: m.url, thumbUrl: m.thumbUrl ?? null, name: m.name ?? null, mime: m.mime ?? null,
  bytes: m.bytes ?? null, width: m.width ?? null, height: m.height ?? null, duration: m.duration ?? null,
});

api.route({
  method: 'post', path: '/sign', summary: 'Authorize one direct upload to Cloudinary', limit: [60, 600],
  description: 'Send `fields` plus `file` as multipart form data to `uploadUrl`, then call confirm. API secrets never leave the server.',
  body: z.object({ purpose: z.enum(Object.keys(PURPOSES).filter((p) => p !== 'catalog')), mime: z.string().max(120), bytes: z.number().int().positive(), name: z.string().trim().max(200).default('') }),
  response: z.object({ mediaId: z.string(), uploadUrl: z.string(), fields: z.record(z.string(), z.string()), maxBytes: z.number() }),
  handler: ({ user, body }) => signUpload(user._id, body),
});

api.route({
  method: 'post', path: '/:id/confirm', summary: 'Verify the uploaded file with Cloudinary and make it usable',
  params: z.object({ id }), response: MediaDto,
  handler: async ({ user, params }) => toMedia(await confirmUpload(user._id, params.id)),
});
