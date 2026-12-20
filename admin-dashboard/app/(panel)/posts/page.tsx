import Link from 'next/link';
import { ActionForm } from '@/components/client';
import { Empty, Pager, Tabs, Title } from '@/components/ui';
import { featurePost, removeContent } from '@/lib/actions';
import { api, query, requirePermission, type Page } from '@/lib/api';
import { dateTime, num } from '@/lib/format';

type Post = { id: string; text: string; author: { id: string; displayName: string } | null; likes: number; comments: number; reposts: number; featured: boolean; mediaCount: number; createdAt: string };
export default async function Posts({ searchParams }: { searchParams: Promise<{ featured?: string; cursor?: string }> }) {
  await requirePermission('content.moderate');
  const { featured, cursor } = await searchParams;
  const { items, nextCursor } = await api<Page<Post>>(`/admin/platform/tweets${query({ featured, cursor })}`);
  return (
    <>
      <Title side={<Tabs current={featured ? 'featured' : 'all'} items={[{ key: 'all', label: 'الأحدث', href: '/posts' }, { key: 'featured', label: 'المميزة', href: '/posts?featured=true' }]} />}>المنشورات العامة</Title>
      {items.length === 0 ? <Empty>لا توجد منشورات.</Empty> : <div className="space-y-3">{items.map((p) => (
        <article key={p.id} className="panel p-5">
          <p className="flex justify-between gap-3 text-sm text-dim">{p.author ? <Link className="text-accent-text" href={`/users/${p.author.id}`}><bdi>{p.author.displayName}</bdi></Link> : 'حساب محذوف'}<time>{dateTime(p.createdAt)}</time></p>
          <p className="my-3 whitespace-pre-wrap"><bdi>{p.text || `منشور فيه ${num(p.mediaCount)} ملف`}</bdi></p>
          <p className="mb-4 text-sm text-dim">{num(p.likes)} إعجاب، {num(p.comments)} تعليق، {num(p.reposts)} إعادة نشر</p>
          <div className="flex flex-wrap items-end gap-4">
            <ActionForm action={featurePost} submit={p.featured ? 'إلغاء التمييز' : 'تمييز'} tone="plain"><input type="hidden" name="id" value={p.id} /><input type="hidden" name="featured" value={String(!p.featured)} /></ActionForm>
            <ActionForm action={removeContent} submit="حذف المنشور" tone="danger" confirm="حذف هذا المنشور؟" className="flex flex-1 flex-wrap items-center gap-2"><input type="hidden" name="type" value="tweet" /><input type="hidden" name="id" value={p.id} /><input className="field min-w-40 flex-1" name="reason" required minLength={3} placeholder="سبب الحذف" aria-label="سبب الحذف" /></ActionForm>
          </div>
        </article>
      ))}</div>}
      <Pager next={nextCursor} params={{ featured, cursor }} path="/posts" />
    </>
  );
}
