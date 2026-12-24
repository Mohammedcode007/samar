import { AppError } from '../../config/errors.js';
import { Media } from '../media/media.service.js';
import { Catalog } from '../catalog/catalog.js';
import { ownedPacks } from '../economy/store.js';

/** Rules about what is inside a message; the same in private chats, rooms and groups. */
/** The team's switches: which heavy kinds may be sent in private chats, rooms or groups. */
export const SEND_GROUP = { image: 'images', video: 'video', voice: 'voice', audio: 'voice', document: 'files' };
export async function assertSendOn(place, type) {
  const group = SEND_GROUP[type];
  if (!group) return;
  const { getSettings } = await import('../settings/settings.js');
  const { send } = await getSettings();
  if (send[`${place}${group[0].toUpperCase()}${group.slice(1)}`] === false) throw new AppError('SEND_OFF', { place, kind: group });
}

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
