import Link from 'next/link';
import { notFound } from 'next/navigation';
import type { ReactNode } from 'react';
import { ChargeForm } from '@/components/charge-form';
import { ActionForm } from '@/components/client';
import { ReportCard } from '@/components/report-card';
import { Avatar, StatusTag, Tabs } from '@/components/ui';
import { setRank, adjustWallet, assignBadge, changeItem, changeRooms, eraseContent, fixProfile, freezeWallet, grantPlan, resetPassword, restrict, revokeDevice, revokeSessions, setLimits, setPublishing, setStatus, verify } from '@/lib/actions';
import { ApiError, allowed, api, requirePermission, type AdminUser, type Audit, type Page, type Report } from '@/lib/api';
import { ACTIONS, FEATURES, LEDGER, SPACE_ROLES, dateTime, num } from '@/lib/format';

type Detail = {
  user: AdminUser; activity: { friends: number; conversations: number; messagesSent: number };
  devices: { id: string; name: string; platform: string; lastUsedAt: string; revoked: boolean }[]; activeSessions: number; reports: Report[]; history: Audit[];
};
type Belongings = {
  plan: { nameAr: string; status: string; expiresAt: string } | null; publishing: string | null;
  badges: { id: string; nameAr: string; icon: string; source: string; expiresAt: string | null }[]; items: { id: string; productId: string; nameAr: string; quantity: number; expiresAt: string | null }[];
  rooms: { id: string; name: string; role: string; state: string; mutedUntil: string | null; bannedUntil: string | null }[];
  counts: Record<'roomMessages' | 'tweets' | 'comments' | 'stories' | 'giftsSent' | 'giftsReceived' | 'purchases' | 'blockedBy', number>; networkBan: string | null; entryMessage: string;
};
type Wallet = { balance: number; purchased: number; promo: number; spent: number; bought: number; frozen: boolean };
type Entry = { id: string; type: string; amount: number; balanceAfter: number; note: string | null; createdAt: string };
type Named = { items: { id: string; nameAr: string }[] };
type RankInfo = { rank: { id: string; nameAr: string } | null; hasPin: boolean; today: { coins: number; count: number } };

const Reason = () => <label className="block"><span className="label">السبب (يُحفظ في السجل)</span><input className="field" name="reason" required minLength={3} maxLength={300} /></label>;
const Hours = ({ label, value = 0 }: { label: string; value?: number }) => <label className="block"><span className="label">{label}</span><input className="field" type="number" name="hours" min={0} defaultValue={value} /></label>;
const Card = ({ title, note, children }: { title: string; note?: string; children: ReactNode }) => <section className="panel p-5"><h2 className={`${note ? 'mb-1' : 'mb-3'} text-lg`}>{title}</h2>{note && <p className="mb-3 text-sm text-dim">{note}</p>}{children}</section>;
const Check = ({ name, value, on, children }: { name: string; value?: string; on?: boolean; children: ReactNode }) => <label className="flex items-start gap-3 py-1 text-sm"><input type="checkbox" name={name} value={value ?? 'on'} defaultChecked={on} className="mt-0.5 size-4 accent-accent" /><span>{children}</span></label>;
const Facts = ({ rows }: { rows: [string, ReactNode][] }) => <dl className="grid grid-cols-2 gap-4 text-sm sm:grid-cols-4">{rows.map(([k, v]) => <div key={k}><dt className="text-dim">{k}</dt><dd className="mt-1 font-medium">{v}</dd></div>)}</dl>;
const PUBLISHING: Record<string, string> = { standard: 'ناشر', premium: 'ناشر مميز', vip: 'ناشر VIP', verified: 'ناشر موثق', creator: 'صانع محتوى' };
const SOURCES: Record<string, string> = { earned: 'إنجاز', purchased: 'شراء', assigned: 'من الإدارة' };

/** The store is longer than one page of the API. */
async function allProducts() {
  const all: Named['items'] = [];
  for (let cursor: string | null = ''; cursor !== null && all.length < 1000;) {
    const p: Page<{ id: string; nameAr: string }> = await api(`/admin/catalog/products?limit=100${cursor && `&cursor=${encodeURIComponent(cursor)}`}`);
    all.push(...p.items);
    cursor = p.nextCursor;
  }
  return all.sort((a, b) => a.nameAr.localeCompare(b.nameAr, 'ar'));
}

