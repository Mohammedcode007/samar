import { AppError } from '../../config/errors.js';
import { Media } from '../media/media.service.js';
import { Catalog } from '../catalog/catalog.js';
import { ownedPacks } from '../economy/store.js';

/** Rules about what is inside a message; the same in private chats, rooms and groups. */
export async function assertMediaKind(user, mediaId, type) {
  const file = await Media.findOne({ _id: mediaId, owner: user }).lean();
  if (file?.kind !== (type === 'voice' ? 'audio' : type)) throw new AppError('MEDIA_INVALID'); // `sealed` needs an encrypted file
}

/** The phone sends only a position in a pack; the server decides whether it may be used. */
export async function stickerValue(user, { packId, index }) {
  const pack = await Catalog['sticker-packs'].findOne({ _id: packId, active: true }).lean();
  if (!pack || (!pack.free && !(await ownedPacks(user)).some((p) => p.equals(packId)))) throw new AppError('NOT_OWNED');
  if (!pack.stickers[index]) throw new AppError('NOT_FOUND');
  return pack.stickers[index];
}

export { hasLink } from '../../lib/names.js';
