import { ActionForm, LiveRefresh } from '@/components/client';
import { Empty, Title } from '@/components/ui';
import { sendBroadcast } from '@/lib/actions';
import { api, requirePermission } from '@/lib/api';
import { dateTime, num } from '@/lib/format';

type Row = { id: string; target: 'users' | 'rooms'; title: string; text: string; lang: string; status: string; total: number; sent: number; byEmail: string | null; createdAt: string; finishedAt: string | null };
const STATUS: Record<string, string> = { sending: 'بيتبعت…', done: 'اتبعت', failed: 'وقف بسبب خطأ' };
const LANG: Record<string, string> = { all: 'الكل', ar: 'العربي بس', en: 'الإنجليزي بس' };

export default async function BroadcastPage() {
  await requirePermission('broadcast.send');
  const rows = await api<Row[]>('/admin/broadcasts');
  return (
    <div className="space-y-6">
      <Title>رسالة للكل</Title>
      {rows.some((r) => r.status === 'sending') && <LiveRefresh seconds={4} />}
      <section className="panel p-5">
        <ActionForm action={sendBroadcast} submit="ابعت" confirm="الرسالة هتوصل للكل ومش هينفع ترجع فيها. تبعت؟">
          <fieldset className="flex flex-wrap gap-4">
            <legend className="label">لمين؟</legend>
            <label className="flex items-center gap-2"><input type="radio" name="target" value="users" defaultChecked /> كل المستخدمين (إشعار وتنبيه على الموبايل)</label>
            <label className="flex items-center gap-2"><input type="radio" name="target" value="rooms" /> كل الغرف (بطاقة في نص الشات)</label>
          </fieldset>
          <label className="block"><span className="label">اللغة</span>
            <select className="field" name="lang" defaultValue="all">{Object.entries(LANG).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>
          </label>
          <label className="block"><span className="label">العنوان (اختياري)</span><input className="field" name="title" maxLength={80} /></label>
          <label className="block"><span className="label">الرسالة</span><textarea className="field min-h-28" name="text" required minLength={2} maxLength={1000} /></label>
          <p className="text-sm text-dim">اللي قافلين إشعارات «الإعلانات» من إعداداتهم مش هيوصلهم تنبيه على الموبايل، بس الرسالة هتفضل في قايمة إشعاراتهم. وكل رسالة بتتسجل في سجل الإدارة.</p>
        </ActionForm>
      </section>
      <section>
        <h2 className="mb-3 text-lg">آخر الرسايل</h2>
        {rows.length === 0 ? <Empty>مفيش رسايل لسه.</Empty> : (
          <ul className="panel divide-y divide-line">
            {rows.map((r) => (
              <li key={r.id} className="space-y-1 px-5 py-4 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-3">
                  <strong className="font-medium">{r.target === 'users' ? 'كل المستخدمين' : 'كل الغرف'} · {LANG[r.lang]}</strong>
                  <span className={r.status === 'failed' ? 'text-danger' : r.status === 'done' ? 'text-good' : 'text-accent-text'}>{STATUS[r.status]} {num(r.sent)} من {num(r.total)}</span>
                </div>
                {r.title && <p className="font-medium"><bdi>{r.title}</bdi></p>}
                <p className="whitespace-pre-wrap"><bdi>{r.text}</bdi></p>
                <p className="text-dim">{dateTime(r.createdAt)}{r.byEmail && ` · ${r.byEmail}`}</p>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
