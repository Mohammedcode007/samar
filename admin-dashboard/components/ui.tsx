import Link from 'next/link';
import type { ReactNode } from 'react';
import type { AdminUser } from '@/lib/api';
import { STATUS } from '@/lib/format';

export const Title = ({ children, side }: { children: ReactNode; side?: ReactNode }) => (
  <header className="mb-5 flex flex-wrap items-center justify-between gap-3"><h1 className="text-2xl">{children}</h1>{side}</header>
);

export const Empty = ({ children }: { children: ReactNode }) => <p className="panel px-5 py-12 text-center text-dim">{children}</p>;

export function StatusTag({ status }: { status: string }) {
  const tone = status === 'active' ? 'text-good' : status === 'deleted' ? 'text-dim' : 'text-danger';
  return <span className={`text-sm font-medium ${tone}`}>{STATUS[status] ?? status}</span>;
}

export function Person({ user }: { user: Pick<AdminUser, 'id' | 'displayName' | 'publicId' | 'avatarUrl' | 'verified'> }) {
  return (
    <Link href={`/users/${user.id}`} className="flex items-center gap-3">
      <Avatar name={user.displayName} url={user.avatarUrl} />
      <span className="min-w-0">
        <bdi className="block truncate font-medium">{user.displayName}{user.verified && <span className="ms-1 text-accent-text" title="موثّق">✓</span>}</bdi>
        <span className="text-xs text-dim" dir="ltr">{user.publicId}</span>
      </span>
    </Link>
  );
}

export function Avatar({ name, url, size = 'size-10' }: { name: string; url: string | null; size?: string }) {
  // eslint-disable-next-line @next/next/no-img-element -- Cloudinary already resizes
  if (url) return <img src={url} alt="" className={`${size} shrink-0 rounded-full object-cover`} />;
  const letter = [...name.normalize('NFKC')].find((c) => /\p{L}/u.test(c)) ?? '؟';
  return <span aria-hidden className={`${size} grid shrink-0 place-items-center rounded-full bg-raised font-semibold text-accent-text`}>{letter}</span>;
}

export function Pager({ next, params, path }: { next: string | null; params: Record<string, string | undefined>; path: string }) {
  if (!next && !params.cursor) return null;
  const href = (cursor?: string) => `${path}?${new URLSearchParams(Object.entries({ ...params, cursor }).filter((e): e is [string, string] => Boolean(e[1])))}`;
  return (
    <nav className="mt-4 flex gap-2">
      {params.cursor && <Link className="btn" href={href()}>من البداية</Link>}
      {next && <Link className="btn" href={href(next)}>التالي</Link>}
    </nav>
  );
}

export const Tabs = ({ items, current }: { items: { href: string; label: string; key: string }[]; current: string }) => (
  <nav className="flex gap-1 overflow-x-auto">
    {items.map((i) => <Link key={i.key} href={i.href} aria-current={i.key === current ? 'page' : undefined} className={`btn shrink-0 ${i.key === current ? 'bg-raised text-accent-text' : 'border-transparent bg-transparent text-dim'}`}>{i.label}</Link>)}
  </nav>
);
