import Link from 'next/link';
import type { ReactNode } from 'react';
import { ActionForm, LiveRefresh } from '@/components/client';
import { Empty, Pager, Tabs, Title } from '@/components/ui';
import { changeFamily, decidePayout, decideReferral, stopGame } from '@/lib/actions';
import { allowed, api, query, requirePermission, type Admin, type Page } from '@/lib/api';
import { GAMES, dateTime, money, num } from '@/lib/format';

type Who = { id: string; displayName: string; publicId?: string } | null;
const Person = ({ user }: { user: Who }) => (user ? <Link className="text-accent-text" href={`/users/${user.id}`}><bdi>{user.displayName}</bdi></Link> : <>حساب محذوف</>);
const Stat = ({ label, value }: { label: string; value: number }) => <div className="panel px-4 py-3"><p className="text-xl font-bold tabular-nums">{num(value)}</p><p className="text-sm text-dim">{label}</p></div>;
const Reason = ({ name = 'reason', label = 'السبب (يُحفظ في السجل)' }) => <label className="block"><span className="label">{label}</span><input className="field" name={name} required minLength={3} maxLength={300} /></label>;
const Row = ({ summary, children }: { summary: ReactNode; children: ReactNode }) => <li><details><summary className="flex cursor-pointer flex-wrap items-center justify-between gap-3 px-5 py-3 text-sm hover:bg-raised">{summary}</summary><div className="border-t border-line p-5">{children}</div></details></li>;

async function Games({ may }: { may: boolean }) {
  const d = await api<{ live: { id: string; game: string; status: string; players: number; rooms: { id: string; name: string }[]; host: Who; createdAt: string }[]; battles: number; week: { game: string; games: number; people: number }[]; rooms: { id: string; name: string; plays: number }[] }>('/admin/games');
  return (
    <div className="space-y-5">
      <LiveRefresh seconds={10} />
      <div className="grid gap-3 sm:grid-cols-3"><Stat label="ألعاب مفتوحة الآن" value={d.live.length} /><Stat label="تحديات بين الغرف الآن" value={d.battles} /><Stat label="ألعاب في آخر ٧ أيام" value={d.week.reduce((a, w) => a + w.games, 0)} /></div>
      <section><h2 className="mb-3 text-lg">الآن</h2>
        {d.live.length === 0 ? <Empty>لا توجد ألعاب الآن.</Empty> : <ul className="panel divide-y divide-line">{d.live.map((g) => <Row key={g.id} summary={<><strong className="font-medium">{GAMES[g.game]}</strong><bdi>{g.rooms.map((r) => r.name).join(' ضد ')}</bdi><span className="text-dim">{g.status === 'lobby' ? 'تنتظر اللاعبين' : 'تُلعب'}، {num(g.players)} لاعب</span><span className="text-dim">{dateTime(g.createdAt)}</span></>}><p className="mb-3 text-sm">فتحها: <Person user={g.host} /></p>{may && <ActionForm action={stopGame} submit="إيقاف اللعبة" tone="danger"><input type="hidden" name="id" value={g.id} /><Reason /></ActionForm>}</Row>)}</ul>}
      </section>
      <div className="grid items-start gap-4 lg:grid-cols-2">
        <section className="panel overflow-x-auto"><h2 className="px-5 pt-4 text-lg">آخر ٧ أيام</h2><table className="w-full text-sm"><thead className="border-b border-line text-dim"><tr>{['اللعبة', 'مرات اللعب', 'أشخاص'].map((h) => <th key={h} className="px-5 py-3 text-start font-medium">{h}</th>)}</tr></thead><tbody className="divide-y divide-line">{d.week.map((w) => <tr key={w.game}><td className="px-5 py-3">{GAMES[w.game]}</td><td className="px-5 py-3 tabular-nums">{num(w.games)}</td><td className="px-5 py-3 tabular-nums">{num(w.people)}</td></tr>)}</tbody></table></section>
        <section className="panel p-5"><h2 className="mb-3 text-lg">أكثر الغرف لعبًا</h2>{d.rooms.length === 0 ? <p className="text-dim">لا توجد بعد.</p> : <ol className="space-y-2 text-sm">{d.rooms.map((r) => <li key={r.id} className="flex justify-between gap-3"><bdi className="truncate">{r.name}</bdi><span className="tabular-nums text-dim">{num(r.plays)}</span></li>)}</ol>}</section>
      </div>
      <p className="text-sm text-dim">تشغيل كل لعبة أو إيقافها من <Link className="text-accent-text" href="/settings">الإعدادات</Link>، والأسئلة من <Link className="text-accent-text" href="/catalog/quiz-questions">أسئلة المسابقة</Link>، والكلمات من <Link className="text-accent-text" href="/catalog/secret-words">كلمات كلمة السر</Link>.</p>
    </div>
  );
}

