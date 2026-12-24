import 'server-only';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { cache } from 'react';

const BASE = process.env.API_BASE_URL ?? 'http://localhost:4000';
export const COOKIE = 'samar_admin';

export class ApiError extends Error {
  constructor(public status: number, public code: string, message: string, public issues?: { path: string; message: string }[]) { super(message); }
}

/** Runs on the Next.js server only: the admin token never reaches browser JavaScript. */
export async function api<T>(path: string, init: { method?: string; body?: unknown } = {}): Promise<T> {
  const token = (await cookies()).get(COOKIE)?.value;
  let res: Response;
  try {
    res = await fetch(`${BASE}/api/v1${path}`, {
      method: init.method ?? 'GET',
      cache: 'no-store',
      headers: { 'Accept-Language': 'ar', ...(token && { Authorization: `Bearer ${token}` }), ...(init.body !== undefined && { 'Content-Type': 'application/json' }) },
      body: init.body === undefined ? undefined : JSON.stringify(init.body),
      signal: AbortSignal.timeout(15_000),
    });
  } catch {
    throw new ApiError(503, 'UNREACHABLE', 'تعذّر الوصول إلى الخادم. تأكد أنه يعمل ثم أعد المحاولة.');
  }
  const json = await res.json().catch(() => null);
  if (!res.ok) throw new ApiError(res.status, json?.error?.code ?? 'ERROR', json?.error?.message ?? 'حدث خطأ غير متوقع.', json?.error?.details?.issues);
  return json.data as T;
}

export type Admin = { id: string; email: string; name: string; role: string; active: boolean; permissions: string[]; lastLoginAt: string | null };
export type Page<T> = { items: T[]; nextCursor: string | null };
export type AdminUser = {
  id: string; publicId: string; username: string; displayName: string; avatarUrl: string | null; bio: string; country: string | null; verified: boolean;
  status: string; suspendedUntil: string | null; statusReason: string | null; messagingRestrictedUntil: string | null; limits: { feature: string; until: string | null; reason: string }[]; online: boolean; lastSeenAt: string | null; createdAt: string;
};
export type Report = {
  id: string; targetType: string; targetId: string; reason: string; details: string; snapshot: { text?: string; type?: string; displayName?: string; bio?: string; encrypted?: boolean; verified?: boolean } | null; status: string; note: string;
  reporter: { id: string; displayName: string; publicId: string } | null; reported: { id: string; displayName: string; publicId: string; status: string } | null; createdAt: string; resolvedAt: string | null;
};
export type Audit = { id: string; admin: string; action: string; targetType: string | null; targetId: string | null; before: unknown; after: unknown; reason: string | null; ip: string | null; createdAt: string };

/** The signed-in admin, or a trip to the sign-in page. Cached for one render. */
export const currentAdmin = cache(async (): Promise<Admin> => {
  try {
    return await api<Admin>('/admin/me');
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) redirect('/login');
    throw e;
  }
});

export const allowed = (admin: Admin, permission: string) => admin.permissions.includes('*') || admin.permissions.includes(permission);

/** Hides a page from roles without the permission. The API checks again on every call. */
export async function requirePermission(permission: string) {
  const admin = await currentAdmin();
  if (!allowed(admin, permission)) redirect('/no-access');
  return admin;
}

export const query = (params: Record<string, string | undefined>) => {
  const q = new URLSearchParams(Object.entries(params).filter((e): e is [string, string] => Boolean(e[1])));
  return q.size ? `?${q}` : '';
};
