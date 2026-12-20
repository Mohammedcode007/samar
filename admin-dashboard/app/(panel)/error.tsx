'use client';
export default function PanelError({ reset }: { error: Error; reset: () => void }) {
  return (
    <div className="panel p-8 text-center">
      <h1 className="text-2xl">تعذّر تحميل الصفحة</h1>
      <p className="mt-2 mb-5 text-dim">الخادم لا يستجيب أو رفض الطلب. أعد المحاولة، ولو تكرر الأمر راجع سجلات الخادم.</p>
      <button className="btn btn-primary" onClick={reset}>إعادة المحاولة</button>
    </div>
  );
}
