import { ActionForm } from '@/components/client';
import { Title } from '@/components/ui';
import { saveSettings } from '@/lib/actions';
import { allowed, api, requirePermission } from '@/lib/api';
import { GAMES } from '@/lib/format';

type Field = { key: string; label: string; kind: 'number' | 'numbers' | 'text' | 'words' | 'switch' | 'select' | 'games'; min?: number; max?: number; options?: [string, string][]; numeric?: boolean };
const n = (key: string, label: string, max = 100000, min = 0): Field => ({ key, label, kind: 'number', min, max });
const on = (key: string, label: string): Field => ({ key, label, kind: 'switch' });
const text = (key: string, label: string): Field => ({ key, label, kind: 'text' });
const CREATION: [string, string][] = [['everyone', 'الجميع'], ['vip', 'المشتركون فقط'], ['admins', 'لا أحد']];
const SECTIONS: { key: string; title: string; fields: Field[] }[] = [
  { key: 'app', title: 'التطبيق', fields: [
    { key: 'nameAr', label: 'الاسم بالعربية', kind: 'text' }, { key: 'nameEn', label: 'الاسم بالإنجليزية', kind: 'text' },
    { key: 'minAppVersion', label: 'أقل إصدار مسموح للتطبيق', kind: 'text' }, { key: 'maintenance', label: 'وضع الصيانة (يوقف التطبيق لكل المستخدمين)', kind: 'switch' }] },
  { key: 'registration', title: 'التسجيل والأسماء', fields: [
    { key: 'nameMin', label: 'أقل طول للاسم', kind: 'number', min: 1, max: 10 }, { key: 'nameMax', label: 'أقصى طول للاسم', kind: 'number', min: 10, max: 60 },
    { key: 'maxPerIpPerHour', label: 'حسابات جديدة من نفس الشبكة في الساعة', kind: 'number', min: 1, max: 10000 },
    { key: 'renamesPerMonth', label: 'مرات تغيير الاسم الظاهر في الشهر (اسم المستخدم لا يتغير أبدًا)', kind: 'number', min: 0, max: 30 }, { key: 'renamePrice', label: 'سعر تغيير الاسم الظاهر بالكوينز (0 = مجاني)', kind: 'number', min: 0, max: 1000000 },
    { key: 'enabled', label: 'استقبال تسجيلات جديدة', kind: 'switch' }, { key: 'uniqueNames', label: 'كل اسم لصاحبه: لا يتكرر اسم مستخدم ولا اسم ظاهر مع اسم شخص آخر', kind: 'switch' },
    { key: 'bannedWords', label: 'كلمات ممنوعة (كلمة في كل سطر)', kind: 'words' }, { key: 'reservedWords', label: 'أسماء محجوزة للفريق الرسمي', kind: 'words' }] },
  { key: 'messages', title: 'الرسائل', fields: [
    { key: 'maxLength', label: 'أقصى طول للرسالة', kind: 'number', min: 100, max: 20000 }, { key: 'perMinute', label: 'رسائل في الدقيقة لكل مستخدم', kind: 'number', min: 5, max: 600 },
    { key: 'editWindowMinutes', label: 'مهلة التعديل بالدقائق', kind: 'number', min: 0, max: 10080 }, { key: 'deleteWindowMinutes', label: 'مهلة الحذف لدى الجميع بالدقائق', kind: 'number', min: 0, max: 43200 },
    { key: 'maxPinned', label: 'رسائل مثبتة في المحادثة', kind: 'number', min: 1, max: 50 },
    { key: 'keepDays', label: 'الرسائل الخاصة تتمسح من السيرفر بعد كام يوم (بتفضل على الموبايلات). 0 = تفضل على السيرفر', kind: 'number', min: 0, max: 3650 }] },
  { key: 'e2e', title: 'النسخة الاحتياطية المتشفرة', fields: [
    { key: 'backupMb', label: 'أقصى حجم لنسخة المستخدم (ميجابايت)', kind: 'number', min: 1, max: 100 }] },
  { key: 'uploads', title: 'حجم الملفات (ميجابايت)', fields: [
    { key: 'imageMb', label: 'الصور', kind: 'number', min: 1, max: 50 }, { key: 'videoMb', label: 'الفيديو', kind: 'number', min: 1, max: 500 },
    { key: 'audioMb', label: 'الصوت', kind: 'number', min: 1, max: 100 }, { key: 'documentMb', label: 'المستندات', kind: 'number', min: 1, max: 100 }] },
  { key: 'social', title: 'الصداقة', fields: [
    { key: 'maxFriends', label: 'أقصى عدد أصدقاء', kind: 'number', min: 10, max: 10000 }, { key: 'requestsPerDay', label: 'طلبات صداقة في اليوم', kind: 'number', min: 1, max: 1000 },
    on('waves', 'تشغيل «قول هاي 👋» وكارت الأصدقاء اليومي'), n('wavesPerDay', 'أقصى «هاي» يبعتها الشخص في اليوم', 500, 1), n('dailyCard', 'عدد الناس في الكارت اليومي', 20, 3)] },
  { key: 'lively', title: 'الغرف الحية (راديو، قلوب، حرارة)', fields: [
    on('radio', 'راديو الغرف (لينكات أغاني mp3 وراديو أونلاين)'), n('radioQueue', 'أقصى أغاني في قايمة الغرفة', 100, 1), n('radioPerUser', 'أغاني مستنية للشخص الواحد (الإدارة بلا حد)', 20, 1),
    n('radioStreamMinutes', 'الراديو الأونلاين (من غير نهاية) يفسح المكان بعد كام دقيقة', 600, 5),
    on('hearts', 'القلوب الطايرة وحرارة الغرفة'), n('heatGoal', 'عدد القلوب اللي يطلّع الصواريخ للكل', 100000, 20), n('heatMinutes', 'الغرفة تبرد لو سكتت كام دقيقة', 120, 1),
    on('parties', 'الاحتفالات في الغرف (أشكالها وأصواتها ومدتها من «الكتالوج ← الاحتفالات»)'), n('partyGapMinutes', 'أقل وقت بين احتفالين في نفس الغرفة (دقايق، ٠ = من غير انتظار)', 1440, 0),
    on('soundboard', 'لوحة الأصوات في الغرف (تصفيق، زغروطة، طبلة…)'), n('soundGapMs', 'أقل وقت بين صوتين في نفس الغرفة (ملّي ثانية)', 60000, 300)] },
  { key: 'rooms', title: 'الغرف العامة', fields: [
    { key: 'uniqueNames', label: 'منع تكرار أسماء الغرف', kind: 'switch' },
    { key: 'creation', label: 'من ينشئ الغرف', kind: 'select', options: CREATION }, { key: 'maxOwned', label: 'غرف لكل مستخدم', kind: 'number', min: 1, max: 100 },
    { key: 'maxMembers', label: 'أقصى عدد أعضاء', kind: 'number', min: 10, max: 100000 }, { key: 'boostedSlots', label: 'أماكن الغرف المعززة في الصدارة', kind: 'number', min: 1, max: 20 }, { key: 'dmInvites', label: 'الدعوة توصل كرسالة في الخاص', kind: 'switch' }] },
  { key: 'groups', title: 'المجموعات الخاصة', fields: [
    { key: 'creation', label: 'من ينشئ المجموعات', kind: 'select', options: CREATION }, { key: 'maxOwned', label: 'مجموعات لكل مستخدم', kind: 'number', min: 1, max: 100 }, { key: 'maxMembers', label: 'أقصى عدد أعضاء', kind: 'number', min: 5, max: 5000 }, { key: 'keepDays', label: 'حذف رسائل المجموعات من الخادم بعد كام يوم (0 = لا تُحذف)', kind: 'number', min: 0, max: 3650 }, { key: 'dmInvites', label: 'الدعوة توصل كرسالة في الخاص', kind: 'switch' }] },
  { key: 'audio', title: 'الصوت المباشر', fields: [
    { key: 'defaultSeats', label: 'المقاعد الافتراضية', kind: 'number', min: 2, max: 20 }, { key: 'maxSeats', label: 'أقصى عدد مقاعد', kind: 'number', min: 2, max: 20 }, { key: 'maxSessionMinutes', label: 'أطول جلسة بالدقائق', kind: 'number', min: 10, max: 1440 }, { key: 'enabled', label: 'السماح بالجلسات الصوتية', kind: 'switch' }] },
  { key: 'economy', title: 'الكوينز والهدايا', fields: [
    { key: 'giftRewardPercent', label: 'نصيب مستلم الهدية ٪ (يُضاف كرصيد هدية)', kind: 'number', min: 0, max: 100 }, { key: 'maxBoostHours', label: 'أقصى تعزيز متراكم بالساعات', kind: 'number', min: 1, max: 8760 }, { key: 'signupCoins', label: 'كوينز ترحيبية للحساب الجديد', kind: 'number', min: 0, max: 10000 },
    { key: 'dailyCoins', label: 'هدية كل يوم متتالٍ (رقم لكل يوم، و0 وحده يوقفها)', kind: 'numbers' }, { key: 'bigGiftCoins', label: 'الهدايا من هذه القيمة تُعلن لكل التطبيق (0 يوقفها)', kind: 'number', min: 0, max: 100000000 }] },
  { key: 'stories', title: 'القصص', fields: [
    { key: 'perDay', label: 'قصص في اليوم', kind: 'number', min: 1, max: 200 }, { key: 'enabled', label: 'تفعيل القصص', kind: 'switch' }, { key: 'archive', label: 'الاحتفاظ بأرشيف خاص بعد ٢٤ ساعة', kind: 'switch' }, { key: 'highlights', label: 'تثبيت قصص في الملف الشخصي', kind: 'switch' }] },
  { key: 'send', title: 'إرسال الصور والفيديو والصوت والملفات', fields: [
    ...([['private', 'الخاص'], ['rooms', 'الغرف'], ['groups', 'المجموعات']] as const).flatMap(([p, where]) =>
      ([['Images', 'الصور'], ['Video', 'الفيديو'], ['Voice', 'الرسايل الصوتية والأغاني'], ['Files', 'الملفات']] as const).map(([k, what]) => on(`${p}${k}`, `${what} في ${where}`)))] },
  { key: 'translation', title: 'الترجمة', fields: [on('enabled', 'زرار «ترجمة» في الرسايل (بيترجم على الموبايل نفسه)')] },
  { key: 'tweets', title: 'المنشورات', fields: [
    on('enabled', 'النشر شغّال'), n('cooldownMinutes', 'لازم يستنى كام دقيقة بين كل منشور والتاني (0 = من غير انتظار)', 1440),
    { key: 'perDay', label: 'منشورات في اليوم', kind: 'number', min: 1, max: 500 }, { key: 'maxLength', label: 'أقصى طول', kind: 'number', min: 50, max: 5000 }, { key: 'editWindowMinutes', label: 'مهلة التعديل بالدقائق', kind: 'number', min: 0, max: 10080 }, { key: 'videoUploads', label: 'السماح برفع الفيديو', kind: 'switch' }, { key: 'videoSeconds', label: 'أقصى مدة للفيديو بالثواني', kind: 'number', min: 5, max: 600 }] },
  { key: 'support', title: 'الدعم الفني', fields: [
    { key: 'autoReplyAr', label: 'الرد التلقائي بالعربية', kind: 'text' }, { key: 'autoReplyEn', label: 'الرد التلقائي بالإنجليزية', kind: 'text' }, { key: 'maxOpenPerUser', label: 'تذاكر مفتوحة لكل مستخدم', kind: 'number', min: 1, max: 20 }] },
  { key: 'games', title: 'الألعاب', fields: [
    n('perRoom', 'ألعاب مفتوحة في الغرفة في نفس الوقت', 10, 1), n('battleMinutes', 'مدة تحدي الغرف بالدقائق', 60, 1), n('teamTop', 'كام لاعب من كل غرفة تُجمع نقاطهم في التحدي', 50, 1),
    on('enabled', 'تشغيل الألعاب في البرنامج كله'), on('battles', 'السماح بالتحديات بين الغرف'), { key: 'off', label: 'ألعاب متوقفة في كل الغرف', kind: 'games' }] },
  { key: 'arena', title: 'ساحة سمر (لعبة الكروت)', fields: [
    n('winCoins', 'كوينز للفايز من سمر (مش من اللاعبين)', 10000), n('secondCoins', 'كوينز للتاني لو لعبوا ٣ أو أكتر', 10000), n('dailyCoinCap', 'أقصى كوينز يكسبها اللاعب من الساحة في اليوم', 100000),
    n('keysPerWin', 'مفاتيح صناديق لكل فوز', 10), n('dailyKeyCap', 'أقصى مفاتيح في اليوم', 50), { key: 'priceFactor', label: 'مضاعف أسعار الكروت والترقيات (1 = الأسعار العادية)', kind: 'number', min: 0.1, max: 10 }] },
  { key: 'growth', title: 'المستويات والترقيات', fields: [
    n('xpOpen', 'نقاط فتح البرنامج كل يوم', 1000), n('xpStreak', 'نقاط لكل طرف عندما يتكلم اثنان في نفس اليوم', 1000), n('xpMessage', 'نقاط الرسالة الخاصة', 100), n('xpRoomMessage', 'نقاط رسالة الغرفة', 100),
    n('xpGame', 'نقاط اللعبة الواحدة', 1000), n('xpWin', 'نقاط إضافية للفائز', 1000), n('xpGift', 'نقاط الهدية', 1000), n('xpMinute', 'نقاط الدقيقة على المسرح', 100),
    n('dailyCap', 'أقصى نقاط في اليوم من الكلام واللعب والهدايا (0 = بلا حد)'), n('levelCoins', 'كوينز مع كل مستوى جديد')] },
  { key: 'referral', title: 'روابط الدعوة', fields: [
    n('coinsOnSignup', 'كوينز لصاحب الرابط عندما يحمّل شخص ويسجّل'), n('coinsWhenActive', 'كوينز لصاحب الرابط عندما يصبح صديقه نشطًا'), n('coinsForFriend', 'هدية الصديق الجديد'), n('maxPerDay', 'أقصى دعوات تُحتسب للشخص في اليوم', 10000, 1),
    n('activeDays', 'يُعد نشطًا بعد كام يوم استخدام', 30, 1), n('activeMessages', 'وبعد كام رسالة', 1000),
    text('siteUrl', 'عنوان الروابط كما تصل إليه الهواتف (مثل http://192.168.1.14:4000 أو https://api.yourdomain.com)'), text('androidUrl', 'رابط تحميل أندرويد (فارغ = الملف الذي يصنعه 4-make-apk.bat)'), text('iosUrl', 'رابط تحميل آيفون'), text('shareAr', 'نص الدعوة بالعربية'), text('shareEn', 'نص الدعوة بالإنجليزية'),
    on('enabled', 'تشغيل الدعوات'), on('reviewSameNetwork', 'مراجعة من يسجّل من نفس شبكة صاحب الرابط قبل دفع الكوينز')] },
  { key: 'families', title: 'العائلات', fields: [
    n('price', 'سعر إنشاء العائلة بالكوينز', 1000000), n('maxMembers', 'أقصى عدد أعضاء', 1000, 5), n('weeklyGoal', 'هدف الأسبوع بالنقاط', 10000000, 1), n('weeklyCoins', 'كوينز لكل عضو شارك عند تحقيق الهدف'), on('enabled', 'تشغيل العائلات')] },
  { key: 'earnings', title: 'أرباح منشئي الغرف', fields: [
    n('percent', 'نصيب المنشئ من الهدايا المدفوعة في غرفته ٪', 80), n('minCoins', 'أقل كمية لطلب التحويل', 10000000, 1), n('coinsPerUnit', 'كام كوين يساوي وحدة من العملة', 1000000, 1), text('currency', 'العملة (مثل EGP)'),
    on('enabled', 'تشغيل الأرباح'), on('cashOut', 'السماح بطلب تحويل مالي (راجع الجانب القانوني أولًا)')] },
  { key: 'match', title: 'التعارف الصوتي', fields: [
    n('minutes', 'مدة المكالمة بالدقائق', 15, 1), n('perDay', 'مكالمات للشخص في اليوم', 500, 1), on('enabled', 'تشغيل التعارف الصوتي (١٨+، ويحتاج LiveKit)')] },
  { key: 'calls', title: 'المكالمات الخاصة', fields: [
    on('voice', 'المكالمات الصوتية شغّالة'), on('video', 'مكالمات الفيديو شغّالة'),
    { key: 'quality', label: 'أقصى جودة للفيديو', kind: 'select', numeric: true, options: [['360', '360 (أقل استهلاك)'], ['540', '540 (متوسطة)'], ['720', '720 (عالية، استهلاك أكتر)']] },
    n('maxVideoLive', 'أقصى عدد مكالمات فيديو في نفس الوقت (0 = بلا حد)', 10000), n('maxMinutes', 'أقصى مدة للمكالمة بالدقايق (0 = بلا حد، والسيرفر بيقفلها بعد 4 ساعات على الأكتر)', 600), n('ringSeconds', 'مدة الرنة بالثواني', 120, 10)] },
  { key: 'bots', title: 'حساب bot وحسابات الغرف', fields: [
    { key: 'enabled', label: 'تشغيل حساب bot (يدخّل حسابات في غرفة صاحبها)', kind: 'switch' }, { key: 'maxPerRoom', label: 'أقصى عدد حسابات في الغرفة', kind: 'number', min: 1, max: 15 }, { key: 'badge', label: 'إظهار علامة 🤖 جنب حسابات الغرف', kind: 'switch' }] },
  { key: 'music', title: 'الأغاني في الغرف («شغل اسم الأغنية»)', fields: [
    { key: 'enabled', label: 'تشغيل الأغاني في الغرف', kind: 'switch' }, { key: 'perUserHour', label: 'أغاني لكل شخص في الساعة', kind: 'number', min: 1, max: 100 }, { key: 'maxQueue', label: 'أقصى عدد في قايمة الغرفة', kind: 'number', min: 1, max: 50 }, { key: 'maxMinutes', label: 'أطول أغنية بالدقايق', kind: 'number', min: 1, max: 60 }] },
  { key: 'together', title: 'معًا في الغرف', fields: [on('watch', 'مشاهدة يوتيوب الجماعية'), on('meets', 'مواعيد الغرف'), on('bonds', 'الارتباط المميز بين صديقين')] },
  { key: 'moderation', title: 'الإشراف على المحتوى', fields: [
    { key: 'blockedDomains', label: 'مواقع ممنوعة (موقع في كل سطر)', kind: 'words' }] },
];