export default async function UserPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ tab?: string }> }) {
  const admin = await requirePermission('users.read');
  const [{ id }, { tab = 'overview' }] = [await params, await searchParams];
  const d = await api<Detail>(`/admin/users/${id}`).catch((e) => { if (e instanceof ApiError && [400, 404].includes(e.status)) notFound(); throw e; });
  const u = d.user;
  const alive = u.status !== 'deleted';
  const may = (p: string) => alive && allowed(admin, p);
  const restricted = Boolean(u.messagingRestrictedUntil && new Date(u.messagingRestrictedUntil) > new Date());
  const b = await api<Belongings>(`/admin/platform/users/${u.id}`);
  const uid = <input type="hidden" name="userId" value={u.id} />;
  const hidden = <input type="hidden" name="id" value={u.id} />;
  const money = allowed(admin, 'wallet.read');
  const tabs = [
    { key: 'overview', label: 'نظرة عامة' }, ...(may('users.moderate') ? [{ key: 'control', label: 'الحظر والتحكم' }] : []), ...(money ? [{ key: 'wallet', label: 'الكوينز' }] : []),
    { key: 'items', label: 'المقتنيات والاشتراك' }, { key: 'rooms', label: 'الغرف والمحتوى' }, { key: 'log', label: 'الأجهزة والسجل' },
  ].map((t) => ({ ...t, href: `/users/${u.id}?tab=${t.key}` }));

  const wallet = money && ['wallet', 'overview'].includes(tab) ? await api<Wallet>(`/admin/wallet/users/${u.id}`) : null;
  const ledger = money && tab === 'wallet' ? (await api<Page<Entry>>(`/admin/wallet/transactions?userId=${u.id}&limit=30`)).items : [];
  const items = tab === 'items';
  const catalog = allowed(admin, 'catalog.read');
  const plans = items && may('subscriptions.manage') && catalog ? (await api<Named>('/admin/catalog/plans?limit=50')).items : null;
  const badges = items && may('badges.assign') && catalog ? (await api<Named>('/admin/catalog/badges?limit=100')).items : null;
  const products = items && may('badges.assign') && catalog ? await allProducts() : null;
  const ranks = items && may('wallet.adjust') && catalog ? (await api<Named>('/admin/catalog/ranks?limit=100')).items : null;
  const rankInfo = items ? await api<RankInfo>(`/admin/ranks/users/${u.id}`).catch(() => null) : null;

  return (
    <>
      <section className="panel mb-4 p-5">
        <div className="flex flex-wrap items-center gap-4">
          <Avatar name={u.displayName} url={u.avatarUrl} size="size-16 text-2xl" />
          <div className="min-w-0 flex-1">
            <h1 className="truncate text-2xl"><bdi>{u.displayName}</bdi>{u.verified && <span className="ms-2 text-accent-text" title="موثّق">✓</span>}</h1>
            <p className="text-sm text-dim"><span dir="ltr">@{u.username}</span>، رقم <span dir="ltr">{u.publicId}</span>، {u.online ? <span className="text-good">متصل الآن</span> : u.lastSeenAt ? `آخر ظهور ${dateTime(u.lastSeenAt)}` : 'لم يظهر'}</p>
          </div>
          <StatusTag status={u.status} />
        </div>
        {u.statusReason && <p className="mt-4 text-sm text-danger">السبب: {u.statusReason}{u.suspendedUntil && `، حتى ${dateTime(u.suspendedUntil)}`}</p>}
        {b.networkBan && <p className="mt-2 text-sm text-danger">الدخول من شبكته متوقف حتى {dateTime(b.networkBan)}</p>}
        {restricted && <p className="mt-2 text-sm text-danger">ممنوع من كل المراسلات حتى {dateTime(u.messagingRestrictedUntil!)}</p>}
        {u.limits.length > 0 && <p className="mt-2 text-sm text-danger">مميزات موقوفة: {u.limits.map((l) => `${FEATURES[l.feature]?.[0] ?? l.feature}${l.until ? ` (حتى ${dateTime(l.until)})` : ''}`).join('، ')}</p>}
      </section>
      <div className="mb-4"><Tabs current={tab} items={tabs} /></div>

      {tab === 'overview' && <div className="space-y-4">
        <Card title="الأرقام"><Facts rows={[
          ['الأصدقاء', num(d.activity.friends)], ['المحادثات', num(d.activity.conversations)], ['رسائل خاصة أرسلها', num(d.activity.messagesSent)], ['رسائل في الغرف', num(b.counts.roomMessages)],
          ['منشورات', num(b.counts.tweets)], ['تعليقات', num(b.counts.comments)], ['هدايا أرسلها', num(b.counts.giftsSent)], ['هدايا استقبلها', num(b.counts.giftsReceived)],
          ['مشتريات من المتجر', num(b.counts.purchases)], ['حظره آخرون', num(b.counts.blockedBy)], ['جلسات مفتوحة', num(d.activeSessions)], ['التسجيل', dateTime(u.createdAt)],
          ...(wallet ? [['رصيد الكوينز', num(wallet.balance)]] as [string, ReactNode][] : []), ['الاشتراك', b.plan?.nameAr ?? 'لا يوجد'], ['النشر', b.publishing ? PUBLISHING[b.publishing] ?? b.publishing : 'غير مسموح'], ['الدولة', u.country ?? 'غير محددة'],
        ]} /></Card>
        {(u.bio || b.entryMessage) && <Card title="ما يكتبه عن نفسه">{u.bio && <p className="whitespace-pre-wrap"><bdi>{u.bio}</bdi></p>}{b.entryMessage && <p className="mt-2 text-sm"><span className="text-dim">رسالة الدخول: </span><bdi>{b.entryMessage}</bdi></p>}</Card>}
        <section><h2 className="mb-2 text-xl">البلاغات ضده</h2>{d.reports.length ? <div className="space-y-3">{d.reports.map((r) => <ReportCard key={r.id} report={r} canResolve={allowed(admin, 'reports.resolve')} />)}</div> : <p className="text-dim">لا توجد بلاغات.</p>}</section>
      </div>}

      {tab === 'control' && may('users.moderate') && <div className="grid items-start gap-4 lg:grid-cols-2">
        <Card title="حظر الحساب كله" note="يخرج فورًا من كل أجهزته ولا يستطيع الدخول.">
          <ActionForm action={setStatus} submit="تطبيق" tone="danger" confirm="تطبيق الحالة الجديدة على هذا الحساب؟">{hidden}
            <label className="block"><span className="label">الحالة الجديدة</span><select className="field" name="status" defaultValue={u.status === 'active' ? 'suspended' : 'active'}><option value="active">نشط (فك الحظر)</option><option value="suspended">إيقاف لمدة</option><option value="banned">حظر دائم</option></select></label>
            <Hours label="مدة الإيقاف بالساعات (٠ = بلا موعد)" value={24} />
            <label className="block"><span className="label">منع الدخول والتسجيل من شبكته أيضًا، بالساعات (٠ = لا)</span><input className="field" type="number" name="networkHours" min={0} max={720} defaultValue={0} /><span className="mt-1 block text-xs text-dim">يمنعه من فتح حساب جديد بسرعة. قد يشاركه الشبكة أشخاص آخرون، فاجعلها مدة قصيرة.</span></label>
            <Reason />
          </ActionForm>
        </Card>
        <Card title="إيقاف مميزات محددة" note="الحساب يظل يعمل، وما تختاره هنا فقط يتوقف. القائمة الجديدة تحل محل القديمة.">
          <ActionForm action={setLimits} submit="حفظ">{hidden}
            <div className="grid sm:grid-cols-2 sm:gap-x-4">{Object.entries(FEATURES).map(([k, [label, body]]) => <Check key={k} name="features" value={k} on={u.limits.some((l) => l.feature === k)}>{label}{body && <span className="block text-xs text-dim">{body}</span>}</Check>)}</div>
            <Hours label="لعدد ساعات (٠ = حتى تلغيها)" /><Reason />
          </ActionForm>
        </Card>
        <Card title="منع كل المراسلات"><ActionForm action={restrict} submit="حفظ" tone="plain">{hidden}<Hours label="منع لعدد ساعات (٠ = إلغاء المنع)" value={restricted ? 0 : 24} /><Reason /></ActionForm></Card>
        <Card title="تصحيح الملف الشخصي"><ActionForm action={fixProfile} submit="تعديل" tone="plain">{hidden}
          <label className="block"><span className="label">اسم جديد (فارغ = كما هو)</span><input className="field" name="displayName" /></label>
          <label className="block"><span className="label">اسم مستخدم جديد (فارغ = كما هو)</span><input className="field" name="username" dir="ltr" /></label>
          <div className="grid grid-cols-2"><Check name="clearAvatar">إزالة الصورة</Check><Check name="clearCover">إزالة الغلاف</Check><Check name="clearBio">مسح النبذة</Check><Check name="clearEntry">مسح رسالة الدخول</Check></div><Reason /></ActionForm></Card>
        {may('users.verify') && <Card title="التوثيق"><ActionForm action={verify} submit={u.verified ? 'إلغاء التوثيق' : 'توثيق الحساب'} tone="plain">{hidden}<input type="hidden" name="verified" value={String(!u.verified)} /><Reason /></ActionForm></Card>}
        {may('users.password') && <Card title="كلمة السر" note="لمن نسي كلمة السر. تأكد أنه صاحب الحساب أولًا."><ActionForm action={resetPassword} submit="كلمة سر مؤقتة" tone="plain" confirm="سيخرج المستخدم من كل أجهزته. متابعة؟">{hidden}<Reason /></ActionForm></Card>}
      </div>}

      {tab === 'wallet' && wallet && <div className="grid items-start gap-4 lg:grid-cols-[1fr_20rem]">
        <section className="min-w-0 space-y-4">
          <div className="panel p-5"><p className="text-3xl font-bold tabular-nums text-accent-text">{num(wallet.balance)}</p><p className="mb-4 text-sm text-dim">الرصيد الحالي{wallet.frozen && <span className="text-danger">، المحفظة مجمّدة</span>}</p><Facts rows={[['مشتراة', num(wallet.purchased)], ['هدية', num(wallet.promo)], ['إجمالي ما اشتراه', num(wallet.bought)], ['إجمالي ما صرفه', num(wallet.spent)]]} /><Link className="mt-4 inline-block text-sm text-accent-text" href={`/play?view=invites&user=${u.id}`}>الأصدقاء الذين جاءوا من رابطه</Link></div>
          {ledger.length ? <div className="panel overflow-x-auto"><table className="w-full min-w-120 text-sm"><thead className="border-b border-line text-dim"><tr>{['الحركة', 'المبلغ', 'الرصيد بعدها', 'الوقت'].map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr></thead><tbody className="divide-y divide-line">{ledger.map((e) => <tr key={e.id}><td className="px-4 py-3">{LEDGER[e.type]}{e.note && <span className="block text-xs text-dim">{e.note}</span>}</td><td className={`px-4 py-3 tabular-nums ${e.amount < 0 ? 'text-danger' : 'text-good'}`}><span dir="ltr">{num(e.amount)}</span></td><td className="px-4 py-3 tabular-nums">{num(e.balanceAfter)}</td><td className="px-4 py-3 text-dim">{dateTime(e.createdAt)}</td></tr>)}</tbody></table></div> : <p className="text-dim">لا توجد حركات بعد.</p>}
        </section>
        {may('wallet.adjust') && <div className="space-y-4">
          <Card title="شحن كوينز" note="لمن دفع خارج التطبيق. يصله إشعار."><ChargeForm keyId={crypto.randomUUID()} account={u.publicId} /></Card>
          <Card title="هدية أو خصم" note="الكمية الموجبة تُضاف كرصيد هدية، والسالبة تُخصم."><ActionForm action={adjustWallet} submit="تعديل الرصيد" tone="plain" confirm="تعديل رصيد هذا المستخدم؟">{uid}<input type="hidden" name="key" value={crypto.randomUUID()} /><label className="block"><span className="label">الكمية</span><input className="field" type="number" name="amount" required dir="ltr" /></label><Reason /></ActionForm></Card>
          <Card title={wallet.frozen ? 'فك التجميد' : 'تجميد المحفظة'}><ActionForm action={freezeWallet} submit={wallet.frozen ? 'فك التجميد' : 'تجميد'} tone="danger">{uid}<input type="hidden" name="frozen" value={String(!wallet.frozen)} /><Reason /></ActionForm></Card>
        </div>}
      </div>}

      {items && <div className="grid items-start gap-4 lg:grid-cols-2">
        <Card title="الشارات">{b.badges.length ? <ul className="mb-4 divide-y divide-line text-sm">{b.badges.map((x) => <li key={x.id} className="flex justify-between gap-3 py-2"><span>{x.icon} {x.nameAr}</span><span className="text-dim">{SOURCES[x.source]}{x.expiresAt && `، حتى ${dateTime(x.expiresAt)}`}</span></li>)}</ul> : <p className="mb-4 text-sm text-dim">لا يملك شارات.</p>}
          {badges && <ActionForm action={assignBadge} submit="تطبيق" tone="plain">{uid}<label className="block"><span className="label">الشارة</span><select className="field" name="badgeId">{badges.map((x) => <option key={x.id} value={x.id}>{x.nameAr}</option>)}</select></label><select className="field" name="mode" aria-label="منح أو سحب"><option value="give">منح</option><option value="revoke">سحب</option></select><Reason /></ActionForm>}</Card>
        {rankInfo && <Card title="الرتبة" note={rankInfo.rank ? `الآن: ${rankInfo.rank.nameAr}${rankInfo.hasPin ? '، وعنده كود تحويل' : ''}. حوّل النهارده ${num(rankInfo.today.coins)} كوينز في ${num(rankInfo.today.count)} تحويل.` : 'ملوش رتبة.'}>
          {ranks && <ActionForm action={setRank} submit="حفظ" tone="plain">{uid}<label className="block"><span className="label">الرتبة</span><select className="field" name="rankId" defaultValue={rankInfo.rank?.id ?? ''}><option value="">بدون رتبة</option>{ranks.map((r) => <option key={r.id} value={r.id}>{r.nameAr}</option>)}</select></label>
            <label className="block"><span className="label">كود التحويل (٤ إلى ٨ أرقام، فاضي = زي ما هو)</span><input className="field" name="pin" inputMode="numeric" pattern="[0-9]{4,8}" dir="ltr" autoComplete="off" /><span className="mt-1 block text-xs text-dim">الوكيل يكتبه في شات «إدارة سمر»: تحويل 500 @username الكود. ابعته له بنفسك، مش في الشات.</span></label></ActionForm>}</Card>}
        <Card title="منتجات المتجر">{b.items.length ? <ul className="mb-4 max-h-72 divide-y divide-line overflow-y-auto text-sm">{b.items.map((x) => <li key={x.id} className="flex justify-between gap-3 py-2"><span>{x.nameAr}{x.quantity > 1 && ` ×${num(x.quantity)}`}</span><span className="text-dim">{x.expiresAt ? `حتى ${dateTime(x.expiresAt)}` : 'دائم'}</span></li>)}</ul> : <p className="mb-4 text-sm text-dim">لم يشترِ شيئًا.</p>}
          {products && <ActionForm action={changeItem} submit="تطبيق" tone="plain">{hidden}<label className="block"><span className="label">المنتج</span><select className="field" name="productId">{[...b.items.filter((x) => !products.some((p) => p.id === x.productId)).map((x) => ({ id: x.productId, nameAr: x.nameAr })), ...products].map((x) => <option key={x.id} value={x.id}>{x.nameAr}</option>)}</select></label><select className="field" name="mode" aria-label="منح أو سحب"><option value="give">منح مجانًا</option><option value="take">سحب</option></select><Reason /></ActionForm>}</Card>
        {plans && <Card title="الاشتراك" note={b.plan ? `${b.plan.nameAr}، حتى ${dateTime(b.plan.expiresAt)}` : 'لا يوجد اشتراك الآن.'}><ActionForm action={grantPlan} submit="تطبيق" tone="plain">{uid}<label className="block"><span className="label">الخطة</span><select className="field" name="planId"><option value="">إنهاء الاشتراك الحالي</option>{plans.map((p) => <option key={p.id} value={p.id}>{p.nameAr}</option>)}</select></label><Reason /></ActionForm></Card>}
        {may('content.moderate') && <Card title="صلاحية النشر" note={b.publishing ? `الآن: ${PUBLISHING[b.publishing] ?? b.publishing}` : 'لا يستطيع النشر الآن.'}><ActionForm action={setPublishing} submit="حفظ" tone="plain">{uid}<select className="field" name="tier" aria-label="المستوى">{Object.entries(PUBLISHING).map(([k, v]) => <option key={k} value={k}>{v}</option>)}<option value="">سحب منحة الإدارة</option><option value="suspended">إيقاف النشر تمامًا</option></select><label className="block"><span className="label">لعدد أيام (٠ = بلا نهاية)</span><input className="field" type="number" name="days" min={0} defaultValue={0} /></label><Reason /></ActionForm></Card>}
      </div>}

      {tab === 'rooms' && <div className="grid items-start gap-4 lg:grid-cols-2">
        <Card title="غرفه العامة" note="المجموعات والمحادثات الخاصة لا تظهر هنا.">{b.rooms.length ? <ul className="divide-y divide-line text-sm">{b.rooms.map((r) => <li key={r.id} className="flex justify-between gap-3 py-2"><bdi>{r.name}</bdi><span className={r.state === 'banned' ? 'text-danger' : 'text-dim'}>{r.state === 'banned' ? `محظور${r.bannedUntil ? ` حتى ${dateTime(r.bannedUntil)}` : ''}` : SPACE_ROLES[r.role]}</span></li>)}</ul> : <p className="text-sm text-dim">ليس عضوًا في أي غرفة.</p>}</Card>
        {may('spaces.manage') && <Card title="إخراجه أو حظره من الغرف" note="المنشئ يبقى في غرفته دائمًا."><ActionForm action={changeRooms} submit="تنفيذ" tone="danger" confirm="تنفيذ هذا على المستخدم؟">{hidden}
          <label className="block"><span className="label">الغرفة</span><select className="field" name="roomId"><option value="">كل الغرف</option>{b.rooms.map((r) => <option key={r.id} value={r.id}>{r.name}</option>)}</select></label>
          <label className="block"><span className="label">الإجراء</span><select className="field" name="action"><option value="remove">إخراج (يستطيع العودة)</option><option value="ban">حظر</option><option value="unban">فك الحظر</option></select></label><Hours label="مدة الحظر بالساعات (٠ = دائم)" /><Reason /></ActionForm></Card>}
        {may('content.moderate') && <Card title="حذف محتواه العام" note="لا يمكن التراجع عن هذا الحذف."><ActionForm action={eraseContent} submit="حذف نهائي" tone="danger" confirm="حذف المحتوى المختار نهائيًا؟">{hidden}
          <Check name="what" value="roomMessages">رسائله في الغرف ({num(b.counts.roomMessages)})</Check><Check name="what" value="tweets">منشوراته ({num(b.counts.tweets)})</Check><Check name="what" value="comments">تعليقاته ({num(b.counts.comments)})</Check><Check name="what" value="stories">قصصه ({num(b.counts.stories)})</Check><Reason /></ActionForm></Card>}
      </div>}

      {tab === 'log' && <div className="grid items-start gap-4 lg:grid-cols-2">
        <Card title="الأجهزة"><ul className="divide-y divide-line text-sm">{d.devices.map((x) => <li key={x.id} className="py-3"><p className="flex justify-between gap-3"><span>{x.name || x.platform}{x.revoked && <span className="ms-2 text-dim">(خرج)</span>}</span><span className="text-dim">{dateTime(x.lastUsedAt)}</span></p>
          {!x.revoked && may('users.moderate') && <ActionForm action={revokeDevice} submit="إخراج" tone="danger" className="mt-2 flex flex-wrap items-center gap-2">{hidden}<input type="hidden" name="deviceId" value={x.id} /><input className="field w-44" name="reason" required minLength={3} placeholder="السبب" aria-label="السبب" /></ActionForm>}</li>)}</ul>
          {may('users.moderate') && <div className="mt-4 border-t border-line pt-4"><ActionForm action={revokeSessions} submit="تسجيل خروجه من كل الأجهزة" tone="danger" confirm="إنهاء كل جلسات هذا المستخدم؟">{hidden}<Reason /></ActionForm></div>}</Card>
        <Card title="إجراءات الإدارة عليه">{d.history.length ? <ul className="divide-y divide-line text-sm">{d.history.map((h) => <li key={h.id} className="py-3"><p className="flex justify-between gap-3"><strong className="font-medium">{ACTIONS[h.action] ?? h.action}</strong><span className="text-dim">{dateTime(h.createdAt)}</span></p><p className="text-dim">{h.reason} <span dir="ltr">{h.admin}</span></p></li>)}</ul> : <p className="text-sm text-dim">لم يُتخذ أي إجراء.</p>}{allowed(admin, 'audit.read') && <Link className="mt-3 inline-block text-sm text-accent-text" href="/audit">كل السجل</Link>}</Card>
      </div>}
    </>
  );
}
