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
const STATUS: Record<string, string> = { pending: 'معلقة', completed: 'مكتملة', refunded: 'مستردة', failed: 'فشلت' };
const Person = ({ user }: { user: Who }) => (user ? <Link className="text-accent-text" href={`/users/${user.id}`}><bdi>{user.displayName}</bdi></Link> : <>حساب محذوف</>);
const Head = ({ cells }: { cells: string[] }) => <thead className="border-b border-line text-dim"><tr>{cells.map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr></thead>;

export default async function Finance({ searchParams }: { searchParams: Promise<{ view?: string; type?: string; status?: string; cursor?: string }> }) {
  const admin = await requirePermission('wallet.read');
  const { view = 'ledger', type, status, cursor } = await searchParams;
  const wrong = await api<{ user: string; ledger: number; wallet: number }[]>('/admin/wallet/reconcile');
  const ledger = view === 'ledger' ? await api<Page<Entry>>(`/admin/wallet/transactions${query({ type, cursor, limit: '50' })}`) : null;
  const payments = view === 'payments' ? await api<Page<Payment>>(`/admin/payments${query({ status, cursor, limit: '50' })}`) : null;
  return (
    <>
      <Title side={<Tabs current={view} items={[{ key: 'ledger', label: 'حركة الكوينز', href: '/finance' }, { key: 'payments', label: 'المدفوعات', href: '/finance?view=payments' }]} />}>المالية</Title>
      <p className={`panel mb-4 px-5 py-4 ${wrong.length ? 'text-danger' : 'text-good'}`}>{wrong.length ? `${num(wrong.length)} محفظة لا تطابق الدفتر. راجعها قبل أي عملية أخرى.` : 'كل المحافظ مطابقة لدفتر الحركات.'}</p>
      {allowed(admin, 'wallet.adjust') && <section className="panel mb-4 p-5"><h2 className="mb-1 text-lg">شحن كوينز لمستخدم</h2><p className="mb-3 text-sm text-dim">لمن دفع خارج التطبيق. يُسجَّل في دفتر الحركات باسمك، ويصل للمستخدم إشعار.</p><ChargeForm keyId={crypto.randomUUID()} /></section>}
      {ledger && <>
        <form className="mb-4 flex gap-2"><select className="field w-auto" name="type" defaultValue={type ?? ''} aria-label="نوع الحركة"><option value="">كل الحركات</option>{Object.entries(LEDGER).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select><button className="btn">تصفية</button></form>
        {ledger.items.length === 0 ? <Empty>لا توجد حركات.</Empty> : <div className="panel overflow-x-auto"><table className="w-full min-w-160 text-sm"><Head cells={['المستخدم', 'الحركة', 'المبلغ', 'الرصيد بعدها', 'الوقت']} /><tbody className="divide-y divide-line">{ledger.items.map((e) => <tr key={e.id}><td className="px-4 py-3"><Person user={e.user} /></td><td className="px-4 py-3">{LEDGER[e.type]}{e.note && <span className="block text-xs text-dim">{e.note}</span>}</td><td className={`px-4 py-3 tabular-nums ${e.amount < 0 ? 'text-danger' : 'text-good'}`}><span dir="ltr">{num(e.amount)}</span></td><td className="px-4 py-3 tabular-nums">{num(e.balanceAfter)}</td><td className="px-4 py-3 text-dim">{dateTime(e.createdAt)}</td></tr>)}</tbody></table></div>}
        <Pager next={ledger.nextCursor} params={{ view, type, cursor }} path="/finance" /></>}
      {payments && <>
        {payments.items.length === 0 ? <Empty>لا توجد مدفوعات بعد.</Empty> : <div className="panel overflow-x-auto"><table className="w-full min-w-180 text-sm"><Head cells={['المستخدم', 'المصدر', 'المبلغ', 'الحالة', 'الوقت', '']} /><tbody className="divide-y divide-line">{payments.items.map((p) => <tr key={p.id}><td className="px-4 py-3"><Person user={p.user} /></td><td className="px-4 py-3">{p.provider}<span dir="ltr" className="block text-xs text-dim">{p.providerId}</span></td><td className="px-4 py-3">{p.amountMinor !== null ? money(p.amountMinor, p.currency!) : p.sku}</td><td className="px-4 py-3">{STATUS[p.status]}</td><td className="px-4 py-3 text-dim">{dateTime(p.createdAt)}</td><td className="px-4 py-3">{p.status === 'completed' && allowed(admin, 'wallet.adjust') && <ActionForm action={refundPayment} submit="تسجيل استرداد" tone="danger" confirm="سحب الكوينز من المستخدم؟ نفّذ الاسترداد المالي عند مزود الدفع أولًا." className="flex gap-2"><input type="hidden" name="id" value={p.id} /><input className="field w-40" name="reason" required minLength={3} placeholder="السبب" aria-label="السبب" /></ActionForm>}</td></tr>)}</tbody></table></div>}
        <Pager next={payments.nextCursor} params={{ view, status, cursor }} path="/finance" /></>}
    </>
  );
}
