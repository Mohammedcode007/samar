import Link from 'next/link';
import { LiveRefresh } from '@/components/client';
import { Empty, Pager, Tabs, Title } from '@/components/ui';
import { allowed, api, query, requirePermission, type Page } from '@/lib/api';
import { PRIORITY, dateTime, num } from '@/lib/format';

export type Ticket = { id: string; number: string; category: string; subject: string; status: string; priority: string; escalated: boolean; unread: boolean; rating: number | null; agent: { id: string; name: string; online: boolean } | null; user: { id: string; displayName: string; publicId: string } | null; lastMessageAt: string };
type Agent = { agentId: string; name: string; online: boolean; tickets: number; closed: number; firstReplyMinutes: number | null; rating: number | null };
const TABS = [['open', 'تنتظر ردنا'], ['pending', 'تنتظر العميل'], ['closed', 'مغلقة']];

export default async function Support({ searchParams }: { searchParams: Promise<{ status?: string; mine?: string; cursor?: string }> }) {
  const admin = await requirePermission('support.read');
  const p = await searchParams;
  const status = TABS.some(([k]) => k === p.status) ? p.status! : 'open';
  const { items, nextCursor } = await api<Page<Ticket>>(`/admin/support/tickets${query({ status, mine: p.mine, cursor: p.cursor })}`);
  const agents = allowed(admin, 'support.manage') ? await api<Agent[]>('/admin/support/performance') : [];
  return (
    <>
      <LiveRefresh seconds={10} />
      <Title side={<Tabs current={status} items={TABS.map(([key, label]) => ({ key, label, href: `/support?status=${key}` }))} />}>الدعم الفني</Title>
      {items.length === 0 ? <Empty>لا توجد تذاكر هنا.</Empty> : (
        <ul className="panel divide-y divide-line">{items.map((t) => (
          <li key={t.id}><Link href={`/support/${t.id}`} className="flex flex-wrap items-center gap-3 px-5 py-4 hover:bg-raised">
            <span className={`size-2 shrink-0 rounded-full ${t.unread ? 'bg-accent' : 'bg-transparent'}`} aria-label={t.unread ? 'جديد' : undefined} />
            <span className="min-w-0 flex-1"><bdi className={`block truncate ${t.unread ? 'font-semibold' : ''}`}>{t.subject}</bdi><span className="text-xs text-dim"><bdi>{t.user?.displayName ?? 'حساب محذوف'}</bdi>، <span dir="ltr">{t.number}</span></span></span>
            <span className={`text-sm ${['high', 'urgent'].includes(t.priority) ? 'text-danger' : 'text-dim'}`}>{PRIORITY[t.priority]}</span><span className="text-sm text-dim">{t.agent?.name ?? 'بلا مسؤول'}</span><time className="text-sm text-dim">{dateTime(t.lastMessageAt)}</time>
          </Link></li>
        ))}</ul>
      )}
      <Pager next={nextCursor} params={{ status, mine: p.mine, cursor: p.cursor }} path="/support" />
      {agents.length > 0 && <section className="mt-8"><h2 className="mb-3 text-xl">أداء الفريق خلال ٣٠ يومًا</h2><div className="panel overflow-x-auto"><table className="w-full min-w-140 text-sm"><thead className="border-b border-line text-dim"><tr>{['الموظف', 'التذاكر', 'المغلقة', 'أول رد (دقيقة)', 'التقييم'].map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr></thead><tbody className="divide-y divide-line">{agents.map((a) => <tr key={a.agentId}><td className="px-4 py-3">{a.name}{a.online && <span className="ms-2 text-good">متصل</span>}</td><td className="px-4 py-3">{num(a.tickets)}</td><td className="px-4 py-3">{num(a.closed)}</td><td className="px-4 py-3">{a.firstReplyMinutes === null ? 'لا يوجد' : num(a.firstReplyMinutes)}</td><td className="px-4 py-3">{a.rating === null ? 'لا يوجد' : `${num(a.rating)} من ٥`}</td></tr>)}</tbody></table></div></section>}
    </>
  );
}
