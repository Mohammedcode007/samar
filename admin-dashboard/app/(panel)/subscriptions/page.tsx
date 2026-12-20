import Link from 'next/link';
import { Empty, Pager, Tabs, Title } from '@/components/ui';
import { api, query, requirePermission, type Page } from '@/lib/api';
import { dateTime } from '@/lib/format';

type Sub = { tier: string; nameAr: string; status: string; source: string; autoRenew: boolean; expiresAt: string; user: { id: string; displayName: string } | null };
const TABS = [['active', 'نشطة'], ['grace', 'في فترة السماح'], ['expired', 'منتهية']];
const SOURCE: Record<string, string> = { coins: 'كوينز', google: 'Google Play', apple: 'App Store', web: 'الويب', admin: 'منحة من الإدارة' };
export default async function Subscriptions({ searchParams }: { searchParams: Promise<{ status?: string; cursor?: string }> }) {
  await requirePermission('subscriptions.manage');
  const p = await searchParams; const status = TABS.some(([k]) => k === p.status) ? p.status! : 'active';
  const { items, nextCursor } = await api<Page<Sub>>(`/admin/subscriptions${query({ status, cursor: p.cursor })}`);
  return (
    <>
      <Title side={<Tabs current={status} items={TABS.map(([key, label]) => ({ key, label, href: `/subscriptions?status=${key}` }))} />}>الاشتراكات</Title>
      <p className="mb-4 text-dim">الأسعار والمزايا من <Link className="text-accent-text underline underline-offset-4" href="/catalog/plans">خطط الاشتراك</Link>. لمنح اشتراك افتح صفحة المستخدم.</p>
      {items.length === 0 ? <Empty>لا توجد اشتراكات هنا.</Empty> : <ul className="panel divide-y divide-line">{items.map((s, i) => <li key={i} className="flex flex-wrap justify-between gap-3 px-5 py-4 text-sm"><span>{s.user ? <Link className="text-accent-text" href={`/users/${s.user.id}`}><bdi>{s.user.displayName}</bdi></Link> : 'حساب محذوف'}</span><strong className="font-medium">{s.nameAr}</strong><span className="text-dim">{SOURCE[s.source]}{s.autoRenew && '، يتجدد تلقائيًا'}</span><span className="text-dim">ينتهي {dateTime(s.expiresAt)}</span></li>)}</ul>}
      <Pager next={nextCursor} params={{ status, cursor: p.cursor }} path="/subscriptions" />
    </>
  );
}
