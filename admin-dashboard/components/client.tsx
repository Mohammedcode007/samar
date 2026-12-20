'use client';

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useActionState, useEffect, useState, type ReactNode } from 'react';
import type { State } from '@/lib/actions';
import { dayLabel, num } from '@/lib/format';

/** A form bound to a server action, with its result shown in place. */
export function ActionForm({ action, children, submit, tone = 'primary', confirm, className = 'space-y-3' }: {
  action: (s: State, f: FormData) => Promise<State>; children?: ReactNode; submit: string; tone?: 'primary' | 'danger' | 'plain'; confirm?: string; className?: string;
}) {
  const [state, run, pending] = useActionState(action, {});
  return (
    <form action={run} className={className} onSubmit={(e) => { if (confirm && !window.confirm(confirm)) e.preventDefault(); }}>
      {children}
      <button className={`btn ${tone === 'primary' ? 'btn-primary' : tone === 'danger' ? 'btn-danger' : ''}`} disabled={pending}>{pending ? 'جارٍ الحفظ…' : submit}</button>
      <p role="status" className={`text-sm empty:hidden ${state.error ? 'text-danger' : 'text-good'}`}>{state.error ?? state.done}</p>
    </form>
  );
}

export function NavLink({ href, children }: { href: string; children: ReactNode }) {
  const path = usePathname();
  const active = href === '/' ? path === '/' : path.startsWith(href);
  return (
    <Link href={href} aria-current={active ? 'page' : undefined}
      className={`flex min-h-10 shrink-0 items-center gap-3 rounded-lg px-3 text-sm ${active ? 'bg-raised font-semibold text-accent-text' : 'text-dim hover:bg-raised'}`}>
      {children}
    </Link>
  );
}

/** Re-reads the page data while the tab is visible. */
export function LiveRefresh({ seconds }: { seconds: number }) {
  const router = useRouter();
  useEffect(() => {
    const t = setInterval(() => { if (document.visibilityState === 'visible') router.refresh(); }, seconds * 1000);
    return () => clearInterval(t);
  }, [router, seconds]);
  return null;
}

/** Daily bars. Hover, touch or arrow keys move the reading; a table is there for screen readers. */
export function DailyBars({ title, data }: { title: string; data: { date: string; value: number }[] }) {
  const [at, setAt] = useState(data.length - 1);
  const max = Math.max(1, ...data.map((d) => d.value));
  const current = data[Math.min(at, data.length - 1)];
  return (
    <section className="panel p-5">
      <div className="flex items-baseline justify-between gap-4">
        <h2 className="text-lg">{title}</h2>
        <p className="text-sm text-dim">{dayLabel(current.date)}: <strong className="text-ink">{num(current.value)}</strong></p>
      </div>
      <div className="mt-5 flex h-36 items-end gap-0.5 border-b border-line" tabIndex={0} role="img" aria-label={`${title}، آخر ${num(data.length)} يومًا. الأعلى ${num(max)} في اليوم.`}
        onKeyDown={(e) => { const step = e.key === 'ArrowLeft' ? 1 : e.key === 'ArrowRight' ? -1 : 0; if (step) setAt((i) => Math.max(0, Math.min(data.length - 1, i + step))); }}>
        {data.map((d, i) => (
          <div key={d.date} className="flex h-full flex-1 items-end" onPointerEnter={() => setAt(i)}>
            <div className={`w-full rounded-t-sm ${i === at ? 'bg-accent' : 'bg-accent/45'}`} style={{ height: d.value ? `${Math.max(3, (d.value / max) * 100)}%` : 0 }} />
          </div>
        ))}
      </div>
      <div className="mt-2 flex justify-between text-xs text-dim"><span>{dayLabel(data[0].date)}</span><span>{dayLabel(data[data.length - 1].date)}</span></div>
    </section>
  );
}
