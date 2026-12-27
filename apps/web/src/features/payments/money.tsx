import { useState } from "react";
import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { formatDate, money } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ErrorState, Field, Modal, SkeletonRows } from "../../components/ui.tsx";
import { DeliveryList } from "../deliveries/types.ts";
import { PAY } from "./shared.tsx";

/** The administrator's payment switches. If they cannot be read, the usual rules apply (the server has the last word). */
const Rules = z.object({ upiReferenceRequired: z.boolean().optional(), officeVerificationRequired: z.boolean().optional() });
export function usePaymentRules() {
  const q = useQuery({ queryKey: [PAY, "rules"], queryFn: () => api("/payments/rules", {}, Rules), retry: false });
  return { upiReference: q.data?.upiReferenceRequired === true, officeVerifies: q.data?.officeVerificationRequired !== false };
}

const Totals = z.object({ total: z.string(), cash: z.string(), upi: z.string(), other: z.string(), waiting: z.string() }).passthrough();
const Collected = z.object({ shopName: z.string(), amount: z.string(), method: z.string(), status: z.string(), reference: z.string().nullish(), invoiceNumber: z.string().nullish() }).passthrough();
const Daily = z.object({ totals: Totals, collectors: z.array(z.object({ name: z.string().nullish(), totals: Totals, payments: z.array(Collected) }).passthrough()) });
const Figures = z.object({ previous: z.string(), bill: z.string(), received: z.string(), balance: z.string(), cash: z.string().nullish(), upi: z.string().nullish(), other: z.string().nullish(), waiting: z.string().nullish() });
const Sheet = z.object({ totals: Figures.passthrough(), shops: z.array(Figures.extend({ shopName: z.string(), invoiceNumbers: z.string().nullish() }).passthrough()),
  notSent: z.array(z.object({ shopName: z.string(), invoiceNumber: z.string().nullish(), date: z.string().nullish(), amount: z.string() }).passthrough()) });

/** Today in India, as the server counts days. */
export const isoDay = (back = 0) => new Date(Date.now() + 5.5 * 3600_000 - back * 86400_000).toISOString().slice(0, 10);
const num = (v?: string | null) => Number(v ?? 0) || 0;
const fix = (v: number) => money(v.toFixed(2));
const mode = (m: string) => (m === "CASH" ? "Cash" : m === "UPI" ? "UPI" : "Bank/other");

/** One day of a salesman's own collections and, for today, delivered bills that still have money pending. */
export function CollectorDay({ day, isToday }: { day: string; isToday: boolean }) {
  const q = useQuery({ queryKey: [PAY, "daily", day], queryFn: () => api(`/payments/daily?date=${day}`, {}, Daily), refetchInterval: 30_000 });
  const d = useQuery({ queryKey: [PAY, "pending-bills"], enabled: isToday, queryFn: () => api("/deliveries?stage=delivered&limit=200", {}, DeliveryList), refetchInterval: 30_000 });
  if (q.isLoading) return <SkeletonRows />;
  if (q.isError || !q.data) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const t = q.data.totals, pays = q.data.collectors.flatMap(c => c.payments);
  const due = (x: { invoiceTotal?: string | null; paidTotal?: string | null; collectedPending?: string | null }) => (x.invoiceTotal == null ? 0 : num(x.invoiceTotal) - num(x.paidTotal) - num(x.collectedPending));
  const pending = (d.data?.items ?? []).filter(x => due(x) > 0);
  return (
    <>
      <Card><CardHead title={`${isToday ? "Collected today" : `Collected on ${formatDate(day)}`}: ${money(t.total)}`} />
        <div className="x-card-pad"><b>Cash {money(t.cash)} · UPI {money(t.upi)}{num(t.other) > 0 ? ` · Bank/other ${money(t.other)}` : ""}</b>{num(t.waiting) > 0 && <div className="muted">Waiting for office check {money(t.waiting)}</div>}</div></Card>
      <Card><CardHead title="Collections" />
        {pays.length === 0 ? <div className="x-card-pad muted">{isToday ? "No money collected today yet." : "No money collected on this day."}</div> :
          <div className="x-table-wrap"><table className="x-table" aria-label="Collections"><thead><tr><th>Shop</th><th className="num">Amount</th><th>Mode</th></tr></thead><tbody>
            {pays.map((p, i) => <tr key={i}><td>{p.shopName}<div className="muted small">{p.invoiceNumber ?? ""}{p.status === "PENDING" ? " · not checked yet" : ""}</div></td><td className="num">{money(p.amount)}</td><td>{mode(p.method)}</td></tr>)}
          </tbody></table></div>}
      </Card>
      {isToday && d.data && <Card><CardHead title={`Still pending: ${fix(pending.reduce((a, x) => a + due(x), 0))}`} sub="Delivered bills not fully paid" />
        {pending.length === 0 ? <div className="x-card-pad muted">Nothing is pending.</div> :
          <div className="x-table-wrap"><table className="x-table" aria-label="Pending money"><thead><tr><th>Shop</th><th className="num">Paid</th><th className="num">Pending</th></tr></thead><tbody>
            {pending.map(x => <tr key={x.id}><td><Link to={`/deliveries/${x.id}`}>{x.shopName}</Link><div className="muted small">{x.invoiceNumber ?? ""}</div></td><td className="num">{fix(num(x.paidTotal) + num(x.collectedPending))}</td><td className="num"><strong>{fix(due(x))}</strong></td></tr>)}
          </tbody></table></div>}
      </Card>}
    </>
  );
}

