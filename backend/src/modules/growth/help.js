import { z } from 'zod';
import { createApi } from '../../lib/http.js';
import { redis, sameId } from '../../lib/infra.js';
import { foldText } from '../../lib/names.js';
import { Admin } from '../auth/auth.models.js';
import { Catalog, Item, view } from '../catalog/catalog.js';
import { afterMessage, answerAs } from '../chats/chat.service.js';
import { UserCard, cardMap } from '../users/users.dto.js';

/** Write "help" to the customer service account and it explains the app and its games at once. */
const ASK = new Set(['help', 'مساعده', 'المساعده', 'ساعدني', 'شرح', 'الشرح', 'menu', 'قائمه', 'القائمه', '?', '؟', 'هلب'].map(foldText));
const digits = (v) => v.replace(/[٠-٩]/g, (d) => '٠١٢٣٤٥٦٧٨٩'.indexOf(d));
const topics = () => Catalog['help-topics'].find({ active: true, archived: false }).sort({ section: 1, order: 1, _id: 1 }).lean();
const SAY = {
  ar: { hello: 'أهلًا بك في سمر ☾\nاكتب رقم الموضوع أو اسمه ليصلك شرحه:', app: 'البرنامج', games: 'الألعاب', foot: 'اكتب help في أي وقت لتظهر هذه القائمة. ولو عندك مشكلة اكتبها هنا وسيرد عليك أحد أفراد الفريق.' },
  en: { hello: 'Welcome to Samar ☾\nSend the number or the name of a topic to read about it:', app: 'The app', games: 'The games', foot: 'Write help at any time to see this list. If you have a problem, write it here and someone from the team will answer.' },
};
const nameOf = (t, lang) => (lang === 'en' ? t.nameEn : t.nameAr);
function menu(list, lang) {
  const say = SAY[lang];
  const part = (s) => { const rows = list.map((t, i) => [t, i + 1]).filter(([t]) => t.section === s).map(([t, i]) => `${i}. ${t.icon ? `${t.icon} ` : ''}${nameOf(t, lang)}`); return rows.length ? `\n\n${say[s]}\n${rows.join('\n')}` : ''; };
  return `${say.hello}${part('app')}${part('games')}\n\n${say.foot}`;
}
/** The answer to a message, or null when it does not ask for help. `open`: the list was shown a moment ago. */
export async function helpFor(text, lang, open = false) {
  const said = digits(foldText(text ?? ''));
  if (!said || said.length > 60) return null;
  if (ASK.has(said)) return { text: menu(await topics(), lang), menu: true };
  const word = said.replace(/^(help|شرح|مساعده|هلب)\s+/, '');
  const asked = word !== said;
  if (!open && !asked && said.length > 40) return null;
  const list = await topics();
  const same = (t) => [t.key, t.nameAr, t.nameEn, ...(t.keywords ?? [])].some((k) => foldText(k) === word);
  const found = (open || asked) && /^\d{1,2}$/.test(word) ? list[Number(word) - 1] : open || asked ? list.find(same) : null;
  if (!found) return asked ? { text: menu(list, lang), menu: true } : null;
  return { text: `${found.icon ? `${found.icon} ` : ''}${nameOf(found, lang)}\n\n${lang === 'en' ? found.textEn : found.textAr}`, menu: true };
}
let agents = { at: 0, ids: [] };
export const forgetAgents = () => { agents.at = 0; };
async function merchants() {
  if (Date.now() - agents.at > 10_000) agents = { at: Date.now(), ids: await Admin.find({ role: 'support', active: true, user: { $ne: null } }).sort({ _id: 1 }).distinct('user') };
  return agents.ids;
}
afterMessage.push(async ({ user, peerId, conv, message }) => {
  if (message.type !== 'text' || !(await merchants()).some((m) => sameId(m, peerId))) return;
  const key = `help:${conv._id}`;
  // The language of the question itself: Arabic letters get Arabic. A bare number keeps the language of the
  // list that was shown; "help" in Latin letters follows the language of the app.
  const open = await redis.get(key);
  const lang = /[\u0600-\u06FF]/.test(message.text) ? 'ar' : /^[\s\d٠-٩.]+$/.test(message.text) && open ? open : user.lang === 'en' ? 'en' : 'ar';
  const answer = await helpFor(message.text, lang, Boolean(open));
  if (!answer) return;
  if (answer.menu) await redis.set(key, lang, 'EX', 3600);
  await answerAs(peerId, conv, answer.text, `help-${message._id}`);
});

const api = createApi('Help', '/api/v1/help');
export default api;
api.route({
  method: 'get', path: '/', summary: 'Everything the help account explains, and that account', response: z.object({ topics: z.array(Item), account: UserCard.nullable() }),
  handler: async ({ user }) => { const [first] = await merchants(); return { topics: (await topics()).map(view), account: first ? (await cardMap(user._id, [first])).get(String(first)) ?? null : null }; },
});
