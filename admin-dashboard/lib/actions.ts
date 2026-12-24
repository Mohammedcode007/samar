'use server';

import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { ApiError, COOKIE, api } from './api';

export type State = { error?: string; done?: string };
const str = (f: FormData, k: string) => String(f.get(k) ?? '').trim();

async function run(done: string, fn: () => Promise<unknown>): Promise<State> {
  try {
    await fn();
  } catch (e) {
    if (e instanceof ApiError) {
      if (e.status === 401) redirect('/login');
      return { error: e.message };
    }
    throw e;
  }
  revalidatePath('/', 'layout');
  return { done };
}

export async function login(_: State, form: FormData): Promise<State> {
  try {
    const { token, expiresIn } = await api<{ token: string; expiresIn: number }>('/admin/login', { method: 'POST', body: { email: str(form, 'email'), password: String(form.get('password') ?? '') } });
    (await cookies()).set(COOKIE, token, { httpOnly: true, sameSite: 'lax', secure: process.env.COOKIE_SECURE !== 'false' && process.env.NODE_ENV === 'production', path: '/', maxAge: expiresIn });
  } catch (e) {
    if (e instanceof ApiError) return { error: e.message };
    throw e;
  }
  redirect('/');
}

export async function logout() {
  await api('/admin/logout', { method: 'POST' }).catch(() => {});
  (await cookies()).delete(COOKIE);
  redirect('/login');
}

const hoursFromNow = (h: string) => (Number(h) > 0 ? new Date(Date.now() + Number(h) * 3600e3).toISOString() : null);

export async function setStatus(_: State, form: FormData): Promise<State> {
  const status = str(form, 'status');
  return run('تم حفظ حالة الحساب.', () => api(`/admin/users/${str(form, 'id')}/status`, { method: 'POST', body: { status, until: status === 'suspended' ? hoursFromNow(str(form, 'hours')) : null, networkHours: status === 'active' ? 0 : Number(str(form, 'networkHours') || 0), reason: str(form, 'reason') } }));
}
export async function restrict(_: State, form: FormData): Promise<State> {
  return run('تم حفظ قيد المراسلة.', () => api(`/admin/users/${str(form, 'id')}/restrict`, { method: 'POST', body: { until: hoursFromNow(str(form, 'hours')), reason: str(form, 'reason') } }));
}
export async function verify(_: State, form: FormData): Promise<State> {
  return run('تم حفظ التوثيق.', () => api(`/admin/users/${str(form, 'id')}/verify`, { method: 'POST', body: { verified: str(form, 'verified') === 'true', reason: str(form, 'reason') } }));
}
export async function fixProfile(_: State, form: FormData): Promise<State> {
  return run('تم تعديل الملف.', () => api(`/admin/users/${str(form, 'id')}/profile`, {
    method: 'POST', body: { displayName: str(form, 'displayName') || undefined, username: str(form, 'username') || undefined, clearBio: form.has('clearBio'), clearAvatar: form.has('clearAvatar'), clearCover: form.has('clearCover'), clearEntry: form.has('clearEntry'), reason: str(form, 'reason') },
  }));
}
export async function revokeSessions(_: State, form: FormData): Promise<State> {
  return run('تم إنهاء كل الجلسات.', () => api(`/admin/users/${str(form, 'id')}/revoke-sessions`, { method: 'POST', body: { reason: str(form, 'reason') } }));
}
export async function resetPassword(_: State, form: FormData): Promise<State> {
  let shown = '';
  const state = await run('', async () => {
    const r = await api<{ username: string; password: string }>(`/admin/users/${str(form, 'id')}/password`, { method: 'POST', body: { reason: str(form, 'reason') } });
    shown = `كلمة السر المؤقتة: ${r.password} (اسم المستخدم ${r.username}). لن تظهر مرة أخرى.`;
  });
  return state.error ? state : { done: shown };
}
export async function resolveReport(_: State, form: FormData): Promise<State> {
  return run('تم إغلاق البلاغ.', () => api(`/admin/reports/${str(form, 'id')}/resolve`, { method: 'POST', body: { status: str(form, 'status'), note: str(form, 'note') } }));
}

const KINDS = { number: Number, numbers: (v: string) => v.split(/[\n,،\s]+/).filter(Boolean).map(Number), text: String, words: (v: string) => [...new Set(v.split(/[\n,،]+/).map((w) => w.trim()).filter(Boolean))] };
/** Each input is named section.key.kind; switches list themselves in "switches" because an unchecked box sends nothing. */
export async function saveSettings(_: State, form: FormData): Promise<State> {
  const patch: Record<string, Record<string, unknown>> = {};
  for (const [name, value] of form) {
    const [section, key, kind] = name.split('.');
    if (!kind || !(kind in KINDS)) continue;
    (patch[section] ??= {})[key] = KINDS[kind as keyof typeof KINDS](String(value));
  }
  for (const name of form.getAll('switches')) {
    const [section, key] = String(name).split('.');
    (patch[section] ??= {})[key] = form.has(`${section}.${key}`);
  }
  for (const name of form.getAll('lists')) {
    const [section, key] = String(name).split('.');
    (patch[section] ??= {})[key] = form.getAll(String(name)).map(String);
  }
  return run('تم حفظ الإعدادات.', () => api('/admin/settings', { method: 'PATCH', body: patch }));
}

