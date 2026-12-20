import Link from 'next/link';
import { redirect } from 'next/navigation';
import { DailyBars, LiveRefresh } from '@/components/client';
import { Tabs, Title } from '@/components/ui';
import { allowed, api, currentAdmin } from '@/lib/api';
import { money, num } from '@/lib/format';

type Stats = { totals: Record<'users' | 'online' | 'activeToday' | 'activeMonth' | 'privateMessages' | 'conversations' | 'friendships' | 'openReports' | 'banned', number>; series: { date: string; users: number; messages: number }[] };
const LABELS: [keyof Stats['totals'], string][] = [
  ['users', 'مستخدم مسجّل'], ['activeToday', 'نشط خلال ٢٤ ساعة'], ['activeMonth', 'نشط خلال ٣٠ يومًا'], ['privateMessages', 'رسالة خاصة'],
  ['conversations', 'محادثة'], ['friendships', 'صداقة'], ['banned', 'حساب محظور'],
];

const PLATFORM: [string, string][] = [['rooms', 'غرفة'], ['activeRooms', 'غرفة نشطة اليوم'], ['liveAudio', 'جلسة صوتية الآن'], ['groups', 'مجموعة'], ['activeStories', 'قصة نشطة'], ['tweets', 'منشور'], ['subscriptions', 'اشتراك نشط'], ['openTickets', 'تذكرة دعم مفتوحة'], ['purchasedCoins', 'كوينز مشتراة في المحافظ'], ['promoCoins', 'كوينز هدية في المحافظ'], ['roomMessages', 'رسالة غرف في ٣٠ يومًا'], ['groupMessages', 'رسالة مجموعات في ٣٠ يومًا'], ['gifts', 'هدية في ٣٠ يومًا'], ['storeSales', 'عملية متجر في ٣٠ يومًا'], ['boosts', 'تعزيز في ٣٠ يومًا']];

export default async function Overview({ searchParams }: { searchParams: Promise<{ days?: string }> }) {
  if (!allowed(await currentAdmin(), 'stats.read')) redirect('/support');
  const asked = (await searchParams).days ?? '';
  const days = ['7', '30', '90'].includes(asked) ? asked : '30';
  const { totals, series } = await api<Stats>(`/admin/stats?days=${days}`);
  const all = await api<{ now: Record<string, number>; period: Record<string, number>; revenue: { currency: string; provider: string; amountMinor: number }[] }>('/admin/platform/overview');
  return (
    <>
      <LiveRefresh seconds={15} />
      <Title side={<Tabs current={days} items={['7', '30', '90'].map((d) => ({ key: d, href: `/?days=${d}`, label: `${num(Number(d))} يومًا` }))} />}>نظرة عامة</Title>
      <div className="grid gap-4 lg:grid-cols-[18rem_1fr]">
        <section className="panel flex flex-col justify-between gap-8 p-5">
          <div>
            <p className="font-bold text-5xl leading-none text-accent-text tabular-nums">{num(totals.online)}</p>
            <p className="mt-3 text-dim">متصل الآن</p>
          </div>
          <Link href="/reports" className={`btn ${totals.openReports ? 'btn-primary' : ''}`}>{totals.openReports ? `${num(totals.openReports)} بلاغ ينتظر المراجعة` : 'لا توجد بلاغات مفتوحة'}</Link>
        </section>
        <dl className="panel grid grid-cols-2 gap-px overflow-hidden bg-line sm:grid-cols-4">
          {LABELS.map(([k, label]) => <div key={k} className="flex flex-col justify-end bg-panel p-4"><dd className="text-2xl font-semibold tabular-nums">{num(totals[k])}</dd><dt className="order-first mb-1 text-sm text-dim">{label}</dt></div>)}
          <div className="bg-panel" />
        </dl>
      </div>
      <dl className="panel mt-4 grid grid-cols-2 gap-px overflow-hidden bg-line sm:grid-cols-5">{PLATFORM.map(([k, label]) => <div key={k} className="bg-panel p-4"><dt className="mb-1 text-sm text-dim">{label}</dt><dd className="text-2xl font-semibold tabular-nums">{num(all.now[k] ?? all.period[k] ?? 0)}</dd></div>)}</dl>
      {all.revenue.length > 0 && <section className="panel mt-4 p-5"><h2 className="mb-3 text-lg">الإيراد خلال ٣٠ يومًا</h2><ul className="divide-y divide-line text-sm">{all.revenue.map((r) => <li key={r.provider + r.currency} className="flex justify-between py-2"><span>{r.provider}</span><strong>{money(r.amountMinor, r.currency)}</strong></li>)}</ul></section>}
      <div className="mt-4 grid gap-4 lg:grid-cols-2">
        <DailyBars key={`u${days}`} title="تسجيلات جديدة" data={series.map((s) => ({ date: s.date, value: s.users }))} />
        <DailyBars key={`m${days}`} title="رسائل خاصة" data={series.map((s) => ({ date: s.date, value: s.messages }))} />
      </div>
    </>
  );
}
