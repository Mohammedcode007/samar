'use client';

import { useActionState, useRef, useState } from 'react';
import { agentTyping, replyTicket } from '@/lib/actions';

export function ReplyBox({ id, replies }: { id: string; replies: { id: string; title: string; text: string }[] }) {
  const [text, setText] = useState('');
  const last = useRef(0);
  const [state, run, pending] = useActionState(async (s: object, f: FormData) => { const r = await replyTicket(s, f); if (!r.error) setText(''); return r; }, {} as { error?: string });
  return (
    <form action={run} className="space-y-3 border-t border-line p-5">
      <input type="hidden" name="id" value={id} />
      {replies.length > 0 && <div className="flex gap-2 overflow-x-auto">{replies.map((r) => <button type="button" key={r.id} className="btn shrink-0" onClick={() => setText(r.text)}>{r.title}</button>)}</div>}
      <textarea className="field h-28" name="text" required placeholder="اكتب ردك" aria-label="الرد" value={text} onChange={(e) => { setText(e.target.value); if (Date.now() - last.current > 3000) { last.current = Date.now(); void agentTyping(id); } }} />
      <div className="flex flex-wrap items-center gap-4"><button className="btn btn-primary" disabled={pending}>{pending ? 'جارٍ الإرسال…' : 'إرسال'}</button><label className="flex items-center gap-2 text-sm"><input type="checkbox" name="internal" className="accent-accent" />ملاحظة داخلية لا يراها العميل</label>{state.error && <p role="status" className="text-sm text-danger">{state.error}</p>}</div>
    </form>
  );
}
