import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { v2 as cloudinary } from 'cloudinary';
import { env } from '../../config/env.js';
import { AppError } from '../../config/errors.js';
import { logger } from '../../lib/infra.js';
import { getSettings } from '../settings/settings.js';

const { Schema } = mongoose;

const mediaSchema = new Schema({
  owner: { type: Schema.Types.ObjectId, required: true, index: true },
  purpose: { type: String, required: true },
  kind: { type: String, enum: ['image', 'video', 'audio', 'document', 'animation', 'sealed'], required: true },
  publicId: { type: String, required: true, unique: true },
  resourceType: { type: String, required: true },
  status: { type: String, enum: ['pending', 'ready'], default: 'pending' },
  refs: { type: Number, default: 0 }, // how many places use it; at 0 the cleanup job removes it
  animated: { type: Boolean, default: false },
  name: String, mime: String, url: String, thumbUrl: String,
  bytes: Number, width: Number, height: Number, duration: Number,
}, { timestamps: true, collection: 'media' });
mediaSchema.index({ refs: 1, updatedAt: 1 });
export const Media = mongoose.model('Media', mediaSchema);

export const PURPOSES = { avatar: ['image'], cover: ['image'], chat: ['image', 'video', 'audio', 'document', 'sealed'], support: ['image', 'document'], space: ['image'], story: ['image', 'video'], tweet: ['image', 'video'], catalog: ['image', 'video', 'audio', 'animation'] };

/** Allow-list by MIME type. The final format is read back from Cloudinary, not from the client. */
const FORMATS = {
  image: { 'image/jpeg': ['jpg', 'jpeg'], 'image/png': ['png'], 'image/webp': ['webp'], 'image/gif': ['gif'], 'image/heic': ['heic', 'heif'] },
  video: { 'video/mp4': ['mp4'], 'video/quicktime': ['mov'], 'video/webm': ['webm'] },
  audio: { 'audio/mpeg': ['mp3'], 'audio/mp4': ['m4a', 'mp4'], 'audio/x-m4a': ['m4a', 'mp4'], 'audio/mp3': ['mp3'], 'audio/x-wav': ['wav'], 'audio/wave': ['wav'], 'audio/x-aac': ['aac'], 'audio/aac': ['aac'], 'audio/ogg': ['ogg'], 'audio/wav': ['wav'] },
  animation: { 'application/json': ['json'], 'image/svg+xml': ['svg'] }, // Lottie or SVG, from administrators only
  sealed: { 'application/octet-stream': ['bin'] }, // a photo, video or sound encrypted on the phone; private chats only
  document: {
    'application/pdf': ['pdf'], 'text/plain': ['txt'], 'application/zip': ['zip'],
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document': ['docx'],
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': ['xlsx'],
    'application/vnd.openxmlformats-officedocument.presentationml.presentation': ['pptx'],
  },
};
// Cloudinary stores audio as "video" and arbitrary files as "raw".
const RESOURCE = { image: 'image', video: 'video', audio: 'video', document: 'raw', animation: 'raw', sealed: 'raw' };

/** Thin wrapper so tests can swap the network out. */
export const provider = {
  configured: () => Boolean(env.CLOUDINARY_CLOUD_NAME && env.CLOUDINARY_API_KEY && env.CLOUDINARY_API_SECRET),
  sign: (params) => cloudinary.utils.api_sign_request(params, env.CLOUDINARY_API_SECRET),
  describe: (publicId, resourceType) => cloudinary.api.resource(publicId, { resource_type: resourceType, image_metadata: false, media_metadata: resourceType === 'video' }),
  destroy: (publicId, resourceType) => cloudinary.uploader.destroy(publicId, { resource_type: resourceType, invalidate: true }),
  url: (publicId, options) => cloudinary.url(publicId, { secure: true, ...options }),
};
if (provider.configured()) {
  cloudinary.config({ cloud_name: env.CLOUDINARY_CLOUD_NAME, api_key: env.CLOUDINARY_API_KEY, api_secret: env.CLOUDINARY_API_SECRET });
}

const limitBytes = async (kind) => {
  if (kind === 'animation') return 3 * 1024 * 1024;
  const { uploads } = await getSettings();
  // The server cannot see what an encrypted file is, so it gets the largest of the limits for chats.
  const mb = kind === 'sealed' ? Math.max(uploads.imageMb, uploads.videoMb, uploads.audioMb) : uploads[`${kind}Mb`];
  return mb * 1024 * 1024;
};

