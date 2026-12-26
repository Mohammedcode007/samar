'use client';

import { useState, useTransition } from 'react';
import { finishUpload, saveItem, startUpload } from '@/lib/actions';
import { FIELD, VALUE, type Schema } from '@/lib/catalog';

type Value = Record<string, unknown>;
const real = (s: Schema): Schema => s.anyOf?.find((x) => x.type !== 'null' && x.const === undefined) ?? s;
const nullable = (s: Schema) => Boolean(s.anyOf?.some((x) => x.type === 'null'));
const isJson = (s: Schema) => real(s).type === 'object';
const local = (iso: string) => { const d = new Date(iso); return new Date(+d - d.getTimezoneOffset() * 60_000).toISOString().slice(0, 16); };

/** Draws the form the server describes, so a new field on the server appears here without new code. */
export function CatalogForm({ resource, form, item, categories, refs = {} }: { resource: string; form: Schema; item?: Value & { id: string }; categories?: [string, string][]; refs?: Record<string, [string, string][]> }) {
  const fields = Object.entries(form.properties ?? {});
  const first = () => Object.fromEntries(fields.map(([k, s]) => { const v = item ? item[k] : s.default; return [k, isJson(s) ? JSON.stringify(v ?? {}, null, 2) : real(s).type === 'array' && !real(s).items?.enum ? ((v as string[]) ?? []).join('\n') : v ?? (real(s).type === 'boolean' ? false : real(s).type === 'array' ? [] : '')]; }));
  const [value, setValue] = useState<Value>(first);
  const [state, setState] = useState<{ error?: string; done?: string; fields?: string[] }>({});
  const [pending, start] = useTransition();
  const set = (k: string, v: unknown) => setValue((x) => ({ ...x, [k]: v }));

  const submit = () => start(async () => {
    const out: Value = {};
    for (const [k, s] of fields) {
      const r = real(s); const v = value[k];
      if (isJson(s)) { try { out[k] = JSON.parse(String(v)); } catch { setState({ error: `صيغة JSON غير صحيحة في: ${FIELD[k] ?? k}`, fields: [k] }); return; } } else if (r.type === 'array' && !r.items?.enum) out[k] = String(v).split('\n').map((x) => x.trim()).filter(Boolean);
      else if (v === '' || v === undefined || v === null) { if (nullable(s)) out[k] = null; else if (r.type === 'string') out[k] = ''; } else if (r.type === 'integer' || r.type === 'number') out[k] = Number(v); else if (r.format === 'date-time') out[k] = new Date(String(v)).toISOString(); else out[k] = v;
    }
    const res = await saveItem(resource, item?.id ?? null, out);
    setState(res);
    if (res.done && !item) setValue(first());
  });
  const upload = async (k: string, file: File) => {
    setState({ done: 'جارٍ الرفع…' });
    const { ticket, error } = await startUpload(file.type || 'application/json', file.size, file.name);
    if (!ticket) { setState({ error }); return; }
    const body = new FormData();
    for (const [f, v] of Object.entries(ticket.fields)) body.append(f, v);
    body.append('file', file);
    const ok = await fetch(ticket.uploadUrl, { method: 'POST', body }).then((r) => r.ok, () => false);
    const res = ok ? await finishUpload(ticket.mediaId) : { error: 'لم يكتمل الرفع. حاول مرة أخرى.' };
    if (res.url) set(k, res.url);
    setState(res.url ? { done: 'تم الرفع. اضغط حفظ.' } : { error: res.error });
  };

  return (
    <form className="space-y-4" onSubmit={(e) => { e.preventDefault(); submit(); }}>
      <div className="grid gap-4 sm:grid-cols-2">
        {fields.map(([k, s]) => {
          const r = real(s); const v = value[k]; const label = FIELD[k] ?? k; const bad = state.fields?.includes(k);
          const cls = `field ${bad ? 'border-danger' : ''}`;
          if (r.type === 'boolean') return <label key={k} className="flex min-h-10 items-center gap-3 text-sm"><input type="checkbox" className="size-5 accent-accent" checked={Boolean(v)} onChange={(e) => set(k, e.target.checked)} />{label}</label>;
          if (r.type === 'array' && r.items?.enum) return <fieldset key={k}><legend className="label">{label}</legend><div className="flex flex-wrap gap-3">{r.items.enum.map((o) => <label key={o} className="flex items-center gap-2 text-sm"><input type="checkbox" className="accent-accent" checked={(v as string[]).includes(o)} onChange={(e) => set(k, e.target.checked ? [...(v as string[]), o] : (v as string[]).filter((x) => x !== o))} />{VALUE[o] ?? o}</label>)}</div></fieldset>;
          const long = isJson(s) || r.type === 'array' || (r.maxLength ?? 0) >= 300;
          return (
            <label key={k} className={`block ${long ? 'sm:col-span-2' : ''}`}>
              <span className="label">{label}</span>
              {long ? <textarea dir={isJson(s) ? 'ltr' : undefined} className={`${cls} ${isJson(s) ? 'h-32 font-mono' : 'h-24'}`} value={String(v)} onChange={(e) => set(k, e.target.value)} />
                : k === 'category' && categories ? <select className={cls} value={String(v)} onChange={(e) => set(k, e.target.value)} required><option value="">اختر</option>{categories.map(([c, n]) => <option key={c} value={c}>{n}</option>)}</select>
                : refs[k] ? <select className={cls} value={String(v ?? '')} onChange={(e) => set(k, e.target.value)} required={form.required?.includes(k)}><option value="">{nullable(s) ? 'بدون' : 'اختر'}</option>{refs[k].map(([i, n]) => <option key={i} value={i}>{n}</option>)}</select>
                : r.enum ? <select className={cls} value={String(v)} onChange={(e) => set(k, e.target.value)}>{v === '' && <option value="">اختر</option>}{r.enum.map((o) => <option key={o} value={o}>{VALUE[o] ?? (o || 'بدون')}</option>)}</select>
                : <input className={cls} type={k === 'color' ? 'color' : r.format === 'date-time' ? 'datetime-local' : r.type === 'integer' || r.type === 'number' ? 'number' : 'text'} min={r.minimum} dir={/Url|sku|key|link/i.test(k) ? 'ltr' : undefined} required={form.required?.includes(k)} value={r.format === 'date-time' && v ? (String(v).endsWith('Z') ? local(String(v)) : String(v)) : String(v ?? '')} onChange={(e) => set(k, e.target.value)} />}
              {/Url$/.test(k) && <input type="file" className="mt-2 text-sm text-dim" accept={k === 'animationUrl' ? 'application/json,.json' : k === 'artUrl' || k === 'loopUrl' ? 'application/json,.json,image/svg+xml,.svg,image/png,image/webp,image/gif' : k === 'soundUrl' ? 'audio/mpeg,audio/mp4,audio/aac,audio/wav,.mp3,.m4a' : 'image/png,image/jpeg,image/webp,image/gif'} aria-label={`رفع ${label}`} onChange={(e) => { const f = e.target.files?.[0]; if (f) void upload(k, f); }} />}
              {s.description && <span className="mt-1 block text-xs text-dim">{s.description}</span>}
            </label>
          );
        })}
      </div>
      <div className="flex items-center gap-4"><button className="btn btn-primary" disabled={pending}>{pending ? 'جارٍ الحفظ…' : item ? 'حفظ التغييرات' : 'إضافة'}</button><p role="status" className={`text-sm ${state.error ? 'text-danger' : 'text-good'}`}>{state.error ?? state.done}</p></div>
    </form>
  );
}
