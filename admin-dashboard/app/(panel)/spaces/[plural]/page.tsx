import Link from 'next/link';
import { notFound } from 'next/navigation';
import { ActionForm } from '@/components/client';
import { Avatar, Empty, Pager, Title } from '@/components/ui';
import { changeSpace } from '@/lib/actions';
import { allowed, api, query, requirePermission, type Page } from '@/lib/api';
import { dateTime, num } from '@/lib/format';

type Space = { id: string; name: string; description: string; imageUrl: string | null; memberCount: number; maxMembers: number; joinMode: string; locked: boolean; openReports: number; lastMessageAt: string; owner: { id: string; displayName: string; publicId: string } | null; featured?: boolean; boostedUntil?: string | null; audioLive?: boolean };
const JOIN: Record<string, string> = { open: 'مفتوحة', approval: 'بموافقة', invite: 'بدعوة' };

export default async function Spaces({ params, searchParams }: { params: Promise<{ plural: string }>; searchParams: Promise<{ q?: string; status?: string; cursor?: string; only?: string }> }) {
  const admin = await requirePermission('spaces.read');
  const { plural } = await params;
  if (!['rooms', 'groups'].includes(plural)) notFound();
  const isRoom = plural === 'rooms';
  const { q, status, cursor, only } = await searchParams;
  const { items, nextCursor } = await api<Page<Space>>(`/admin/platform/${plural}${query({ q, status, cursor, ...(isRoom && only === 'live' && { live: 'true' }), ...(isRoom && only === 'boosted' && { boosted: 'true' }) })}`);
  const manage = allowed(admin, 'spaces.manage');
  return (
    <>
      <Title>{isRoom ? 'الغرف العامة' : 'المجموعات الخاصة'}</Title>
      {!isRoom && <p className="mb-4 text-dim">تظهر هنا بيانات المجموعة فقط. رسائلها لا يراها إلا أعضاؤها، أو الفريق عند وجود بلاغ عليها.</p>}
      <form className="mb-4 flex flex-wrap gap-2">
        <input className="field max-w-sm flex-1" name="q" defaultValue={q} placeholder="اسم الغرفة أو المجموعة" aria-label="بحث بالاسم" />
        {isRoom && <select className="field w-auto" name="only" defaultValue={only ?? ''} aria-label="تصفية"><option value="">الكل</option><option value="live">صوت مباشر الآن</option><option value="boosted">معززة الآن</option></select>}
        <select className="field w-auto" name="status" defaultValue={status ?? 'active'} aria-label="الحالة"><option value="active">نشطة</option><option value="removed">محذوفة</option></select><button className="btn btn-primary">بحث</button>
      </form>
      {items.length === 0 ? <Empty>لا توجد نتائج.</Empty> : (
        <ul className="panel divide-y divide-line">
          {items.map((s) => (
            <li key={s.id}><details>
              <summary className="flex cursor-pointer flex-wrap items-center gap-3 px-5 py-3 hover:bg-raised">
                <Avatar name={s.name} url={s.imageUrl} /><span className="min-w-0 flex-1"><bdi className="block truncate font-medium">{s.name}</bdi><span className="text-xs text-dim">{num(s.memberCount)} من {num(s.maxMembers)} عضو، {JOIN[s.joinMode]}</span></span>
                <span className="flex flex-wrap gap-3 text-sm">{s.audioLive && <span className="text-good">صوت مباشر</span>}{s.boostedUntil && <span className="text-accent-text">معززة</span>}{s.featured && <span className="text-accent-text">مميزة</span>}{s.locked && <span className="text-dim">مغلقة</span>}{s.openReports > 0 && <span className="text-danger">{num(s.openReports)} بلاغ</span>}</span>
              </summary>
              <div className="space-y-4 border-t border-line p-5 text-sm">
                {s.description && <p><bdi>{s.description}</bdi></p>}
                <p className="text-dim">المالك: {s.owner ? <Link className="text-accent-text underline underline-offset-4" href={`/users/${s.owner.id}`}><bdi>{s.owner.displayName}</bdi></Link> : 'حساب محذوف'}، آخر نشاط {dateTime(s.lastMessageAt)}{s.boostedUntil && `، التعزيز حتى ${dateTime(s.boostedUntil)}`}</p>
                {manage && status !== 'removed' && (
                  <ActionForm action={changeSpace} submit="تنفيذ" confirm="تنفيذ هذا الإجراء؟" className="flex flex-wrap items-end gap-2">
                    <input type="hidden" name="plural" value={plural} /><input type="hidden" name="id" value={s.id} />
                    <label><span className="label">الإجراء</span><select className="field w-auto" name="action">{isRoom && <option value={s.featured ? 'unfeatured' : 'featured'}>{s.featured ? 'إلغاء التمييز' : 'تمييز الغرفة'}</option>}<option value={s.locked ? 'unlocked' : 'locked'}>{s.locked ? 'فتح' : 'إغلاق مؤقت'}</option>{s.boostedUntil && <option value="stopBoost">إيقاف التعزيز</option>}{s.audioLive && <option value="endAudio">إنهاء الصوت</option>}<option value="owner">نقل الملكية</option><option value="remove">حذف نهائي</option></select></label>
                    <label><span className="label">رقم المالك الجديد (للنقل فقط)</span><input className="field" name="ownerId" dir="ltr" /></label><label className="flex-1"><span className="label">السبب</span><input className="field" name="reason" required minLength={3} /></label>
                  </ActionForm>
                )}
              </div>
            </details></li>
          ))}
        </ul>
      )}
      <Pager next={nextCursor} params={{ q, status, only, cursor }} path={`/spaces/${plural}`} />
    </>
  );
}
