'use client';

import { useState } from 'react';
import { ActionForm } from '@/components/client';
import { chargeCoins } from '@/lib/actions';
import { num } from '@/lib/format';

const PACKS = [100, 500, 1000, 5000, 10000, 50000];

/** Coins someone paid for outside the app. `account` is fixed on the page of one person. */
export function ChargeForm({ keyId, account }: { keyId: string; account?: string }) {
  const [coins, setCoins] = useState('');
  return (
    <ActionForm action={chargeCoins} submit={coins ? `شحن ${num(Number(coins))} كوين` : 'شحن'} confirm="شحن هذا العدد من الكوينز؟">
      <input type="hidden" name="key" value={keyId} />
      {account ? <input type="hidden" name="account" value={account} /> : <label className="block"><span className="label">اسم المستخدم أو رقم الحساب</span><input className="field" name="account" required minLength={3} dir="ltr" autoComplete="off" /></label>}
      <div className="flex flex-wrap gap-2">{PACKS.map((p) => <button key={p} type="button" className={`btn ${coins === String(p) ? 'bg-raised text-accent-text' : ''}`} onClick={() => setCoins(String(p))}>{num(p)}</button>)}</div>
      <label className="block"><span className="label">عدد الكوينز</span><input className="field" type="number" name="coins" min={1} max={10000000} required dir="ltr" value={coins} onChange={(e) => setCoins(e.target.value)} /></label>
      <label className="block"><span className="label">طريقة الدفع أو ملاحظة (تُحفظ في الدفتر)</span><input className="field" name="note" required minLength={3} maxLength={300} placeholder="فودافون كاش، رقم العملية…" /></label>
    </ActionForm>
  );
}
