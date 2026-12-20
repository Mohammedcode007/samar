import Link from 'next/link';
import { notFound } from 'next/navigation';
import { CatalogForm } from '@/components/catalog-form';
import { ActionForm } from '@/components/client';
import { Empty, Pager, Title } from '@/components/ui';
import { archiveItem } from '@/lib/actions';
import { allowed, api, query, requirePermission, type Page } from '@/lib/api';
import { RESOURCES, VALUE, type Schema } from '@/lib/catalog';
import { money, num } from '@/lib/format';

type Item = { id: string; nameAr?: string; nameEn?: string; titleAr?: string; title?: string; textAr?: string; icon?: string; imageUrl?: string; price?: number; coins?: number; priceMinor?: number; currency?: string; kind?: string; rarity?: string; active: boolean; key?: string; render?: { colors?: string[]; value?: string } };

export default async function ResourcePage({ params, searchParams }: { params: Promise<{ resource: string }>; searchParams: Promise<{ cursor?: string }> }) {
  const admin = await requirePermission('catalog.read');
  const { resource } = await params;
  const { cursor } = await searchParams;
  if (!RESOURCES.some(([k]) => k === resource)) notFound();
  const { items, nextCursor, label, form } = await api<Page<Item> & { label: string; form: Schema }>(`/admin/catalog/${resource}${query({ cursor, limit: '50' })}`);
  const categories = resource === 'products' ? (await api<Page<Item>>('/admin/catalog/store-categories?limit=100')).items.map((c): [string, string] => [c.key!, c.nameAr!]) : undefined;
  const write = allowed(admin, 'catalog.write');
  // Fields that point to something else are chosen by name.
  const REFS: Record<string, string> = { season: 'seasons', badge: 'badges', product: 'products', stickerPack: 'sticker-packs' };
  const refs = Object.fromEntries(await Promise.all(Object.keys(form.properties ?? {}).filter((k) => k in REFS).map(async (k) => [k, (await api<Page<Item>>(`/admin/catalog/${REFS[k]}?limit=100`)).items.map((x): [string, string] => [x.id, x.nameAr ?? x.nameEn ?? x.id])])));
  return (
    <>
      <Title side={<Link className="btn" href="/catalog">كل الأقسام</Link>}>{label}</Title>
      {write && <details className="panel mb-4 p-5"><summary className="cursor-pointer font-semibold text-accent-text">إضافة جديد</summary><div className="mt-5"><CatalogForm resource={resource} form={form} categories={categories} refs={refs} /></div></details>}
      {items.length === 0 ? <Empty>لا يوجد شيء هنا بعد.</Empty> : (
        <ul className="panel divide-y divide-line">
          {items.map((x) => (
            <li key={x.id}>
              <details>
                <summary className="flex cursor-pointer flex-wrap items-center gap-3 px-5 py-3 hover:bg-raised">
                  <span aria-hidden className="grid size-10 shrink-0 place-items-center rounded-lg bg-raised text-xl" style={x.render?.colors ? { background: x.render.colors.length > 1 ? `linear-gradient(135deg, ${x.render.colors.join(', ')})` : x.render.colors[0] } : undefined}>{x.render?.colors ? '' : x.icon || x.render?.value || '•'}</span>
                  <span className="min-w-0 flex-1"><span className="block font-medium">{x.nameAr ?? x.titleAr ?? x.title ?? x.textAr}</span><span className="text-xs text-dim">{[x.nameEn, x.kind && VALUE[x.kind], x.rarity && VALUE[x.rarity]].filter(Boolean).join('، ')}</span></span>
                  {!x.active && <span className="text-sm text-danger">مخفي</span>}
                  <span className="text-sm tabular-nums">{x.priceMinor !== undefined ? `${num(x.coins!)} كوين، ${money(x.priceMinor, x.currency!)}` : x.price !== undefined ? `${num(x.price)} كوين` : ''}</span>
                </summary>
                {write && <div className="border-t border-line p-5"><CatalogForm resource={resource} form={form} item={x as never} categories={categories} refs={refs} /><div className="mt-4 flex items-center justify-between gap-4 border-t border-line pt-4"><code dir="ltr" className="text-xs text-dim">{x.id}</code><ActionForm action={archiveItem} submit="إزالة من التطبيق" tone="danger" confirm="إزالة هذا العنصر؟ من يملكه سيحتفظ به."><input type="hidden" name="resource" value={resource} /><input type="hidden" name="id" value={x.id} /></ActionForm></div></div>}
              </details>
            </li>
          ))}
        </ul>
      )}
      <Pager next={nextCursor} params={{ cursor }} path={`/catalog/${resource}`} />
    </>
  );
}
