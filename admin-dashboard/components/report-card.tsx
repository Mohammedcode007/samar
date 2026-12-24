import Link from 'next/link';
import { ActionForm } from './client';
import { removeContent, resolveReport } from '@/lib/actions';
import type { Report } from '@/lib/api';
import { REASONS, dateTime } from '@/lib/format';

const TARGET: Record<string, string> = { user: 'حساب', message: 'رسالة خاصة', room: 'غرفة', group: 'مجموعة', room_message: 'رسالة في غرفة', group_message: 'رسالة في مجموعة', story: 'قصة', tweet: 'منشور', comment: 'تعليق' };
const REMOVABLE = ['room_message', 'group_message', 'story', 'tweet', 'comment'];

export function ReportCard({ report: r, canResolve }: { report: Report; canResolve: boolean }) {
  return (
    <article className="panel p-5">
      <header className="flex flex-wrap items-baseline justify-between gap-2">
        <h3 className="font-semibold">{REASONS[r.reason]}، {TARGET[r.targetType]} {r.reported && <>ضد <Link className="text-accent-text underline underline-offset-4" href={`/users/${r.reported.id}`}><bdi>{r.reported.displayName}</bdi></Link></>}</h3>
        <time className="text-sm text-dim">{dateTime(r.createdAt)}</time>
      </header>
      <blockquote className="mt-3 rounded-lg bg-raised px-4 py-3 text-sm">
        <bdi className="whitespace-pre-wrap">{r.targetType !== 'user' ? r.snapshot?.text || `محتوى من نوع ${r.snapshot?.type ?? r.targetType}` : `${r.snapshot?.displayName ?? ''}\n${r.snapshot?.bio ?? ''}`.trim()}</bdi>
      </blockquote>
      {r.snapshot?.encrypted && (
        <p className={`mt-2 text-sm ${r.snapshot.verified ? 'text-dim' : 'text-danger'}`}>
          {r.snapshot.verified
            ? '🔒 رسالة خاصة متشفرة: اتفتحت بمفتاح بعته المُبلِّغ، والسيرفر اتأكد إن ده بالظبط اللي اتبعت.'
            : '🔒 رسالة خاصة متشفرة ومفيش مفتاح صحيح مع البلاغ، فمش ممكن نقرأها. بص على باقي تصرفات الحساب.'}
        </p>
      )}
      {r.details && <p className="mt-3 text-sm"><bdi>{r.details}</bdi></p>}
      <p className="mt-2 text-sm text-dim">أبلغ عنه <bdi>{r.reporter?.displayName ?? 'حساب محذوف'}</bdi></p>
      {r.status === 'open' && canResolve && (
        <ActionForm action={resolveReport} submit="إغلاق البلاغ" className="mt-4 flex flex-wrap items-center gap-2">
          <input type="hidden" name="id" value={r.id} />
          <select className="field w-auto" name="status" aria-label="القرار"><option value="actioned">تم اتخاذ إجراء</option><option value="dismissed">لا توجد مخالفة</option></select>
          <input className="field min-w-40 flex-1" name="note" placeholder="ملاحظة للفريق" aria-label="ملاحظة للفريق" />
        </ActionForm>
      )}
      {r.status === 'open' && canResolve && REMOVABLE.includes(r.targetType) && r.targetId && <ActionForm action={removeContent} submit="حذف المحتوى" tone="danger" confirm="حذف هذا المحتوى من التطبيق؟" className="mt-3"><input type="hidden" name="type" value={r.targetType} /><input type="hidden" name="id" value={r.targetId} /><input type="hidden" name="reason" value={`بلاغ: ${REASONS[r.reason]}`} /></ActionForm>}
      {r.status !== 'open' && <p className="mt-3 text-sm text-good">{r.status === 'actioned' ? 'تم اتخاذ إجراء' : 'لا توجد مخالفة'}{r.note && `: ${r.note}`}</p>}
    </article>
  );
}
