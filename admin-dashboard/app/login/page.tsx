import { Moon } from 'lucide-react';
import { ActionForm } from '@/components/client';
import { login } from '@/lib/actions';

export default function Login() {
  return (
    <main className="grid min-h-dvh place-items-center p-4">
      <div className="panel w-full max-w-xs p-6">
        <span className="grid size-11 place-items-center rounded-[14px] bg-accent text-accent-ink"><Moon aria-hidden className="size-5" /></span>
        <h1 className="mt-4 text-lg">دخول فريق سمر</h1>
        <p className="mb-5 text-sm text-dim">للإدارة وخدمة العملاء</p>
        <ActionForm action={login} submit="دخول" className="space-y-4">
          <label className="block"><span className="label">البريد الإلكتروني</span><input className="field" name="email" type="email" dir="ltr" autoComplete="username" required autoFocus /></label>
          <label className="block"><span className="label">كلمة المرور</span><input className="field" name="password" type="password" dir="ltr" autoComplete="current-password" required /></label>
        </ActionForm>
      </div>
    </main>
  );
}