type F = z.infer<typeof Figures>;
const modes = (r: F) => [num(r.cash) > 0 && `Cash ${money(r.cash!)}`, num(r.upi) > 0 && `UPI ${money(r.upi!)}`, num(r.other) > 0 && `Bank ${money(r.other!)}`, num(r.waiting) > 0 && `To check ${money(r.waiting!)}`].filter(Boolean).join(" · ");

/** The office's sheet for one day: each shop's previous outstanding, today's bill, what was received and the balance, then bills not yet sent on a vehicle. */
export function DaySheetDialog({ onClose }: { onClose: () => void }) {
  const [day, setDay] = useState(isoDay);
  const q = useQuery({ queryKey: [PAY, "day-sheet", day], queryFn: () => api(`/payments/day-sheet?date=${day}`, {}, Sheet) });
  const row = (label: React.ReactNode, r: F, key: React.Key) => (
    <tr key={key}><td>{label}{modes(r) && <div className="muted small">{modes(r)}</div>}</td><td className="num">{money(r.previous)}</td><td className="num">{money(r.bill)}</td><td className="num">{money(r.received)}</td><td className="num"><strong>{money(r.balance)}</strong></td></tr>);
  return (
    <Modal title="Day sheet" onClose={onClose} wide footer={<Button variant="secondary" onClick={onClose}>Close</Button>}>
      <div style={{ display: "grid", gap: 14 }}>
        <Field label="Date" type="date" value={day} max={isoDay()} onChange={e => e.target.value && setDay(e.target.value)} />
        {q.isLoading ? <SkeletonRows /> : q.isError || !q.data ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : <>
          <div className="x-table-wrap"><table className="x-table" aria-label="Day sheet"><thead><tr><th>Shop</th><th className="num">Previous</th><th className="num">Today bill</th><th className="num">Received</th><th className="num">Balance</th></tr></thead><tbody>
            {row(<strong>All shops ({q.data.shops.length})</strong>, q.data.totals, "total")}
            {q.data.shops.map((x, i) => row(<>{x.shopName}{x.invoiceNumbers && <div className="muted small">{x.invoiceNumbers}</div>}</>, x, i))}
          </tbody></table></div>
          {q.data.shops.length === 0 && <p className="muted">No bills or money on this day.</p>}
          {q.data.notSent.length > 0 && <Banner tone="warn"><b>Bills not sent on a vehicle ({q.data.notSent.length})</b>
            {q.data.notSent.map((x, i) => <div key={i} style={{ display: "flex", justifyContent: "space-between", gap: 12 }}><span>{x.shopName} · {x.invoiceNumber ?? "—"}{x.date ? ` · ${formatDate(x.date)}` : ""}</span><b>{money(x.amount)}</b></div>)}</Banner>}
        </>}
      </div>
    </Modal>
  );
}
