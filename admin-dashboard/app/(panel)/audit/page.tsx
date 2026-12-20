import { Empty, Pager, Title } from '@/components/ui';
import { api, query, requirePermission, type Audit, type Page } from '@/lib/api';
import { ACTIONS, dateTime } from '@/lib/format';

export default async function AuditPage({ searchParams }: { searchParams: Promise<{ action?: string; cursor?: string }> }) {
  await requirePermission('audit.read');
  const { action, cursor } = await searchParams;
  const { items, nextCursor } = await api<Page<Audit>>(`/admin/audit${query({ action, cursor, limit: '40' })}`);
  return (
    <>
      <Title side={<form className="flex gap-2"><select className="field w-auto" name="action" defaultValue={action ?? ''} aria-label="نوع الإجراء"><option value="">كل الإجراءات</option>{Object.entries(ACTIONS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select><button className="btn">تصفية</button></form>}>سجل الإدارة</Title>
      {items.length === 0 ? <Empty>لا توجد إجراءات من هذا النوع.</Empty> : (
        <ul className="panel divide-y divide-line">
          {items.map((a) => (
            <li key={a.id} className="px-5 py-4 text-sm">
              <p className="flex flex-wrap justify-between gap-2"><strong className="font-semibold">{ACTIONS[a.action] ?? (a.action.startsWith('catalog.') ? `الكتالوج: ${a.action.slice(8)}` : a.action)}</strong><time className="text-dim">{dateTime(a.createdAt)}</time></p>
              <p className="mt-1 text-dim"><span dir="ltr">{a.admin}</span>{a.reason && <>، السبب: <bdi>{a.reason}</bdi></>}</p>
              {(a.before || a.after) != null && <details className="mt-2"><summary className="cursor-pointer text-accent-text">التفاصيل</summary><pre dir="ltr" className="mt-2 overflow-x-auto rounded-lg bg-raised p-3 text-xs">{JSON.stringify({ before: a.before, after: a.after }, null, 2)}</pre></details>}
            </li>
          ))}
        </ul>
      )}
      <Pager next={nextCursor} params={{ action, cursor }} path="/audit" />
    </>
  );
}
