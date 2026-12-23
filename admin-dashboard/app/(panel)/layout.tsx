import { Coins, Crown, Globe, Megaphone, Phone, Flag, Gamepad2, Headset, LayoutDashboard, LogOut, MessagesSquare, Moon, Newspaper, ScrollText, Settings, ShieldCheck, Store, Users, UsersRound } from 'lucide-react';
import { NavLink } from '@/components/client';
import { logout } from '@/lib/actions';
import { allowed, currentAdmin } from '@/lib/api';
import { ROLES } from '@/lib/format';

const NAV = [
  { href: '/', label: 'نظرة عامة', icon: LayoutDashboard, permission: 'stats.read' },
  { href: '/users', label: 'المستخدمون', icon: Users, permission: 'users.read' },
  { href: '/reports', label: 'البلاغات', icon: Flag, permission: 'reports.read' },
  { href: '/spaces/rooms', label: 'الغرف العامة', icon: MessagesSquare, permission: 'spaces.read' },
  { href: '/spaces/groups', label: 'المجموعات', icon: UsersRound, permission: 'spaces.read' },
  { href: '/posts', label: 'المنشورات', icon: Newspaper, permission: 'content.moderate' },
  { href: '/play', label: 'الألعاب والدعوات', icon: Gamepad2, permission: 'spaces.read' },
  { href: '/broadcast', label: 'رسالة للكل', icon: Megaphone, permission: 'broadcast.send' },
  { href: '/calls', label: 'المكالمات', icon: Phone, permission: 'users.read' },
  { href: '/site', label: 'الموقع والخصوصية', icon: Globe, permission: 'settings.read' },
  { href: '/support', label: 'الدعم الفني', icon: Headset, permission: 'support.read' },
  { href: '/catalog', label: 'المتجر والكتالوج', icon: Store, permission: 'catalog.read' },
  { href: '/finance', label: 'المالية', icon: Coins, permission: 'wallet.read' },
  { href: '/subscriptions', label: 'الاشتراكات', icon: Crown, permission: 'subscriptions.manage' },
  { href: '/settings', label: 'الإعدادات', icon: Settings, permission: 'settings.read' },
  { href: '/audit', label: 'سجل الإدارة', icon: ScrollText, permission: 'audit.read' },
  { href: '/team', label: 'فريق الإدارة', icon: ShieldCheck, permission: 'admins.manage' },
];

export default async function Panel({ children }: { children: React.ReactNode }) {
  const admin = await currentAdmin();
  return (
    <div className="lg:grid lg:min-h-dvh lg:grid-cols-[13.5rem_1fr]">
      <aside className="border-b border-line bg-panel p-3 lg:sticky lg:top-0 lg:flex lg:h-dvh lg:flex-col lg:border-e lg:border-b-0 lg:p-4">
        <p className="flex items-center gap-2 px-3 pb-2 text-lg font-semibold lg:pb-5"><span className="grid size-8 place-items-center rounded-[10px] bg-accent text-accent-ink"><Moon aria-hidden className="size-4" /></span>سمر</p>
        <nav aria-label="أقسام اللوحة" className="flex gap-1 overflow-x-auto lg:flex-col lg:overflow-y-auto">
          {NAV.filter((n) => allowed(admin, n.permission)).map((n) => <NavLink key={n.href} href={n.href}><n.icon aria-hidden className="size-5 shrink-0" />{n.label}</NavLink>)}
        </nav>
        <div className="mt-2 flex items-center justify-between gap-2 px-3 lg:mt-auto lg:border-t lg:border-line lg:pt-4">
          <p className="min-w-0 text-sm"><bdi className="block truncate font-medium">{admin.name}</bdi><span className="text-dim">{ROLES[admin.role]}</span></p>
          <form action={logout}><button className="btn border-transparent px-2" aria-label="تسجيل الخروج" title="تسجيل الخروج"><LogOut aria-hidden className="size-5" /></button></form>
        </div>
      </aside>
      <main className="mx-auto w-full max-w-6xl min-w-0 p-4 lg:p-8">{children}</main>
    </div>
  );
}