export async function addAdmin(_: State, form: FormData): Promise<State> {
  return run('تمت إضافة المسؤول.', () => api('/admin/team', { method: 'POST', body: { email: str(form, 'email'), name: str(form, 'name'), password: String(form.get('password') ?? ''), role: str(form, 'role') } }));
}
export async function updateAdmin(_: State, form: FormData): Promise<State> {
  return run('تم الحفظ.', () => api(`/admin/team/${str(form, 'id')}`, { method: 'PATCH', body: { role: str(form, 'role'), active: form.has('active') } }));
}

// ---------- Catalog ----------
export async function saveItem(resource: string, id: string | null, value: Record<string, unknown>): Promise<State & { fields?: string[] }> {
  try {
    await api(`/admin/catalog/${resource}${id ? `/${id}` : ''}`, { method: id ? 'PATCH' : 'POST', body: value });
  } catch (e) {
    if (e instanceof ApiError) {
      if (e.status === 401) redirect('/login');
      return { error: e.message, fields: e.issues?.map((i) => i.path.split('.')[0]) };
    }
    throw e;
  }
  revalidatePath('/catalog', 'layout');
  return { done: 'تم الحفظ. يظهر في التطبيق فورًا.' };
}
export async function archiveItem(_: State, f: FormData): Promise<State> { return run('تمت الإزالة.', () => api(`/admin/catalog/${str(f, 'resource')}/${str(f, 'id')}`, { method: 'DELETE' })); }
type Ticket = { mediaId: string; uploadUrl: string; fields: Record<string, string> };
export async function startUpload(mime: string, bytes: number, name: string): Promise<{ ticket?: Ticket; error?: string }> {
  try { return { ticket: await api<Ticket>('/admin/platform/uploads', { method: 'POST', body: { mime, bytes, name } }) }; } catch (e) { if (e instanceof ApiError) return { error: e.message }; throw e; }
}
export async function finishUpload(mediaId: string): Promise<{ url?: string; error?: string }> {
  try { return { url: (await api<{ url: string }>(`/admin/platform/uploads/${mediaId}/confirm`, { method: 'POST' })).url }; } catch (e) { if (e instanceof ApiError) return { error: e.message }; throw e; }
}

// ---------- Rooms, groups, posts ----------
export async function changeSpace(_: State, f: FormData): Promise<State> {
  const body: Record<string, unknown> = { reason: str(f, 'reason') };
  const action = str(f, 'action');
  if (['featured', 'unfeatured'].includes(action)) body.featured = action === 'featured';
  if (['locked', 'unlocked'].includes(action)) body.locked = action === 'locked';
  if (['stopBoost', 'endAudio'].includes(action)) body[action] = true;
  if (action === 'owner') body.ownerId = str(f, 'ownerId');
  const path = `/admin/platform/${str(f, 'plural')}/${str(f, 'id')}`;
  return run('تم التنفيذ.', () => (action === 'remove' ? api(path, { method: 'DELETE', body: { reason: str(f, 'reason') } }) : api(path, { method: 'PATCH', body })));
}
export async function featurePost(_: State, f: FormData): Promise<State> { return run('تم الحفظ.', () => api(`/admin/platform/tweets/${str(f, 'id')}/feature`, { method: 'POST', body: { featured: str(f, 'featured') === 'true' } })); }
export async function removeContent(_: State, f: FormData): Promise<State> { return run('تم حذف المحتوى.', () => api('/admin/platform/content/remove', { method: 'POST', body: { type: str(f, 'type'), id: str(f, 'id'), reason: str(f, 'reason') } })); }