export default async function SettingsPage() {
  const admin = await requirePermission('settings.read');
  const values = await api<Record<string, Record<string, string | number | boolean | string[]>>>('/admin/settings');
  const canWrite = allowed(admin, 'settings.write');
  return (
    <>
      <Title>الإعدادات</Title>
      <div className="space-y-4">
        {SECTIONS.map((s) => (
          <section key={s.key} id={s.key} className="panel p-5">
            <h2 className="mb-4 text-xl">{s.title}</h2>
            <ActionForm action={saveSettings} submit="حفظ" className="space-y-4" confirm={s.key === 'app' ? 'حفظ إعدادات التطبيق؟ وضع الصيانة يوقف كل المستخدمين فورًا.' : undefined}>
              <fieldset disabled={!canWrite} className="grid gap-4 sm:grid-cols-2">
                {s.fields.map((f) => {
                  const v = values[s.key][f.key];
                  const name = `${s.key}.${f.key}`;
                  if (f.kind === 'switch') return <label key={f.key} className="flex min-h-10 items-center gap-3 text-sm sm:col-span-2"><input type="hidden" name="switches" value={name} /><input type="checkbox" name={name} defaultChecked={Boolean(v)} className="size-5 accent-accent" />{f.label}</label>;
                  if (f.kind === 'games') return <fieldset key={f.key} className="sm:col-span-2"><legend className="label">{f.label}</legend><input type="hidden" name="lists" value={name} /><div className="flex flex-wrap gap-4">{Object.entries(GAMES).map(([k, l]) => <label key={k} className="flex items-center gap-2 text-sm"><input type="checkbox" name={name} value={k} defaultChecked={(v as string[]).includes(k)} className="size-4 accent-accent" />{l}</label>)}</div></fieldset>;
                  return <label key={f.key} className="block"><span className="label">{f.label}</span>{f.kind === 'select' ? <select className="field" name={`${name}.${f.numeric ? 'number' : 'text'}`} defaultValue={String(v)}>{f.options!.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select> : f.kind === 'numbers' ? <input className="field" name={`${name}.numbers`} dir="ltr" defaultValue={(v as string[]).join(', ')} required /> : f.kind === 'words' ? <textarea className="field h-40" name={`${name}.words`} defaultValue={(v as string[]).join('\n')} /> : <input className="field" name={`${name}.${f.kind}`} type={f.kind} min={f.min} max={f.max} defaultValue={String(v)} required={f.kind === 'number'} />}</label>;
                })}
              </fieldset>
            </ActionForm>
          </section>
        ))}
      </div>
    </>
  );
}
