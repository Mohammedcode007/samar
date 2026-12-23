import { createReadStream } from 'node:fs';
import { stat } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Router } from 'express';
import mongoose from 'mongoose';
import { z } from 'zod';
import { env } from '../../config/env.js';
import { createApi } from '../../lib/http.js';
import { getSettings } from '../settings/settings.js';
import { audit } from '../admin/admin.service.js';
import { LEGAL, PAGES } from './legal.js';

/**
 * Samar's public website: a front page with the download button, and the policy pages Google Play asks for
 * (privacy, terms, child safety, account deletion). Everything written on it is changed from the dashboard.
 * It is served under /site of the backend, and on its own address (WEB_DOMAIN) as the root.
 */
const here = path.dirname(fileURLToPath(import.meta.url));
const APK = path.resolve(here, '../../../downloads/samar.apk');
const ASSETS = path.join(here, 'assets');

const line = z.string().trim().max(300).default('');
const long = z.string().max(40000).default('');
const Feature = z.object({ icon: z.string().trim().max(16).default('✨'), titleAr: line, titleEn: line, bodyAr: line, bodyEn: line });
const Ask = z.object({ qAr: line, qEn: line, aAr: z.string().trim().max(1500).default(''), aEn: z.string().trim().max(1500).default('') });
export const SiteContent = z.object({
  owner: line.describe('who runs the app, as written in the policies'),
  email: z.string().trim().max(200).default(''),
  titleAr: line, titleEn: line, taglineAr: line, taglineEn: line,
  aboutAr: z.string().trim().max(3000).default(''), aboutEn: z.string().trim().max(3000).default(''),
  features: z.array(Feature).max(12).default([]),
  screenshots: z.array(z.string().trim().url().max(500)).max(8).default([]),
  faq: z.array(Ask).max(20).default([]),
  showApk: z.boolean().default(true), // the button that downloads the APK from this server
  playUrl: z.string().trim().max(500).default(''), // Google Play, once the app is there
  iosUrl: z.string().trim().max(500).default(''),
  privacyAr: long, privacyEn: long, termsAr: long, termsEn: long, safetyAr: long, safetyEn: long, deletionAr: long, deletionEn: long,
  updatedAt: z.string().default(''),
});

const siteSchema = new mongoose.Schema({ key: { type: String, unique: true }, content: { type: mongoose.Schema.Types.Mixed, default: {} } }, { timestamps: true, collection: 'site_content' });
const Site = mongoose.model('SiteContent', siteSchema);

const FEATURES = [
  { icon: '🎙️', titleAr: 'غرف صوتية', titleEn: 'Voice rooms', bodyAr: 'غرف عامة للكلام والسهر مع ناس من كل مكان، بالصوت والكتابة.', bodyEn: 'Public rooms to talk and hang out with people from everywhere, by voice and text.' },
  { icon: '📹', titleAr: 'مكالمات صوت وفيديو', titleEn: 'Voice and video calls', bodyAr: 'كلّم أصحابك صوت وصورة مجانًا، ومن غير تسجيل.', bodyEn: 'Call your friends with voice and video for free, never recorded.' },
  { icon: '🎁', titleAr: 'هدايا متحركة', titleEn: 'Moving gifts', bodyAr: 'أسود ونسور وعربيات بتعدي على الشاشة بالصوت والحركة.', bodyEn: 'Lions, eagles and cars that cross the screen with sound and motion.' },
  { icon: '🎲', titleAr: 'ألعاب جماعية', titleEn: 'Group games', bodyAr: 'بلياردو ولودو ودومينو وأسئلة وغيرهم، جوه الغرفة مع الكل.', bodyEn: 'Pool, ludo, dominoes, quizzes and more, inside the room with everyone.' },
  { icon: '👨‍👩‍👧', titleAr: 'عائلات ومجموعات', titleEn: 'Families and groups', bodyAr: 'اعمل عيلتك ومجموعاتك الخاصة واجمع النقاط مع بعض.', bodyEn: 'Make your family and private groups, and earn points together.' },
  { icon: '✨', titleAr: 'شكلك على مزاجك', titleEn: 'Your own look', bodyAr: 'إطارات وأسماء ملونة وحيوانات جنب اسمك من المتجر.', bodyEn: 'Frames, colored names and pets beside your name from the store.' },
];
const FAQ = [
  { qAr: 'التطبيق مجاني؟', qEn: 'Is the app free?', aAr: 'أيوه، التطبيق والمكالمات مجانية. فيه متجر اختياري للهدايا والشكل.', aEn: 'Yes, the app and the calls are free. There is an optional store for gifts and looks.' },
  { qAr: 'المكالمات بتتسجل؟', qEn: 'Are calls recorded?', aAr: 'لأ، المكالمات والصوت في الغرف مش بيتسجلوا ولا بيتحفظوا.', aEn: 'No. Calls and live voice in rooms are never recorded or stored.' },
  { qAr: 'إزاي أحذف حسابي؟', qEn: 'How do I delete my account?', aAr: 'من التطبيق: أنا ← الأمان ← حذف الحساب، أو من صفحة حذف الحساب هنا.', aEn: 'In the app: Me → Security → Delete account, or from the account deletion page here.' },
];

