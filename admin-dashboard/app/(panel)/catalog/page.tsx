import Link from 'next/link';
import { Title } from '@/components/ui';
import { requirePermission } from '@/lib/api';
import { RESOURCES } from '@/lib/catalog';

export default async function Catalog() {
  await requirePermission('catalog.read');
  return (
    <>
      <Title>المتجر والكتالوج</Title>
      <p className="mb-4 text-dim">كل تغيير هنا يصل إلى التطبيق فورًا، من غير إصدار جديد.</p>
      <ul className="panel divide-y divide-line">{RESOURCES.map(([key, name, about]) => <li key={key}><Link href={`/catalog/${key}`} className="flex items-baseline justify-between gap-4 px-5 py-4 hover:bg-raised"><span className="font-semibold">{name}</span><span className="text-sm text-dim">{about}</span></Link></li>)}</ul>
    </>
  );
}
