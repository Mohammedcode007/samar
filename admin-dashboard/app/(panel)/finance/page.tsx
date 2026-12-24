import Link from 'next/link';
import { ActionForm } from '@/components/client';
import { Empty, Pager, Tabs, Title } from '@/components/ui';
import { ChargeForm } from '@/components/charge-form';
import { refundPayment } from '@/lib/actions';
import { allowed, api, query, requirePermission, type Page } from '@/lib/api';
import { LEDGER, dateTime, money, num } from '@/lib/format';

type Who = { id: string; displayName: string; publicId: string } | null;
type Entry = { id: string; type: string; amount: number; balanceAfter: number; note: string | null; createdAt: string; user: Who };
type Payment = { id: string; provider: string; providerId: string; status: string; sku: string | null; amountMinor: number | null; currency: string | null; createdAt: string; user: Who };
type Transfers = { items: { id: string; coins: number; rankName: string; ref: string; createdAt: string; agent: { id: string; username: string; displayName: string } | null; receiver: { id: string; username: string; displayName: string } | null }[]; total: { coins: number; count: number }; agents: { id: string; username: string; coins: number; count: number }[] };
const STATUS: Record<string, string> = { pending: 'معلقة', completed: 'مكتملة', refunded: 'مستردة', failed: 'فشلت' };
const Person = ({ user }: { user: Who }) => (user ? <Link className="text-accent-text" href={`/users/${user.id}`}><bdi>{user.displayName}</bdi></Link> : <>حساب محذوف</>);
const Head = ({ cells }: { cells: string[] }) => <thead className="border-b border-line text-dim"><tr>{cells.map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr></thead>;

export default async function Finance({ searchParams }: { searchParams: Promise<{ view?: string; type?: string; status?: string; cursor?: string; agent?: string; days?: string }> }) {
  const admin = await requirePermission('wallet.read');
  const { view = 'ledger', type, status, cursor, agent, days = '7' } = await searchParams;
  const wrong = await api<{ user: string; ledger: number; wallet: number }[]>('/admin/wallet/reconcile');
  const ledger = view === 'ledger' ? await api<Page<Entry>>(`/admin/wallet/transactions${query({ type, cursor, limit: '50' })}`) : null;
  const payments = view === 'payments' ? await api<Page<Payment>>(`/admin/payments${query({ status, cursor, limit: '50' })}`) : null;
  const transfers = view === 'agents' ? await api<Transfers>(`/admin/ranks/transfers${query({ agent, days, limit: '200' })}`) : null;
  return (
    <>
      <Title side={<Tabs current={view} items={[{ key: 'ledger', label: 'حركة الكوينز', href: '/finance' }, { key: 'payments', label: 'المدفوعات', href: '/finance?view=payments' }, { key: 'agents', label: 'تحويلات الوكلاء', href: '/finance?view=agents' }]} />}>المالية</Title>
      <p className={`panel mb-4 px-5 py-4 ${wrong.length ? 'text-danger' : 'text-good'}`}>{wrong.length ? `${num(wrong.length)} محفظة لا تطابق الدفتر. راجعها قبل أي عملية أخرى.` : 'كل المحافظ مطابقة لدفتر الحركات.'}</p>
      {allowed(admin, 'wallet.adjust') && <section className="panel mb-4 p-5"><h2 className="mb-1 text-lg">شحن كوينز لمستخدم</h2><p className="mb-3 text-sm text-dim">لمن دفع خارج التطبيق. يُسجَّل في دفتر الحركات باسمك، ويصل للمستخدم إشعار.</p><ChargeForm keyId={crypto.randomUUID()} /></section>}
      {ledger && <>
        <form className="mb-4 flex gap-2"><select className="field w-auto" name="type" defaultValue={type ?? ''} aria-label="نوع الحركة"><option value="">كل الحركات</option>{Object.entries(LEDGER).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select><button className="btn">تصفية</button></form>
        {ledger.items.length === 0 ? <Empty>لا توجد حركات.</Empty> : <div className="panel overflow-x-auto"><table className="w-full min-w-160 text-sm"><Head cells={['المستخدم', 'الحركة', 'المبلغ', 'الرصيد بعدها', 'الوقت']} /><tbody className="divide-y divide-line">{ledger.items.map((e) => <tr key={e.id}><td className="px-4 py-3"><Person user={e.user} /></td><td className="px-4 py-3">{LEDGER[e.type]}{e.note && <span className="block text-xs text-dim">{e.note}</span>}</td><td className={`px-4 py-3 tabular-nums ${e.amount < 0 ? 'text-danger' : 'text-good'}`}><span dir="ltr">{num(e.amount)}</span></td><td className="px-4 py-3 tabular-nums">{num(e.balanceAfter)}</td><td className="px-4 py-3 text-dim">{dateTime(e.createdAt)}</td></tr>)}</tbody></table></div>}
        <Pager next={ledger.nextCursor} params={{ view, type, cursor }} path="/finance" /></>}
      {transfers && <>
        <form className="mb-4 flex flex-wrap gap-2"><input type="hidden" name="view" value="agents" /><input className="field w-48" name="agent" defaultValue={agent ?? ''} placeholder="اسم مستخدم الوكيل" dir="ltr" aria-label="الوكيل" /><select className="field w-auto" name="days" defaultValue={days} aria-label="المدة">{[['1', 'النهارده'], ['7', 'آخر ٧ أيام'], ['30', 'آخر ٣٠ يوم'], ['90', 'آخر ٩٠ يوم']].map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select><button className="btn">عرض</button></form>
        <p className="panel mb-4 px-5 py-4">الإجمالي: <strong className="tabular-nums">{num(transfers.total.coins)}</strong> كوينز في {num(transfers.total.count)} تحويل. الحد اليومي لكل رتبة بيتظبط من الكتالوج ← الرتب.</p>
        {transfers.agents.length > 0 && <div className="panel mb-4 overflow-x-auto"><table className="w-full text-sm"><Head cells={['الوكيل', 'حوّل', 'عدد التحويلات']} /><tbody className="divide-y divide-line">{transfers.agents.map((a) => <tr key={a.id}><td className="px-4 py-3"><Link className="text-accent-text" href={`/users/${a.id}`} dir="ltr">@{a.username}</Link></td><td className="px-4 py-3 tabular-nums">{num(a.coins)}</td><td className="px-4 py-3 tabular-nums">{num(a.count)}</td></tr>)}</tbody></table></div>}
        {transfers.items.length === 0 ? <Empty>مفيش تحويلات في المدة دي.</Empty> : <div className="panel overflow-x-auto"><table className="w-full min-w-180 text-sm"><Head cells={['الوكيل', 'المستلم', 'المبلغ', 'الرتبة', 'رقم العملية', 'الوقت']} /><tbody className="divide-y divide-line">{transfers.items.map((t) => <tr key={t.id}><td className="px-4 py-3">{t.agent ? <Link className="text-accent-text" href={`/users/${t.agent.id}`}><bdi>{t.agent.displayName}</bdi></Link> : '—'}</td><td className="px-4 py-3">{t.receiver ? <Link className="text-accent-text" href={`/users/${t.receiver.id}`}><bdi>{t.receiver.displayName}</bdi> <span dir="ltr" className="text-dim">@{t.receiver.username}</span></Link> : '—'}</td><td className="px-4 py-3 tabular-nums text-good">{num(t.coins)}</td><td className="px-4 py-3">{t.rankName}</td><td className="px-4 py-3" dir="ltr">{t.ref}</td><td className="px-4 py-3 text-dim">{dateTime(t.createdAt)}</td></tr>)}</tbody></table></div>}
      </>}
      {payments && <>
        {payments.items.length === 0 ? <Empty>لا توجد مدفوعات بعد.</Empty> : <div className="panel overflow-x-auto"><table className="w-full min-w-180 text-sm"><Head cells={['المستخدم', 'المصدر', 'المبلغ', 'الحالة', 'الوقت', '']} /><tbody className="divide-y divide-line">{payments.items.map((p) => <tr key={p.id}><td className="px-4 py-3"><Person user={p.user} /></td><td className="px-4 py-3">{p.provider}<span dir="ltr" className="block text-xs text-dim">{p.providerId}</span></td><td className="px-4 py-3">{p.amountMinor !== null ? money(p.amountMinor, p.currency!) : p.sku}</td><td className="px-4 py-3">{STATUS[p.status]}</td><td className="px-4 py-3 text-dim">{dateTime(p.createdAt)}</td><td className="px-4 py-3">{p.status === 'completed' && allowed(admin, 'wallet.adjust') && <ActionForm action={refundPayment} submit="تسجيل استرداد" tone="danger" confirm="سحب الكوينز من المستخدم؟ نفّذ الاسترداد المالي عند مزود الدفع أولًا." className="flex gap-2"><input type="hidden" name="id" value={p.id} /><input className="field w-40" name="reason" required minLength={3} placeholder="السبب" aria-label="السبب" /></ActionForm>}</td></tr>)}</tbody></table></div>}
        <Pager next={payments.nextCursor} params={{ view, status, cursor }} path="/finance" /></>}
    </>
  );
}
