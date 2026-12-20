import { Search } from 'lucide-react';
import { Empty, Pager, Person, StatusTag, Title } from '@/components/ui';
import { ActionForm } from '@/components/client';
import { openNetwork } from '@/lib/actions';
import { allowed, api, query, requirePermission, type AdminUser, type Page } from '@/lib/api';
import { STATUS, dateTime } from '@/lib/format';

export default async function UsersPage({ searchParams }: { searchParams: Promise<{ q?: string; status?: string; cursor?: string }> }) {
  const admin = await requirePermission('users.read');
  const { q, status, cursor } = await searchParams;
  const { items, nextCursor } = await api<Page<AdminUser>>(`/admin/users${query({ q, status, cursor, limit: '30' })}`);
  const networks = allowed(admin, 'users.moderate') ? await api<{ id: string; ip: string; until: string; reason: string; userId: string | null }[]>('/admin/platform/network-bans') : [];
  return (
    <>
      <Title>المستخدمون</Title>
      <form className="mb-4 flex flex-wrap gap-2">
        <input className="field max-w-sm flex-1" name="q" defaultValue={q} placeholder="الاسم أو اسم المستخدم أو الرقم" aria-label="بحث عن مستخدم" />
        <select className="field w-auto" name="status" defaultValue={status ?? ''} aria-label="الحالة">
          <option value="">كل الحالات</option>
          {Object.entries(STATUS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
        <button className="btn btn-primary"><Search aria-hidden className="size-4" />بحث</button>
      </form>
      {items.length === 0 ? <Empty>لا يوجد مستخدم بهذه البيانات.</Empty> : (
        <div className="panel overflow-x-auto">
          <table className="w-full min-w-160 text-sm">
            <thead className="border-b border-line text-dim"><tr>{['المستخدم', 'اسم المستخدم', 'الحالة', 'آخر ظهور', 'التسجيل'].map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr></thead>
            <tbody className="divide-y divide-line">
              {items.map((u) => (
                <tr key={u.id}>
                  <td className="px-4 py-3"><Person user={u} /></td>
                  <td className="px-4 py-3"><span dir="ltr">@{u.username}</span></td>
                  <td className="px-4 py-3"><StatusTag status={u.status} /></td>
                  <td className="px-4 py-3 text-dim">{u.online ? <span className="text-good">متصل الآن</span> : u.lastSeenAt && dateTime(u.lastSeenAt)}</td>
                  <td className="px-4 py-3 text-dim">{dateTime(u.createdAt)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {networks.length > 0 && <section className="panel mt-4 p-5"><h2 className="mb-3 text-lg">شبكات ممنوعة من الدخول الآن</h2><ul className="divide-y divide-line text-sm">{networks.map((n) => <li key={n.id} className="flex flex-wrap items-center justify-between gap-3 py-2"><span><span dir="ltr">{n.ip}</span><span className="text-dim">، حتى {dateTime(n.until)}، {n.reason}</span></span><ActionForm action={openNetwork} submit="فتح" tone="plain" className="flex items-center gap-2"><input type="hidden" name="id" value={n.id} /></ActionForm></li>)}</ul></section>}
      <Pager next={nextCursor} params={{ q, status, cursor }} path="/users" />
    </>
  );
}
