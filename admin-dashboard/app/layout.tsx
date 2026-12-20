import type { Metadata } from 'next';
import './globals.css';

export const metadata: Metadata = { title: 'إدارة سمر', robots: { index: false } };

export default function Root({ children }: { children: React.ReactNode }) {
  return <html lang="ar" dir="rtl"><body>{children}</body></html>;
}