/** The content as saved, with the first texts where nothing was written yet. */
export async function siteContent() {
  const saved = (await Site.findOne({ key: 'main' }).lean())?.content ?? {};
  const c = SiteContent.parse(saved);
  const { app } = await getSettings();
  return {
    ...c,
    titleAr: c.titleAr || app.nameAr, titleEn: c.titleEn || app.nameEn,
    taglineAr: c.taglineAr || 'غرف وصوت ومكالمات وهدايا… كل سهرتك في مكان واحد', taglineEn: c.taglineEn || 'Rooms, voice, calls and gifts… your whole evening in one place',
    aboutAr: c.aboutAr || 'سمر تطبيق تعارف ودردشة عربي: غرف عامة بالصوت، ومجموعات خاصة، ومكالمات صوت وفيديو مجانية، وألعاب وهدايا متحركة.',
    aboutEn: c.aboutEn || 'Samar is an Arabic social and chat app: public voice rooms, private groups, free voice and video calls, games and moving gifts.',
    features: c.features.length ? c.features : FEATURES,
    faq: c.faq.length ? c.faq : FAQ,
    owner: c.owner || app.nameEn, email: c.email || '',
  };
}

// ---------- Pages ----------
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);
const safeUrl = (u) => (/^https?:\/\//i.test(u) ? u : '');
const SAY = {
  ar: { dir: 'rtl', other: 'English', otherLang: 'en', download: 'تحميل لأندرويد', play: 'Google Play', ios: 'App Store', soon: 'التحميل قريبًا', features: 'إيه اللي في سمر', shots: 'من جوه التطبيق', faq: 'أسئلة بتتكرر', privacy: 'سياسة الخصوصية', terms: 'شروط الاستخدام', safety: 'معايير سلامة الأطفال', deletion: 'حذف الحساب', contact: 'تواصل معنا', home: 'الرئيسية', apkNote: 'ملف APK من موقعنا مباشرة. لو الموبايل سأل، اسمح بالتثبيت من المصدر ده.' },
  en: { dir: 'ltr', other: 'العربية', otherLang: 'ar', download: 'Download for Android', play: 'Google Play', ios: 'App Store', soon: 'Download coming soon', features: 'What is in Samar', shots: 'Inside the app', faq: 'Questions', privacy: 'Privacy policy', terms: 'Terms of use', safety: 'Child safety standards', deletion: 'Delete your account', contact: 'Contact us', home: 'Home', apkNote: 'An APK file straight from our site. If your phone asks, allow installing from this source.' },
};
const TITLES = { privacy: 'privacy', terms: 'terms', safety: 'safety', deletion: 'deletion' };

/** "## " headings, "- " points, "1. " steps, **bold**, and paragraphs. Everything else is plain text. */
export function markup(text) {
  const inline = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>');
  const out = []; let list = null;
  const close = () => { if (list) { out.push(`</${list}>`); list = null; } };
  for (const raw of String(text).replace(/\r/g, '').split('\n')) {
    const l = raw.trim();
    if (!l) { close(); continue; }
    let m;
    if ((m = l.match(/^(#{2,3})\s+(.*)$/))) { close(); out.push(`<h${m[1].length}>${inline(m[2])}</h${m[1].length}>`); continue; }
    if ((m = l.match(/^[-•]\s+(.*)$/))) { if (list !== 'ul') { close(); out.push('<ul>'); list = 'ul'; } out.push(`<li>${inline(m[1])}</li>`); continue; }
    if ((m = l.match(/^\d+[.)]\s+(.*)$/))) { if (list !== 'ol') { close(); out.push('<ol>'); list = 'ol'; } out.push(`<li>${inline(m[1])}</li>`); continue; }
    close(); out.push(`<p>${inline(l)}</p>`);
  }
  close();
  return out.join('\n');
}

const CSS = `:root{--bg:#0c101c;--panel:#151b2c;--raised:#1f2740;--line:#2c3552;--ink:#f3ead8;--dim:#aeb4c6;--gold:#e6c274;--gold2:#b8862e}
*{box-sizing:border-box}html{scroll-behavior:smooth}body{margin:0;background:var(--bg);color:var(--ink);font:17px/1.75 system-ui,-apple-system,"Segoe UI",Tahoma,"Noto Sans Arabic",sans-serif}
a{color:var(--gold)}.wrap{width:min(1080px,calc(100% - 2.4rem));margin:auto}
header{position:sticky;top:0;z-index:5;backdrop-filter:blur(12px);background:#0c101cd9;border-bottom:1px solid var(--line)}
header .wrap{display:flex;align-items:center;gap:1rem;height:64px}.brand{display:flex;align-items:center;gap:.6rem;font-weight:800;font-size:1.15rem;color:var(--ink);text-decoration:none}
.brand img{width:36px;height:36px;border-radius:10px}header nav{margin-inline-start:auto;display:flex;gap:1.1rem;align-items:center}header nav a{color:var(--dim);text-decoration:none;font-size:.95rem}header nav a:hover{color:var(--ink)}
.hero{position:relative;overflow:hidden;padding:5.5rem 0 4.5rem;text-align:center;background:radial-gradient(60rem 30rem at 50% -10%,#2b3a67 0,transparent 70%)}
.hero:before{content:"";position:absolute;inset:0;background:radial-gradient(2px 2px at 20% 30%,#fff7 50%,transparent 51%),radial-gradient(1.5px 1.5px at 70% 20%,#fff6 50%,transparent 51%),radial-gradient(2px 2px at 85% 60%,#e6c27488 50%,transparent 51%),radial-gradient(1.5px 1.5px at 35% 75%,#fff5 50%,transparent 51%);animation:twinkle 6s ease-in-out infinite alternate;pointer-events:none}
@keyframes twinkle{from{opacity:.4}to{opacity:1}}@media (prefers-reduced-motion:reduce){.hero:before{animation:none}.float{animation:none!important}}
.hero .icon{width:112px;height:112px;border-radius:28px;box-shadow:0 18px 60px #e6c27444,0 0 0 1px #ffffff22;animation:float 5s ease-in-out infinite}
@keyframes float{50%{transform:translateY(-8px)}}h1{font-size:clamp(2.2rem,6vw,3.6rem);line-height:1.2;margin:1.4rem 0 .6rem;background:linear-gradient(90deg,#fff1cf,#e6c274,#fff1cf);-webkit-background-clip:text;background-clip:text;color:transparent}
.tagline{font-size:clamp(1.05rem,2.6vw,1.3rem);color:var(--dim);max-width:40rem;margin:0 auto 2rem}
.buttons{display:flex;flex-wrap:wrap;gap:.8rem;justify-content:center}.btn{display:inline-flex;align-items:center;gap:.55rem;padding:.95rem 1.6rem;border-radius:16px;font-weight:800;text-decoration:none;font-size:1.05rem}
.btn.main{background:linear-gradient(135deg,#f3d58f,#c8923a);color:#1d1a10;box-shadow:0 10px 30px #e6c27455}.btn.main:hover{transform:translateY(-2px)}.btn.alt{background:var(--raised);color:var(--ink);border:1px solid var(--line)}.btn.off{background:var(--raised);color:var(--dim)}
.note{color:var(--dim);font-size:.85rem;margin-top:1rem}section{padding:4rem 0}h2{font-size:1.8rem;text-align:center;margin:0 0 2rem}
.about{max-width:46rem;margin:0 auto;text-align:center;color:var(--dim);font-size:1.1rem}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(250px,1fr));gap:1rem}.card{background:var(--panel);border:1px solid var(--line);border-radius:22px;padding:1.5rem;transition:transform .2s,border-color .2s}
.card:hover{transform:translateY(-4px);border-color:#e6c27466}.card .em{font-size:2.2rem}.card h3{margin:.5rem 0 .3rem}.card p{margin:0;color:var(--dim)}
.shots{display:flex;gap:1rem;overflow-x:auto;padding-bottom:1rem;scroll-snap-type:x mandatory}.shots img{height:460px;border-radius:22px;border:1px solid var(--line);scroll-snap-align:center}
details{background:var(--panel);border:1px solid var(--line);border-radius:16px;padding:1rem 1.2rem;margin:.6rem auto;max-width:46rem}summary{cursor:pointer;font-weight:700}details p{color:var(--dim);margin:.6rem 0 0}
.doc{max-width:48rem;margin:3rem auto;background:var(--panel);border:1px solid var(--line);border-radius:24px;padding:2rem clamp(1.2rem,4vw,3rem)}.doc h1{font-size:2rem;margin-top:0}.doc h2{text-align:start;font-size:1.3rem;margin:2rem 0 .6rem;color:var(--gold)}.doc h3{font-size:1.1rem}.doc p,.doc li{color:#d9d4c8}
footer{border-top:1px solid var(--line);padding:2.5rem 0;color:var(--dim);font-size:.92rem}footer .wrap{display:flex;flex-wrap:wrap;gap:1rem 1.6rem;align-items:center}footer a{color:var(--dim)}footer .copy{margin-inline-start:auto}
@media (max-width:640px){header nav a.hide{display:none}.shots img{height:360px}}`;

function layout({ lang, base, page = '/', title, description, body, content }) {
  const s = SAY[lang];
  const link = (p) => `${base}${p}${lang === 'en' ? '?lang=en' : ''}`;
  const other = `${base}${page}?lang=${s.otherLang}`; // the same page in the other language
  return `<!doctype html><html lang="${lang}" dir="${s.dir}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><meta name="description" content="${esc(description)}"><meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(description)}"><meta property="og:image" content="${base}/icon.png">
<link rel="icon" href="${base}/favicon.png"><meta name="theme-color" content="#0c101c"><style>${CSS}</style></head><body>
<header><div class="wrap"><a class="brand" href="${link('/')}"><img src="${base}/icon.png" alt="">${esc(lang === 'en' ? content.titleEn : content.titleAr)}</a>
<nav><a class="hide" href="${link('/privacy')}">${s.privacy}</a><a class="hide" href="${link('/terms')}">${s.terms}</a><a href="${other}" hreflang="${s.otherLang}">${s.other}</a></nav></div></header>
${body}
<footer><div class="wrap"><a href="${link('/privacy')}">${s.privacy}</a><a href="${link('/terms')}">${s.terms}</a><a href="${link('/child-safety')}">${s.safety}</a><a href="${link('/delete-account')}">${s.deletion}</a>${content.email ? `<a href="mailto:${esc(content.email)}">${s.contact}</a>` : ''}<span class="copy">© ${new Date().getFullYear()} ${esc(content.owner)}</span></div></footer>
</body></html>`;
}

function downloads(lang, base, c, hasApk) {
  const s = SAY[lang];
  const list = [
    c.showApk && hasApk && `<a class="btn main" href="${base}/download">⬇ ${s.download}</a>`,
    safeUrl(c.playUrl) && `<a class="btn ${c.showApk && hasApk ? 'alt' : 'main'}" href="${esc(c.playUrl)}" rel="noopener">▶ ${s.play}</a>`,
    safeUrl(c.iosUrl) && `<a class="btn alt" href="${esc(c.iosUrl)}" rel="noopener"> ${s.ios}</a>`,
  ].filter(Boolean);
  return list.length ? `<div class="buttons">${list.join('')}</div>${c.showApk && hasApk ? `<p class="note">${s.apkNote}</p>` : ''}` : `<div class="buttons"><span class="btn off">${s.soon}</span></div>`;
}

function home(lang, base, c, hasApk) {
  const s = SAY[lang]; const en = lang === 'en';
  const pick = (o, k) => o[`${k}${en ? 'En' : 'Ar'}`] || o[`${k}${en ? 'Ar' : 'En'}`];
  const body = `<main><div class="hero"><div class="wrap"><img class="icon float" src="${base}/icon.png" alt="" width="112" height="112">
<h1>${esc(pick(c, 'title'))}</h1><p class="tagline">${esc(pick(c, 'tagline'))}</p>${downloads(lang, base, c, hasApk)}</div></div>
<section><div class="wrap"><p class="about">${esc(pick(c, 'about'))}</p></div></section>
<section><div class="wrap"><h2>${s.features}</h2><div class="grid">${c.features.map((f) => `<div class="card"><div class="em">${esc(f.icon)}</div><h3>${esc(pick(f, 'title'))}</h3><p>${esc(pick(f, 'body'))}</p></div>`).join('')}</div></div></section>
${c.screenshots.length ? `<section><div class="wrap"><h2>${s.shots}</h2><div class="shots">${c.screenshots.map((u) => `<img src="${esc(safeUrl(u))}" alt="" loading="lazy">`).join('')}</div></div></section>` : ''}
<section><div class="wrap"><h2>${s.faq}</h2>${c.faq.map((q) => `<details><summary>${esc(pick(q, 'q'))}</summary><p>${esc(pick(q, 'a'))}</p></details>`).join('')}</div></section>
<section><div class="wrap" style="text-align:center">${downloads(lang, base, c, hasApk)}</div></section></main>`;
  return layout({ lang, base, title: `${pick(c, 'title')} — ${pick(c, 'tagline')}`, description: pick(c, 'about'), body, content: c });
}

/** The text of one policy page as shown: the team's own text, or the first one, with the names filled in. */
export function policyText(c, which, lang, site) {
  const key = `${which}${lang === 'en' ? 'En' : 'Ar'}`;
  const date = (c.updatedAt ? new Date(c.updatedAt) : new Date('2026-12-23')).toLocaleDateString(lang === 'en' ? 'en-GB' : 'ar-EG', { year: 'numeric', month: 'long', day: 'numeric' });
  return (c[key] || LEGAL[which][lang]).replace(/\{app\}/g, lang === 'en' ? c.titleEn : c.titleAr).replace(/\{owner\}/g, c.owner)
    .replace(/\{email\}/g, c.email || (lang === 'en' ? 'the support chat in the app' : 'خدمة العملاء داخل التطبيق')).replace(/\{site\}/g, site).replace(/\{date\}/g, date);
}

function policy(lang, base, c, which, site) {
  const s = SAY[lang];
  const title = s[TITLES[which]];
  const body = `<main class="wrap"><article class="doc"><h1>${esc(title)}</h1>${markup(policyText(c, which, lang, site))}</article></main>`;
  const page = Object.keys(PAGES).find((p) => PAGES[p] === which);
  return layout({ lang, base, page: `/${page}`, title: `${title} — ${lang === 'en' ? c.titleEn : c.titleAr}`, description: title, body, content: c });
}

const webHost = () => (env.WEB_DOMAIN || '').toLowerCase();
const langOf = (req) => (req.query.lang === 'en' || req.query.lang === 'ar' ? req.query.lang : /^en/i.test(req.get('accept-language') || '') ? 'en' : 'ar');
/** On its own address the site is the root; on the backend's address it lives under /site. */
const baseOf = (req) => (webHost() && req.hostname?.toLowerCase() === webHost() ? '' : '/site');
const siteUrl = (req) => (webHost() ? `https://${webHost()}` : `${env.APP_BASE_URL}/site`);

export const sitePages = Router();
function send(res, html) {
  // Pictures of the app may come from anywhere on https; no script runs on these pages.
  res.set({ 'Content-Security-Policy': "default-src 'none'; img-src 'self' https: data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'", 'Cache-Control': 'public, max-age=300' });
  res.type('html').send(html);
}
sitePages.get(['/site', '/site/'], async (req, res) => send(res, home(langOf(req), baseOf(req), await siteContent(), Boolean(await stat(APK).catch(() => null)))));
for (const [page, which] of Object.entries(PAGES)) {
  sitePages.get(`/site/${page}`, async (req, res) => send(res, policy(langOf(req), baseOf(req), await siteContent(), which, siteUrl(req))));
}
sitePages.get('/site/icon.png', (_req, res) => res.set('Cache-Control', 'public, max-age=86400').sendFile(path.join(ASSETS, 'icon.png')));
sitePages.get('/site/favicon.png', (_req, res) => res.set('Cache-Control', 'public, max-age=86400').sendFile(path.join(ASSETS, 'favicon.png')));
sitePages.get('/site/robots.txt', (_req, res) => res.type('text').send('User-agent: *\nAllow: /\n'));
sitePages.get('/site/download', async (_req, res, next) => {
  const file = await stat(APK).catch(() => null);
  if (!file || !(await siteContent()).showApk) return next();
  res.set({ 'Content-Type': 'application/vnd.android.package-archive', 'Content-Length': file.size, 'Content-Disposition': 'attachment; filename="samar.apk"' });
  return createReadStream(APK).on('error', next).pipe(res);
});

// ---------- For the team ----------
const admin = createApi('Admin website', '/api/v1/admin/site');
export { admin as adminSite };
admin.route({
  method: 'get', path: '/', auth: 'admin', permission: 'settings.read', summary: 'What the website says, the first policy texts, and its addresses',
  response: z.object({ content: SiteContent, defaults: z.record(z.string(), z.string()), url: z.string(), apk: z.boolean() }),
  handler: async () => {
    const saved = SiteContent.parse((await Site.findOne({ key: 'main' }).lean())?.content ?? {});
    const defaults = Object.fromEntries(Object.entries(LEGAL).flatMap(([k, v]) => [[`${k}Ar`, v.ar], [`${k}En`, v.en]]));
    return { content: saved, defaults, url: webHost() ? `https://${webHost()}` : `${env.APP_BASE_URL}/site`, apk: Boolean(await stat(APK).catch(() => null)) };
  },
});
admin.route({
  method: 'put', path: '/', auth: 'admin', permission: 'settings.write', summary: 'Change the website. An empty policy text shows the first one again.',
  body: SiteContent.omit({ updatedAt: true }), response: SiteContent,
  handler: async (ctx) => {
    const content = { ...ctx.body, updatedAt: new Date().toISOString() };
    // A policy left as the first text is saved empty, so it keeps following the app's own text.
    for (const [k, v] of Object.entries(LEGAL)) {
      for (const lang of ['ar', 'en']) {
        const key = `${k}${lang === 'ar' ? 'Ar' : 'En'}`;
        if (content[key].replace(/\r/g, '').trim() === v[lang].trim()) content[key] = '';
      }
    }
    await Site.updateOne({ key: 'main' }, { content }, { upsert: true });
    await audit(ctx, 'site.update', { targetType: 'site', targetId: 'main' });
    return content;
  },
});