const STATUS: [string, string][] = [['', 'الكل'], ['review', 'تنتظر المراجعة'], ['joined', 'سجّلوا'], ['active', 'نشطون'], ['rejected', 'مرفوضة']];
const WHY: Record<string, string> = { same_network: 'نفس شبكة صاحب الرابط', too_many: 'تجاوز الحد اليومي' };
async function Invites({ p, may }: { p: Params; may: boolean }) {
  const d = await api<Page<{ id: string; inviter: Who; friend: Who; status: string; why: string | null; coins: number; ip: string | null; createdAt: string }> & { totals: Record<string, number>; apk: boolean }>(`/admin/referrals${query({ status: p.status, userId: p.user, cursor: p.cursor, limit: '50' })}`);
  return (
    <div className="space-y-5">
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-6"><Stat label="زيارات الروابط" value={d.totals.visits} /><Stat label="ضغطوا تحميل" value={d.totals.downloads} /><Stat label="سجّلوا" value={d.totals.joined} /><Stat label="نشطون" value={d.totals.active} /><Stat label="للمراجعة" value={d.totals.review} /><Stat label="كوينز دُفعت" value={d.totals.coins} /></div>
      {!d.apk && <p className="panel px-5 py-4 text-sm">لا يوجد ملف تحميل على الخادم بعد. شغّل <code dir="ltr">4-make-apk.bat</code> ليصنعه، أو ضع رابط المتجر في <Link className="text-accent-text" href="/settings">الإعدادات ← روابط الدعوة</Link>.</p>}
      <Tabs current={p.status ?? ''} items={STATUS.map(([key, label]) => ({ key, label, href: `/play${query({ view: 'invites', status: key, user: p.user })}` }))} />
      {d.items.length === 0 ? <Empty>لا توجد دعوات هنا.</Empty> : <ul className="panel divide-y divide-line">{d.items.map((r) => (
        <Row key={r.id} summary={<><span><Person user={r.inviter} /> دعا <Person user={r.friend} /></span><span className={r.status === 'review' ? 'text-danger' : r.status === 'active' ? 'text-good' : 'text-dim'}>{STATUS.find(([k]) => k === r.status)?.[1]}{r.why && `: ${WHY[r.why]}`}</span><span className="tabular-nums">{num(r.coins)} كوين</span><span className="text-dim">{dateTime(r.createdAt)}</span></>}>
          <p className="mb-3 text-sm text-dim">الشبكة: <span dir="ltr">{r.ip ?? 'غير معروفة'}</span>. <Link className="text-accent-text" href={`/play?view=invites&user=${r.inviter?.id}`}>كل دعوات هذا الشخص</Link></p>
          {may && r.status !== 'active' && <ActionForm action={decideReferral} submit="حفظ القرار" tone="plain"><input type="hidden" name="id" value={r.id} /><select className="field" name="decision" aria-label="القرار" defaultValue={r.status === 'joined' ? 'reject' : 'accept'}>{r.status !== 'joined' && <option value="accept">قبول ودفع المكافأة</option>}{r.status !== 'rejected' && <option value="reject">رفض</option>}</select><Reason /></ActionForm>}
        </Row>))}</ul>}
      <Pager next={d.nextCursor} params={{ view: 'invites', status: p.status, user: p.user, cursor: p.cursor }} path="/play" />
    </div>
  );
}

async function Payouts({ p }: { p: Params }) {
  const status = ['paid', 'rejected'].includes(p.status ?? '') ? p.status! : 'pending';
  const d = await api<Page<{ id: string; user: Who; coins: number; amountMinor: number; currency: string; method: string; details: string; status: string; note: string; createdAt: string }> & { owed: number }>(`/admin/earnings/payouts${query({ status, cursor: p.cursor, limit: '50' })}`);
  return (
    <div className="space-y-5">
      <p className="text-dim">أرباح لم تُصرف عند كل المنشئين: <strong className="text-ink">{num(d.owed)}</strong> كوين. التحويل نفسه يتم خارج البرنامج، وهنا تسجّل نتيجته.</p>
      <Tabs current={status} items={[['pending', 'تنتظر'], ['paid', 'حُوّلت'], ['rejected', 'رُفضت']].map(([key, label]) => ({ key, label, href: `/play?view=payouts&status=${key}` }))} />
      {d.items.length === 0 ? <Empty>لا توجد طلبات هنا.</Empty> : <ul className="panel divide-y divide-line">{d.items.map((x) => (
        <Row key={x.id} summary={<><Person user={x.user} /><strong className="font-medium">{money(x.amountMinor, x.currency)}</strong><span className="text-dim">{num(x.coins)} كوين</span><span className="text-dim">{dateTime(x.createdAt)}</span></>}>
          <p className="mb-3 text-sm">{x.method}{x.details && <>: <bdi className="font-medium">{x.details}</bdi></>}{x.note && <span className="block text-dim">{x.note}</span>}</p>
          {status === 'pending' && <ActionForm action={decidePayout} submit="حفظ" confirm="حفظ نتيجة هذا الطلب؟ لا يمكن تغييرها."><input type="hidden" name="id" value={x.id} /><select className="field" name="decision" aria-label="النتيجة"><option value="paid">تم التحويل</option><option value="reject">رفض وإرجاع الرصيد</option></select><Reason name="note" label="ملاحظة تظهر للمستخدم (رقم العملية أو سبب الرفض)" /></ActionForm>}
        </Row>))}</ul>}
      <Pager next={d.nextCursor} params={{ view: 'payouts', status, cursor: p.cursor }} path="/play" />
    </div>
  );
}