// ---------- Money ----------
export async function adjustWallet(_: State, f: FormData): Promise<State> { return run('تم تعديل الرصيد.', () => api('/admin/wallet/adjust', { method: 'POST', body: { userId: str(f, 'userId'), amount: Number(str(f, 'amount')), reason: str(f, 'reason'), idempotencyKey: str(f, 'key') } })); }
export async function freezeWallet(_: State, f: FormData): Promise<State> { return run('تم الحفظ.', () => api('/admin/wallet/freeze', { method: 'POST', body: { userId: str(f, 'userId'), frozen: str(f, 'frozen') === 'true', reason: str(f, 'reason') } })); }
export async function refundPayment(_: State, f: FormData): Promise<State> { return run('تم تسجيل الاسترداد.', () => api(`/admin/payments/${str(f, 'id')}/refund`, { method: 'POST', body: { reason: str(f, 'reason') } })); }
export async function grantPlan(_: State, f: FormData): Promise<State> { return run('تم حفظ الاشتراك.', () => api('/admin/subscriptions/grant', { method: 'POST', body: { userId: str(f, 'userId'), planId: str(f, 'planId') || null, reason: str(f, 'reason') } })); }
export async function setPublishing(_: State, f: FormData): Promise<State> { const tier = str(f, 'tier'); return run('تم حفظ صلاحية النشر.', () => api('/admin/subscriptions/publishing', { method: 'POST', body: { userId: str(f, 'userId'), tier: tier && tier !== 'suspended' ? tier : null, suspended: tier === 'suspended', days: Number(str(f, 'days') || 0), reason: str(f, 'reason') } })); }
export async function assignBadge(_: State, f: FormData): Promise<State> { const revoke = str(f, 'mode') === 'revoke'; return run(revoke ? 'تم سحب الشارة.' : 'تم منح الشارة.', () => api(`/admin/user-badges${revoke ? '/revoke' : ''}`, { method: 'POST', body: { userId: str(f, 'userId'), badgeId: str(f, 'badgeId'), reason: str(f, 'reason') } })); }

export async function setRank(_: State, f: FormData): Promise<State> {
  const pin = str(f, 'pin');
  return run('تم حفظ الرتبة.', () => api(`/admin/ranks/users/${str(f, 'userId')}`, { method: 'PUT', body: { rankId: str(f, 'rankId') || null, ...(pin && { pin }) } }));
}

export async function chargeCoins(_: State, f: FormData): Promise<State> {
  let shown = '';
  const state = await run('', async () => {
    const r = await api<{ balance: number; user: { displayName: string } }>('/admin/wallet/charge', { method: 'POST', body: { account: str(f, 'account'), coins: Number(str(f, 'coins')), note: str(f, 'note'), idempotencyKey: str(f, 'key') } });
    shown = `تم الشحن. رصيد ${r.user.displayName} الآن ${new Intl.NumberFormat('ar-EG').format(r.balance)} كوين.`;
  });
  return state.error ? state : { done: shown };
}

// ---------- One person in detail ----------
export async function setLimits(_: State, f: FormData): Promise<State> { return run('تم حفظ المميزات الموقوفة.', () => api(`/admin/users/${str(f, 'id')}/limits`, { method: 'POST', body: { features: f.getAll('features').map(String), hours: Number(str(f, 'hours') || 0), reason: str(f, 'reason') } })); }
export async function revokeDevice(_: State, f: FormData): Promise<State> { return run('خرج هذا الجهاز من الحساب.', () => api(`/admin/users/${str(f, 'id')}/devices/${str(f, 'deviceId')}/revoke`, { method: 'POST', body: { reason: str(f, 'reason') } })); }
export async function changeItem(_: State, f: FormData): Promise<State> { const give = str(f, 'mode') === 'give'; return run(give ? 'تمت إضافة المنتج لحسابه.' : 'تم سحب المنتج.', () => api(`/admin/platform/users/${str(f, 'id')}/items`, { method: 'POST', body: { productId: str(f, 'productId'), give, reason: str(f, 'reason') } })); }
export async function changeRooms(_: State, f: FormData): Promise<State> {
  let shown = '';
  const state = await run('', async () => {
    const r = await api<{ rooms: number }>(`/admin/platform/users/${str(f, 'id')}/rooms`, { method: 'POST', body: { roomId: str(f, 'roomId') || null, action: str(f, 'action'), hours: Number(str(f, 'hours') || 0), reason: str(f, 'reason') } });
    shown = r.rooms ? `تم التنفيذ في ${new Intl.NumberFormat('ar-EG').format(r.rooms)} غرفة.` : 'لا توجد غرفة ينطبق عليها ذلك.';
  });
  return state.error ? state : { done: shown };
}
export async function eraseContent(_: State, f: FormData): Promise<State> {
  const what = f.getAll('what').map(String);
  if (!what.length) return { error: 'اختر ما تريد حذفه.' };
  let shown = '';
  const state = await run('', async () => { const r = await api<{ erased: number }>(`/admin/platform/users/${str(f, 'id')}/erase`, { method: 'POST', body: { what, reason: str(f, 'reason') } }); shown = `تم حذف ${new Intl.NumberFormat('ar-EG').format(r.erased)} عنصر.`; });
  return state.error ? state : { done: shown };
}
export async function openNetwork(_: State, f: FormData): Promise<State> { return run('تم فتح الشبكة.', () => api(`/admin/platform/network-bans/${str(f, 'id')}`, { method: 'DELETE' })); }