export async function signUpload(userId, { purpose, mime, bytes, name }) {
  if (!provider.configured()) throw new AppError('MEDIA_NOT_CONFIGURED');
  const kind = Object.keys(FORMATS).find((k) => FORMATS[k][mime]);
  if (!kind || !PURPOSES[purpose].includes(kind)) throw new AppError('MEDIA_INVALID');
  const maxBytes = await limitBytes(kind);
  if (bytes > maxBytes) throw new AppError('FILE_TOO_LARGE', { maxBytes });

  const formats = FORMATS[kind][mime];
  // Raw files keep their extension in the public id; other types get it from the format.
  const publicId = `samar/${purpose}/${userId}/${crypto.randomBytes(18).toString('base64url')}${RESOURCE[kind] === 'raw' ? `.${formats[0]}` : ''}`;
  const media = await Media.create({ owner: userId, purpose, kind, publicId, resourceType: RESOURCE[kind], mime, name });
  const params = {
    public_id: publicId, overwrite: 'false', timestamp: Math.floor(Date.now() / 1000),
    ...(RESOURCE[kind] !== 'raw' && { allowed_formats: formats.join(',') }),
  };
  return {
    mediaId: media._id,
    uploadUrl: `https://api.cloudinary.com/v1_1/${env.CLOUDINARY_CLOUD_NAME}/${RESOURCE[kind]}/upload`,
    fields: { ...Object.fromEntries(Object.entries(params).map(([k, v]) => [k, String(v)])), api_key: env.CLOUDINARY_API_KEY, signature: provider.sign(params) },
    maxBytes,
  };
}

export async function confirmUpload(userId, mediaId) {
  const media = await Media.findOne({ _id: mediaId, owner: userId });
  if (!media) throw new AppError('NOT_FOUND');
  if (media.status === 'ready') return media;
  let info;
  try {
    info = await provider.describe(media.publicId, media.resourceType);
  } catch (err) {
    logger.warn({ err, mediaId }, 'upload not found at provider');
    throw new AppError('MEDIA_INVALID');
  }
  if (info.bytes > await limitBytes(media.kind)) {
    await provider.destroy(media.publicId, media.resourceType);
    await media.deleteOne();
    throw new AppError('FILE_TOO_LARGE');
  }
  const url = {
    // A moving picture is kept exactly as uploaded: a resized or re-encoded copy can lose its motion or its transparency.
    image: () => ['gif', 'webp'].includes(info.format) ? info.secure_url : provider.url(media.publicId, { transformation: [{ width: 1600, height: 1600, crop: 'limit', quality: 'auto', fetch_format: 'auto' }] }),
    video: () => provider.url(media.publicId, { resource_type: 'video', format: 'mp4', transformation: [{ height: 720, crop: 'limit', quality: 'auto' }] }),
    audio: () => info.secure_url,
    document: () => info.secure_url,
    animation: () => info.secure_url,
    sealed: () => info.secure_url,
  }[media.kind]();
  const thumbUrl = media.kind === 'image' ? provider.url(media.publicId, { transformation: [{ width: 320, height: 320, crop: 'limit', quality: 'auto', fetch_format: 'auto' }] })
    : media.kind === 'video' ? provider.url(media.publicId, { resource_type: 'video', format: 'jpg', transformation: [{ width: 320, crop: 'limit', start_offset: '0' }] }) : null;
  Object.assign(media, { status: 'ready', animated: media.kind === 'image' && (info.pages ?? (info.format === 'gif' ? 2 : 1)) > 1, url, thumbUrl, bytes: info.bytes, width: info.width, height: info.height, duration: info.duration });
  return media.save();
}

/** Marks a ready file of this owner as used. Forwarding reuses a file through retainMedia. */
export async function claimMedia(userId, mediaId, purpose, session) {
  const media = await Media.findOneAndUpdate({ _id: mediaId, owner: userId, purpose, status: 'ready' }, { $inc: { refs: 1 } }, { session, returnDocument: 'after' }).lean();
  if (!media) throw new AppError('MEDIA_INVALID');
  return media;
}
export const retainMedia = (mediaId, session) => Media.updateOne({ _id: mediaId }, { $inc: { refs: 1 } }, { session });
export const releaseMedia = (ids) => Media.updateMany({ _id: { $in: ids }, refs: { $gt: 0 } }, { $inc: { refs: -1 } });

/** Deletes files nobody has used for a day: abandoned uploads and released attachments. */
export async function cleanupMedia(now = new Date()) {
  if (!provider.configured()) return 0;
  const stale = await Media.find({ refs: 0, updatedAt: { $lt: new Date(now - 864e5) } }).limit(200);
  let removed = 0;
  for (const media of stale) {
    try {
      await provider.destroy(media.publicId, media.resourceType);
      removed += (await Media.deleteOne({ _id: media._id, refs: 0 })).deletedCount;
    } catch (err) {
      logger.error({ err, media: media._id }, 'media cleanup failed; will retry');
    }
  }
  return removed;
}