async function Families({ p, may }: { p: Params; may: boolean }) {
  const rows = await api<{ id: string; name: string; tag: string; about: string; members: number; maxMembers: number; level: number; points: number; week: number; ownerId: string }[]>(`/admin/families${query({ q: p.q })}`);
  return (
    <div className="space-y-4">
      <form className="flex gap-2"><input type="hidden" name="view" value="families" /><input className="field max-w-xs" name="q" defaultValue={p.q} placeholder="اسم العائلة" aria-label="اسم العائلة" /><button className="btn">بحث</button></form>
      {rows.length === 0 ? <Empty>لا توجد عائلات.</Empty> : <ul className="panel divide-y divide-line">{rows.map((f) => (
        <Row key={f.id} summary={<><strong className="font-medium"><bdi>{f.name}</bdi> [{f.tag}]</strong><span>مستوى {num(f.level)}</span><span className="text-dim">{num(f.members)} من {num(f.maxMembers)} عضو</span><span className="text-dim">{num(f.week)} نقطة هذا الأسبوع</span></>}>
          <p className="mb-4 text-sm">{f.about || 'بدون وصف'}. <Link className="text-accent-text" href={`/users/${f.ownerId}`}>صفحة القائد</Link></p>
          {may && <div className="grid items-start gap-6 lg:grid-cols-2">
            <ActionForm action={changeFamily} submit="حفظ" tone="plain"><input type="hidden" name="id" value={f.id} /><label className="block"><span className="label">اسم جديد (فارغ = كما هو)</span><input className="field" name="name" maxLength={30} /></label><label className="block"><span className="label">وسم جديد (فارغ = كما هو)</span><input className="field" name="tag" maxLength={5} /></label><label className="block"><span className="label">أقصى عدد أعضاء</span><input className="field" type="number" name="maxMembers" min={1} defaultValue={f.maxMembers} /></label><label className="flex items-center gap-2 text-sm"><input type="checkbox" name="clearAbout" className="accent-accent" />مسح الوصف</label><Reason /></ActionForm>
            <ActionForm action={changeFamily} submit="حل العائلة" tone="danger" confirm="حل هذه العائلة وإخراج كل أعضائها؟ لا يمكن التراجع."><input type="hidden" name="id" value={f.id} /><input type="hidden" name="end" value="1" /><Reason /></ActionForm>
          </div>}
        </Row>))}</ul>}
    </div>
  );
}

type Params = { view?: string; status?: string; user?: string; cursor?: string; q?: string };
export default async function Play({ searchParams }: { searchParams: Promise<Params> }) {
  const admin: Admin = await requirePermission('spaces.read');
  const p = await searchParams;
  const tabs = [{ key: 'games', label: 'الألعاب', show: true }, { key: 'invites', label: 'الدعوات', show: allowed(admin, 'wallet.read') }, { key: 'families', label: 'العائلات', show: true }, { key: 'payouts', label: 'طلبات الأرباح', show: allowed(admin, 'wallet.adjust') }].filter((t) => t.show);
  const view = tabs.some((t) => t.key === p.view) ? p.view! : 'games';
  return (
    <>
      <Title side={<Tabs current={view} items={tabs.map((t) => ({ ...t, href: `/play?view=${t.key}` }))} />}>الألعاب والدعوات</Title>
      {view === 'games' && <Games may={allowed(admin, 'spaces.manage')} />}
      {view === 'invites' && <Invites p={p} may={allowed(admin, 'wallet.adjust')} />}
      {view === 'families' && <Families p={p} may={allowed(admin, 'spaces.manage')} />}
      {view === 'payouts' && <Payouts p={p} />}
    </>
  );
}
