import { AppError } from '../../config/errors.js';
import { rooms } from '../spaces/rooms.js';
import { groups } from '../spaces/groups.js';
import { Story } from '../stories/stories.js';
import { Tweet, TweetComment } from '../tweets/tweets.js';
import { reportTargets } from './reports.js';

const found = (doc) => { if (!doc) throw new AppError('NOT_FOUND'); return doc; };
for (const s of [rooms, groups]) {
  reportTargets[s.kind] = async (user, id) => { const { space } = await s.enter(user._id, id, { read: true }); return { owner: space.owner, snapshot: { text: `${space.name}\n${space.description}`, name: space.name } }; };
  reportTargets[`${s.kind}_message`] = async (user, id) => { const m = found(await s.Msg.findOne({ _id: id, deletedAt: null }).lean()); const { space } = await s.enter(user._id, m.space, { read: true }); return { owner: m.sender, snapshot: { type: m.type, text: m.text, media: m.media, name: space.name, sentAt: m.createdAt } }; };
}
reportTargets.story = async (_user, id) => { const s = found(await Story.findOne({ _id: id, removed: false }).lean()); return { owner: s.user, snapshot: { type: s.type, text: s.text, media: s.media, link: s.link } }; };
reportTargets.tweet = async (_user, id) => { const t = found(await Tweet.findOne({ _id: id, removed: false }).lean()); return { owner: t.user, snapshot: { text: t.text, media: t.media, link: t.link } }; };
reportTargets.comment = async (_user, id) => { const c = found(await TweetComment.findOne({ _id: id, removed: false }).lean()); return { owner: c.user, snapshot: { text: c.text } }; };
