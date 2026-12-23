import { ActionForm, LiveRefresh } from '@/components/client';
import { Empty, Title } from '@/components/ui';
import { endCall } from '@/lib/actions';
import { allowed, api, requirePermission } from '@/lib/api';
import { dateTime, num } from '@/lib/format';

type Card = { id: string; displayName: string } | null;
type Row = { id: string; caller: Card; callee: Card; status: string; video: boolean; answeredAt: string | null; endedAt: string | null; seconds: number; why: string | null; createdAt: string };
type Data = { items: Row[]; now: { voice: number; video: number }; today: { calls: number; video: number; minutes: number; missed: number } };
const STATUS: Record<string, string> = { ringing: 'بيرن', active: 'شغّالة', ended: 'خلصت', missed: 'فايتة', declined: 'اترفضت', cancelled: 'اتلغت' };
const WHY: Record<string, string> = { limit: 'وصلت لأقصى مدة', team: 'قفلها فريق الإدارة' };
const clock = (s: number) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;

export default async function CallsPage({ searchParams }: { searchParams: Promise<{ live?: string }> }) {
  const admin = await requirePermission('users.read');
  const live = (await searchParams).live === 'true';
  const [data, canEnd] = await Promise.all([api<Data>(`/admin/calls?live=${live}`), Promise.resolve(allowed(admin, 'users.moderate'))]);
  const stat = (label: string, value: number) => <div className="panel p-4"><p className="text-sm text-dim">{label}</p><p className="text-2xl font-bold">{num(value)}</p></div>;
  return (
    <div className="space-y-6">
      <Title>المكالمات</Title>
      <LiveRefresh seconds={8} />
      <p className="text-sm text-dim">بتشوف هنا مين كلّم مين وإمتى وقد إيه بس. الصوت والصورة مش بيتسجلوا ومحدش يقدر يشوفهم. التشغيل والإيقاف والجودة وأقصى عدد ومدة من <a className="underline" href="/settings#calls">الإعدادات ← المكالمات</a>.</p>
      <div className="grid grid-cols-2 gap-3 md:grid-cols-3 lg:grid-cols-6">
        {stat('صوت شغّالة دلوقتي', data.now.voice)}{stat('فيديو شغّالة دلوقتي', data.now.video)}
        {stat('مكالمات النهارده', data.today.calls)}{stat('منها فيديو', data.today.video)}{stat('دقايق النهارده', data.today.minutes)}{stat('فايتة النهارده', data.today.missed)}
      </div>
      <div className="flex gap-2 text-sm">
        <a className={`btn ${live ? '' : 'btn-primary'}`} href="/calls">آخر 100</a>
        <a className={`btn ${live ? 'btn-primary' : ''}`} href="/calls?live=true">الشغّالة دلوقتي بس</a>
      </div>
      {data.items.length === 0 ? <Empty>مفيش مكالمات.</Empty> : (
        <ul className="panel divide-y divide-line">
          {data.items.map((c) => (
            <li key={c.id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-3 text-sm">
              <div className="space-y-1">
                <p className="font-medium">{c.video ? '📹' : '📞'} <bdi>{c.caller?.displayName ?? '—'}</bdi> ← <bdi>{c.callee?.displayName ?? '—'}</bdi></p>
                <p className="text-dim">{dateTime(c.createdAt)} · {STATUS[c.status] ?? c.status}{c.seconds ? ` · ${clock(c.seconds)}` : ''}{c.why ? ` · ${WHY[c.why] ?? c.why}` : ''}</p>
              </div>
              {canEnd && ['ringing', 'active'].includes(c.status) && (
                <ActionForm action={endCall} submit="اقفلها" tone="danger" confirm="المكالمة هتتقفل عند الاتنين دلوقتي. متأكد؟" className="flex items-center gap-2">
                  <input type="hidden" name="id" value={c.id} />
                  <input className="field w-48" name="reason" placeholder="السبب (بيتسجل)" minLength={3} />
                </ActionForm>
              )}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
