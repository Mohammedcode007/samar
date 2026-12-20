import { LiveRefresh } from '@/components/client';
import { ReportCard } from '@/components/report-card';
import { Empty, Pager, Tabs, Title } from '@/components/ui';
import { allowed, api, query, requirePermission, type Page, type Report } from '@/lib/api';

const TABS = [['open', 'مفتوحة'], ['actioned', 'تم الإجراء'], ['dismissed', 'بلا مخالفة']];
const EMPTY: Record<string, string> = { open: 'لا توجد بلاغات تنتظر المراجعة.', actioned: 'لم يُتخذ إجراء على أي بلاغ بعد.', dismissed: 'لم يُرفض أي بلاغ بعد.' };

export default async function Reports({ searchParams }: { searchParams: Promise<{ status?: string; cursor?: string }> }) {
  const admin = await requirePermission('reports.read');
  const p = await searchParams;
  const status = TABS.some(([k]) => k === p.status) ? p.status! : 'open';
  const { items, nextCursor } = await api<Page<Report>>(`/admin/reports${query({ status, cursor: p.cursor })}`);
  return (
    <>
      <LiveRefresh seconds={30} />
      <Title side={<Tabs current={status} items={TABS.map(([key, label]) => ({ key, label, href: `/reports?status=${key}` }))} />}>البلاغات</Title>
      {items.length ? <div className="space-y-3">{items.map((r) => <ReportCard key={r.id} report={r} canResolve={allowed(admin, 'reports.resolve')} />)}</div> : <Empty>{EMPTY[status]}</Empty>}
      <Pager next={nextCursor} params={{ status, cursor: p.cursor }} path="/reports" />
    </>
  );
}
