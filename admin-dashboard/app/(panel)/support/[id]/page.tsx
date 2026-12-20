import Link from 'next/link';
import { notFound } from 'next/navigation';
import { ActionForm, LiveRefresh } from '@/components/client';
import { ReplyBox } from '@/components/reply-box';
import { updateTicket } from '@/lib/actions';
import { ApiError, allowed, api, requirePermission } from '@/lib/api';
import { PRIORITY, dateTime, num } from '@/lib/format';
import type { Ticket } from '../page';

type Message = { id: string; from: 'user' | 'agent' | 'system'; agentName: string | null; text: string; internal: boolean; createdAt: string; media: { kind: string; url: string; name: string | null } | null };
export default async function TicketPage({ params }: { params: Promise<{ id: string }> }) {
  const admin = await requirePermission('support.read');
  const { id } = await params;
  const { ticket: t, messages, otherTyping } = await api<{ ticket: Ticket; messages: Message[]; otherTyping: boolean }>(`/admin/support/tickets/${id}`).catch((e) => { if (e instanceof ApiError && [400, 404].includes(e.status)) notFound(); throw e; });
  const replies = await api<{ id: string; title: string; text: string }[]>('/admin/support/replies');
  const agents = allowed(admin, 'support.manage') ? await api<{ agentId: string; name: string }[]>('/admin/support/performance') : null;
  return (
    <div className="grid items-start gap-4 lg:grid-cols-[1fr_18rem]">
      <LiveRefresh seconds={4} />
      <section className="panel min-w-0">
        <header className="border-b border-line p-5"><h1 className="text-2xl"><bdi>{t.subject}</bdi></h1><p className="text-sm text-dim"><span dir="ltr">{t.number}</span>{t.user && <>، <Link className="text-accent-text" href={`/users/${t.user.id}`}><bdi>{t.user.displayName}</bdi></Link></>}</p></header>
        <ol className="space-y-3 p-5">{messages.map((m) => (
          <li key={m.id} className={`w-fit max-w-[85%] rounded-xl px-4 py-3 text-sm ${m.internal ? 'border border-dashed border-line' : m.from === 'user' ? 'bg-raised' : 'ms-auto bg-accent text-accent-ink'}`}>
            <p className="mb-1 text-xs opacity-80">{m.internal ? `ملاحظة داخلية، ${m.agentName}` : m.from === 'user' ? t.user?.displayName : m.from === 'system' ? 'رد تلقائي' : m.agentName}، {dateTime(m.createdAt)}</p>
            <bdi className="whitespace-pre-wrap">{m.text}</bdi>{m.media && <a className="mt-2 block underline" href={m.media.url} target="_blank" rel="noreferrer">{m.media.kind === 'image' ? 'فتح الصورة' : m.media.name || 'فتح الملف'}</a>}
          </li>
        ))}</ol>
        {otherTyping && <p className="px-5 pb-3 text-sm text-dim">العميل يكتب الآن…</p>}
        {t.status !== 'closed' ? <ReplyBox id={t.id} replies={replies} /> : <p className="border-t border-line p-5 text-dim">التذكرة مغلقة.{t.rating && ` تقييم العميل: ${num(t.rating)} من ٥.`}</p>}
      </section>
      <section className="panel p-5">
        <ActionForm action={updateTicket} submit="حفظ" tone="plain"><input type="hidden" name="id" value={t.id} />
          <label className="block"><span className="label">الحالة</span><select className="field" name="status" defaultValue={t.status}><option value="open">تنتظر ردنا</option><option value="pending">تنتظر العميل</option><option value="closed">مغلقة</option></select></label>
          <label className="block"><span className="label">الأولوية</span><select className="field" name="priority" defaultValue={t.priority}>{Object.entries(PRIORITY).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
          {agents && <label className="block"><span className="label">المسؤول</span><select className="field" name="agentId" defaultValue={t.agent?.id ?? ''}><option value="">بلا مسؤول</option>{agents.map((a) => <option key={a.agentId} value={a.agentId}>{a.name}</option>)}</select></label>}
        </ActionForm>
        {!agents && !t.agent && <div className="mt-4"><ActionForm action={updateTicket} submit="استلام التذكرة"><input type="hidden" name="id" value={t.id} /><input type="hidden" name="agentId" value={admin.id} /></ActionForm></div>}
        <div className="mt-4 border-t border-line pt-4"><ActionForm action={updateTicket} submit="تصعيد للمدير" tone="danger" confirm="تصعيد التذكرة؟ ستصبح عاجلة وبلا مسؤول."><input type="hidden" name="id" value={t.id} /><input type="hidden" name="escalated" value="1" /></ActionForm></div>
      </section>
    </div>
  );
}