// ---------- Games, invitations, families, earnings ----------
export async function stopGame(_: State, f: FormData): Promise<State> { return run('توقفت اللعبة.', () => api(`/admin/games/${str(f, 'id')}/stop`, { method: 'POST', body: { reason: str(f, 'reason') } })); }
export async function decideReferral(_: State, f: FormData): Promise<State> { const accept = str(f, 'decision') === 'accept'; return run(accept ? 'تم قبول الدعوة ودفع المكافأة.' : 'لم تُحتسب الدعوة.', () => api(`/admin/referrals/${str(f, 'id')}`, { method: 'POST', body: { accept, reason: str(f, 'reason') } })); }
export async function decidePayout(_: State, f: FormData): Promise<State> { const paid = str(f, 'decision') === 'paid'; return run(paid ? 'سُجّل التحويل.' : 'رُفض الطلب وعاد الرصيد.', () => api(`/admin/earnings/payouts/${str(f, 'id')}`, { method: 'POST', body: { paid, note: str(f, 'note') } })); }
export async function changeFamily(_: State, f: FormData): Promise<State> {
  const id = str(f, 'id'); const reason = str(f, 'reason');
  return run('تم الحفظ.', () => (f.has('end') ? api(`/admin/families/${id}`, { method: 'DELETE', body: { reason } }) : api(`/admin/families/${id}`, { method: 'PATCH', body: { name: str(f, 'name') || undefined, tag: str(f, 'tag') || undefined, maxMembers: Number(str(f, 'maxMembers')) || undefined, clearAbout: f.has('clearAbout'), reason } })));
}

// ---------- Support ----------
export async function replyTicket(_: State, f: FormData): Promise<State> { return run('', () => api(`/admin/support/tickets/${str(f, 'id')}/messages`, { method: 'POST', body: { text: str(f, 'text'), internal: f.has('internal') } })); }
export async function updateTicket(_: State, f: FormData): Promise<State> {
  const body: Record<string, unknown> = {};
  for (const k of ['priority', 'status']) if (str(f, k)) body[k] = str(f, k);
  if (f.has('agentId')) body.agentId = str(f, 'agentId') || null;
  if (f.has('escalated')) body.escalated = true;
  return run('تم الحفظ.', () => api(`/admin/support/tickets/${str(f, 'id')}`, { method: 'PATCH', body }));
}
export async function agentTyping(id: string) { await api(`/admin/support/tickets/${id}/typing`, { method: 'POST' }).catch(() => {}); }

export async function sendBroadcast(_: State, f: FormData): Promise<State> {
  return run('بدأ الإرسال. تقدر تتابعه في القايمة تحت.', () => api('/admin/broadcasts', { method: 'POST', body: { target: str(f, 'target'), lang: str(f, 'lang') || 'all', title: str(f, 'title'), text: str(f, 'text') } }));
}

export async function endCall(_: State, f: FormData): Promise<State> {
  return run('المكالمة اتقفلت.', () => api(`/admin/calls/${str(f, 'id')}/end`, { method: 'POST', body: { reason: str(f, 'reason') || 'أنهاها فريق الإدارة' } }));
}

/** "a | b | c" on each line, as many parts as asked; empty lines are skipped. */
const rows = (f: FormData, k: string, n: number) => str(f, k).split('\n').map((l) => l.split('|').map((x) => x.trim())).filter((p) => p.some(Boolean)).map((p) => Array.from({ length: n }, (_, i) => p[i] ?? ''));

export async function saveSite(_: State, f: FormData): Promise<State> {
  const legal = ['privacy', 'terms', 'safety', 'deletion'].flatMap((k) => [`${k}Ar`, `${k}En`]);
  const body = {
    owner: str(f, 'owner'), email: str(f, 'email'),
    titleAr: str(f, 'titleAr'), titleEn: str(f, 'titleEn'), taglineAr: str(f, 'taglineAr'), taglineEn: str(f, 'taglineEn'),
    aboutAr: str(f, 'aboutAr'), aboutEn: str(f, 'aboutEn'),
    features: rows(f, 'features', 5).map(([icon, titleAr, titleEn, bodyAr, bodyEn]) => ({ icon: icon || '✨', titleAr, titleEn, bodyAr, bodyEn })),
    faq: rows(f, 'faq', 4).map(([qAr, qEn, aAr, aEn]) => ({ qAr, qEn, aAr, aEn })),
    screenshots: str(f, 'screenshots').split('\n').map((l) => l.trim()).filter(Boolean),
    showApk: f.has('showApk'), playUrl: str(f, 'playUrl'), iosUrl: str(f, 'iosUrl'),
    ...Object.fromEntries(legal.map((k) => [k, String(f.get(k) ?? '')])),
  };
  return run('اتحفظ. الموقع اتغيّر على طول.', () => api('/admin/site', { method: 'PUT', body }));
}
