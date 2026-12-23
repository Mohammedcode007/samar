import { ActionForm } from '@/components/client';
import { Title } from '@/components/ui';
import { saveSite } from '@/lib/actions';
import { allowed, api, requirePermission } from '@/lib/api';

type Feature = { icon: string; titleAr: string; titleEn: string; bodyAr: string; bodyEn: string };
type Ask = { qAr: string; qEn: string; aAr: string; aEn: string };
type Content = Record<string, string> & { features: Feature[]; faq: Ask[]; screenshots: string[]; showApk: boolean };
type Data = { content: Content; defaults: Record<string, string>; url: string; apk: boolean };

const LEGAL: [string, string, string][] = [
  ['privacy', 'سياسة الخصوصية', '/privacy'], ['terms', 'شروط الاستخدام', '/terms'],
  ['safety', 'معايير سلامة الأطفال', '/child-safety'], ['deletion', 'حذف الحساب', '/delete-account'],
];

export default async function SitePage() {
  const admin = await requirePermission('settings.read');
  const [{ content: c, defaults, url, apk }, canEdit] = await Promise.all([api<Data>('/admin/site'), Promise.resolve(allowed(admin, 'settings.write'))]);
  const input = (name: string, label: string, dir?: 'ltr') => <label className="block"><span className="label">{label}</span><input className="field" name={name} dir={dir} defaultValue={c[name] ?? ''} maxLength={300} /></label>;
  const area = (name: string, label: string, value: string, rows = 4, dir?: 'ltr') => <label className="block"><span className="label">{label}</span><textarea className="field" style={{ minHeight: `${rows * 1.6}rem` }} name={name} dir={dir} defaultValue={value} /></label>;
  return (
    <div className="space-y-6">
      <Title>الموقع وصفحات الخصوصية</Title>
      <section className="panel space-y-2 p-5 text-sm">
        <p>رابط الموقع: <a className="font-semibold underline" href={url} target="_blank" rel="noreferrer" dir="ltr">{url}</a></p>
        <p className="text-dim">الروابط اللي Google Play بيطلبها (حطها في Play Console):</p>
        <ul className="list-inside list-disc text-dim" dir="ltr">
          {LEGAL.map(([, label, path]) => <li key={path}><span dir="rtl">{label}</span>: <a className="underline" href={`${url}${path}`} target="_blank" rel="noreferrer">{url}{path}</a></li>)}
        </ul>
        {!apk && <p className="text-danger">لسه مفيش ملف APK على السيرفر، فزرار التحميل مش هيظهر لحد ما ترفعه.</p>}
      </section>
      <fieldset disabled={!canEdit}>
        <ActionForm action={saveSite} submit="احفظ الموقع" className="space-y-6">
          <section className="panel space-y-3 p-5">
            <h2 className="text-lg">مين بيدير التطبيق</h2>
            <p className="text-sm text-dim">الاسم ده والإيميل بيظهروا في صفحات الخصوصية والشروط. Google Play بيطلب إيميل حقيقي للتواصل.</p>
            <div className="grid gap-3 md:grid-cols-2">{input('owner', 'اسمك أو اسم الشركة')}{input('email', 'إيميل التواصل', 'ltr')}</div>
          </section>
          <section className="panel space-y-3 p-5">
            <h2 className="text-lg">أول الصفحة</h2>
            <p className="text-sm text-dim">اللي تسيبه فاضي بيظهر مكانه كلام جاهز.</p>
            <div className="grid gap-3 md:grid-cols-2">
              {input('titleAr', 'الاسم بالعربي')}{input('titleEn', 'الاسم بالإنجليزي', 'ltr')}
              {input('taglineAr', 'الجملة الكبيرة بالعربي')}{input('taglineEn', 'الجملة الكبيرة بالإنجليزي', 'ltr')}
              {area('aboutAr', 'عن التطبيق بالعربي', c.aboutAr ?? '')}{area('aboutEn', 'عن التطبيق بالإنجليزي', c.aboutEn ?? '', 4, 'ltr')}
            </div>
          </section>
          <section className="panel space-y-3 p-5">
            <h2 className="text-lg">التحميل</h2>
            <label className="flex items-center gap-2"><input type="checkbox" name="showApk" defaultChecked={c.showApk} /> زرار «تحميل لأندرويد» (ملف APK من السيرفر)</label>
            <div className="grid gap-3 md:grid-cols-2">{input('playUrl', 'رابط Google Play (لما التطبيق ينزل هناك)', 'ltr')}{input('iosUrl', 'رابط App Store', 'ltr')}</div>
          </section>
          <section className="panel space-y-3 p-5">
            <h2 className="text-lg">المميزات والأسئلة والصور</h2>
            <p className="text-sm text-dim">كل سطر حاجة واحدة، والأجزاء بينها علامة | . لو سبت الخانة فاضية بتظهر المميزات والأسئلة الجاهزة.</p>
            {area('features', 'المميزات: إيموجي | العنوان بالعربي | Title | الوصف بالعربي | Description', c.features.map((x) => [x.icon, x.titleAr, x.titleEn, x.bodyAr, x.bodyEn].join(' | ')).join('\n'), 6)}
            {area('faq', 'الأسئلة: السؤال بالعربي | Question | الإجابة بالعربي | Answer', c.faq.map((x) => [x.qAr, x.qEn, x.aAr, x.aEn].join(' | ')).join('\n'), 5)}
            {area('screenshots', 'صور من التطبيق: رابط صورة في كل سطر (https، لحد 8 صور)', c.screenshots.join('\n'), 4, 'ltr')}
          </section>
          {LEGAL.map(([key, label]) => (
            <section key={key} className="panel space-y-3 p-5">
              <h2 className="text-lg">{label}</h2>
              <p className="text-sm text-dim">ده النص الجاهز لحد ما تغيّره. «## » في أول السطر عنوان، و«- » نقطة، و**كلام** بخط عريض. ‎{'{app}'} و‎{'{owner}'} و‎{'{email}'} و‎{'{site}'} و‎{'{date}'} بيتملوا لوحدهم. لو مسحت النص كله، النص الجاهز بيرجع.</p>
              <div className="grid gap-3 lg:grid-cols-2">
                {area(`${key}Ar`, 'بالعربي', c[`${key}Ar`] || defaults[`${key}Ar`], 14)}
                {area(`${key}En`, 'English', c[`${key}En`] || defaults[`${key}En`], 14, 'ltr')}
              </div>
            </section>
          ))}
        </ActionForm>
      </fieldset>
    </div>
  );
}
