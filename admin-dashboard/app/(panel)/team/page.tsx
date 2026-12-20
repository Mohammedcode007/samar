import { ActionForm } from '@/components/client';
import { Title } from '@/components/ui';
import { addAdmin, updateAdmin } from '@/lib/actions';
import { api, requirePermission, type Admin } from '@/lib/api';
import { ROLES, dateTime } from '@/lib/format';

const RoleSelect = ({ value }: { value: string }) => <select className="field w-auto" name="role" defaultValue={value} aria-label="الدور">{Object.entries(ROLES).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>;

export default async function Team() {
  const me = await requirePermission('admins.manage');
  const team = await api<Admin[]>('/admin/team');
  return (
    <>
      <Title>فريق الإدارة</Title>
      <ul className="panel divide-y divide-line">
        {team.map((a) => (
          <li key={a.id} className="flex flex-wrap items-center justify-between gap-4 px-5 py-4">
            <div><p className="font-medium"><bdi>{a.name}</bdi>{a.id === me.id && ' (أنت)'}</p><p className="text-sm text-dim"><span dir="ltr">{a.email}</span>، {a.lastLoginAt ? `آخر دخول ${dateTime(a.lastLoginAt)}` : 'لم يدخل بعد'}</p></div>
            {a.id === me.id ? <span className="text-sm text-dim">{ROLES[a.role]}</span> : (
              <ActionForm action={updateAdmin} submit="حفظ" tone="plain" className="flex flex-wrap items-center gap-3"><input type="hidden" name="id" value={a.id} /><RoleSelect value={a.role} /><label className="flex items-center gap-2 text-sm"><input type="checkbox" name="active" defaultChecked={a.active} className="size-5 accent-accent" />مفعّل</label></ActionForm>
            )}
          </li>
        ))}
      </ul>
      <section className="panel mt-4 p-5">
        <h2 className="mb-4 text-xl">إضافة مسؤول</h2>
        <ActionForm action={addAdmin} submit="إضافة" className="grid items-end gap-4 sm:grid-cols-2">
          <label><span className="label">الاسم</span><input className="field" name="name" required minLength={2} /></label>
          <label><span className="label">البريد الإلكتروني</span><input className="field" name="email" type="email" dir="ltr" required autoComplete="off" /></label>
          <label><span className="label">كلمة مرور مؤقتة (١٢ حرفًا على الأقل)</span><input className="field" name="password" type="password" dir="ltr" required minLength={12} autoComplete="new-password" /></label>
          <label><span className="label">الدور</span><RoleSelect value="moderator" /></label>
        </ActionForm>
      </section>
    </>
  );
}
