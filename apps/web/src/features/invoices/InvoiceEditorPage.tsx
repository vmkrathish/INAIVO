import { useEffect, useRef, useState } from "react";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { InvoiceDetail } from "@inaivo/contracts";
import { api, ApiError } from "../../lib/api.ts";
import { Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, Field, PageHeader, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { INV, rs, useInvoicesRefresh } from "./shared.tsx";
import { newKey } from "../orders/shared.tsx";
import { normalize, piecesText, totalFor } from "../../lib/qty.ts";
import { fromPaise, toPaise } from "../../lib/format.ts";

const ProductHit = z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), hsnCode: z.string().nullable(), piecesPerCase: z.number().int(), ratePerCase: z.string().nullable() });
const CustomerHit = z.object({ id: z.string().uuid(), shopName: z.string(), ownerName: z.string().nullable().optional(), customerCode: z.string(), city: z.string().nullable().optional(), phone: z.string().nullable().optional() });
type Hit = z.infer<typeof ProductHit>;

interface Line { key: string; productId: string; name: string; code: string; perCase: number; cases: string; pieces: string; rate: string; defaultRate: string | null; lineType: "ORDERED" | "COMPLEMENTARY"; orderItemId?: string }
const num = (v: string) => (v.trim() === "" ? 0 : Number(v));
const whole = (v: string) => /^\d{0,7}$/.test(v.trim());
/** Estimated line amount for the screen only (the server computes the real one): rate per case x pieces / pieces per case, whole paise, half up. */
function estimateLine(l: Line): string | null {
  if (l.lineType === "COMPLEMENTARY") return "0.00";
  const rate = toPaise((l.rate.trim() || l.defaultRate) ?? ""), t = totalFor(l.cases, l.pieces, l.perCase);
  if (rate === null || t === null) return null;
  const per = BigInt(Math.max(1, l.perCase)), n = rate * BigInt(t);
  return fromPaise((n * 2n + per) / (per * 2n));
}
const rateOk = (v: string) => v.trim() === "" || /^\d+(\.\d{1,2})?$/.test(v.trim());

function useDebounced<T>(value: T, ms = 250): T {
  const [v, setV] = useState(value);
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t); }, [value, ms]);
  return v;
}

/** New invoice: from an order or bill request (the lines come from there) or by hand. Edit: only a draft. A rate left empty uses the product's approved price. The server computes every amount. */
export function InvoiceEditorPage() {
  const { id } = useParams(), [params] = useSearchParams(), nav = useNavigate(), toast = useToast(), refresh = useInvoicesRefresh();
  const orderId = params.get("orderId"), billRequestId = params.get("billRequestId");
  const existing = useQuery({ queryKey: [INV, "detail", id], enabled: !!id, queryFn: () => api(`/invoices/${id}`, {}, InvoiceDetail), staleTime: 0, refetchOnWindowFocus: false });
  const key = useRef(newKey());

  // an order or a bill request: make the draft once, then continue in the editor
  const fromSource = useMutation({
    mutationFn: () => orderId ? api("/invoices", { method: "POST", headers: { "Idempotency-Key": key.current }, body: JSON.stringify({ orderId }) }, InvoiceDetail)
      : api(`/invoices/from-bill-request/${billRequestId}`, { method: "POST", headers: { "Idempotency-Key": key.current } }, InvoiceDetail),
    onSuccess: d => { refresh(); nav(`/invoices/${d.id}/edit`, { replace: true }); },
  });
  const started = useRef(false);
  useEffect(() => { if (!id && (orderId || billRequestId) && !started.current) { started.current = true; fromSource.mutate(); } }, [id, orderId, billRequestId]);   // eslint-disable-line react-hooks/exhaustive-deps

  const [customer, setCustomer] = useState<z.infer<typeof CustomerHit> | null>(null), [lines, setLines] = useState<Line[]>([]), [vehicle, setVehicle] = useState(""), [notes, setNotes] = useState("");
  const [payMethod, setPayMethod] = useState("CASH"), [payAmount, setPayAmount] = useState(""), [payRef, setPayRef] = useState(""), [issueNow, setIssueNow] = useState(true);
  const [loadedFor, setLoadedFor] = useState<string | null>(null), [touched, setTouched] = useState(false);
  useEffect(() => {
    const d = existing.data;
    if (!d || loadedFor === d.updatedAt) return;
    setLoadedFor(d.updatedAt); setVehicle(d.vehicleNumber ?? ""); setNotes(d.notes ?? "");
    setLines(d.lines.map((l, i) => {
      const per = l.piecesPerCase ?? 1;
      return { key: `${l.productId}-${i}`, productId: l.productId, name: l.productName, code: l.productCode ?? "", perCase: per, cases: String(Math.floor(l.quantityPieces / per)), pieces: String(l.quantityPieces % per),
        rate: l.lineType === "COMPLEMENTARY" ? "" : (l.ratePerCase ?? ""), defaultRate: null, lineType: l.lineType, orderItemId: l.orderItemId ?? undefined };
    }));
  }, [existing.data, loadedFor]);

  const body = () => ({
    vehicleNumber: vehicle.trim() || undefined, notes: notes.trim() || undefined,
    lines: lines.map(l => { const n = normalize(l.cases, l.pieces, l.perCase) ?? { cases: num(l.cases), loose: num(l.pieces) }; return { productId: l.productId, cases: n.cases, pieces: n.loose, lineType: l.lineType, ...(l.lineType === "ORDERED" && l.rate.trim() ? { ratePerCase: l.rate.trim() } : {}), ...(l.orderItemId ? { orderItemId: l.orderItemId } : {}) }; }),
  });
  const problems = (() => {
    const out: string[] = [];
    if (!id && !customer) out.push("Choose the shop.");
    if (lines.length === 0) out.push("Add at least one product.");
    lines.forEach((l, i) => {
      if (!whole(l.cases) || !whole(l.pieces)) out.push(`Line ${i + 1}: use whole numbers.`);
      else if (num(l.cases) + num(l.pieces) < 1) out.push(`Line ${i + 1}: enter a quantity.`);
      else if (totalFor(l.cases, l.pieces, l.perCase) === null) out.push(`Line ${i + 1}: that quantity is not valid.`);
      if (!rateOk(l.rate)) out.push(`Line ${i + 1}: the rate can have at most 2 decimals.`);
      if (l.lineType === "ORDERED" && !l.rate.trim() && l.defaultRate === null && !existing.data) out.push(`Line ${i + 1}: ${l.name} has no approved price, so enter a rate.`);
    });
    return out;
  })();
  const payTrim = payAmount.trim(), payValid = payTrim === "" || /^\d+(\.\d{1,2})?$/.test(payTrim) && Number(payTrim) > 0;
  if (!id && !payValid) problems.push("Enter the payment received as a number with at most 2 decimals.");
  if (!id && payTrim !== "" && !issueNow) problems.push("A payment can only be recorded on an issued invoice. Tick “Issue the invoice now”.");
  const dupes = new Set(lines.map(l => `${l.productId}|${l.lineType}|${l.orderItemId ?? ""}`)).size !== lines.length;

  const save = useMutation({
    mutationFn: async () => {
      if (id) return { inv: await api(`/invoices/${id}`, { method: "PUT", body: JSON.stringify({ ...body(), expectedUpdatedAt: existing.data!.updatedAt }) }, InvoiceDetail), step: "saved" as const };
      let inv = await api("/invoices", { method: "POST", headers: { "Idempotency-Key": key.current }, body: JSON.stringify({ customerId: customer!.id, ...body() }) }, InvoiceDetail);
      if (!issueNow) return { inv, step: "saved" as const };
      try { inv = await api(`/invoices/${inv.id}/issue`, { method: "POST" }, InvoiceDetail); } catch (e) { return { inv, step: "issue-failed" as const, error: errorText(e) }; }
      if (payTrim === "") return { inv, step: "issued" as const };
      try { inv = await api(`/invoices/${inv.id}/payments`, { method: "POST", body: JSON.stringify({ amount: payTrim, method: payMethod, reference: payRef.trim() || undefined }) }, InvoiceDetail); } catch (e) { return { inv, step: "pay-failed" as const, error: errorText(e) }; }
      return { inv, step: "paid" as const };
    },
    onSuccess: r => {
      refresh();
      if (r.step === "saved") toast.success("Draft saved. Check the preview, then issue it.");
      else if (r.step === "issue-failed") toast.error(`The draft was saved but could not be issued: ${r.error}`);
      else if (r.step === "pay-failed") toast.error(`Invoice ${r.inv.invoiceNumber} was issued, but the payment was not recorded: ${r.error}`);
      else toast.success(r.step === "paid" ? `Invoice ${r.inv.invoiceNumber} issued and payment recorded.` : `Invoice ${r.inv.invoiceNumber} issued.`);
      nav(`/invoices/${r.inv.id}`);
    },
    onError: e => { if (e instanceof ApiError && e.code === "STALE_DRAFT") { existing.refetch(); setLoadedFor(null); } toast.error(errorText(e)); },
  });

  if (fromSource.isError) return <Card><ErrorState error={fromSource.error} onRetry={() => { started.current = false; fromSource.reset(); }} /></Card>;
  if (!id && (orderId || billRequestId)) return <SkeletonRows />;
  if (id && existing.isLoading) return <SkeletonRows onRetry={() => existing.refetch()} />;
  if (id && (existing.isError || !existing.data)) return <ErrorState error={existing.error} onRetry={() => existing.refetch()} />;
  if (existing.data && existing.data.status !== "DRAFT") return <Card><EmptyState icon="file" title="This invoice is no longer a draft" action={<Link className="x-btn" to={`/invoices/${id}`}>View invoice</Link>}>An issued invoice is never edited. Cancel it and re-issue it as a new draft if something must change.</EmptyState></Card>;

  const set = (k: string, patch: Partial<Line>) => { setTouched(true); setLines(ls => ls.map(l => (l.key === k ? { ...l, ...patch } : l))); };
  const add = (h: Hit, lineType: Line["lineType"] = "ORDERED") => { setTouched(true); setLines(ls => [...ls, { key: `${h.productId}-${Date.now()}`, productId: h.productId, name: h.name, code: h.productCode, perCase: h.piecesPerCase, cases: "1", pieces: "0", rate: "", defaultRate: h.ratePerCase, lineType }]); };
  const d = existing.data;
  return (
    <>
      <PageHeader title={d ? `Edit draft${d.invoiceNumber ? ` ${d.invoiceNumber}` : ""}` : "Create Bill"} crumbs={[{ to: "/invoices", label: "Invoices" }, { label: d ? "Edit draft" : "New" }]}
        subtitle={d ? `${d.shopName} · ${d.sourceType === "ORDER" ? `from order ${d.orderNumber ?? ""}` : "manual"}` : "Record a customer’s purchase: pick the shop, add the products, note any payment received. Amounts, balance and credit are calculated by the server."} />
      <div style={{ display: "grid", gap: 16 }}>
        {!d && <Card><CardHead title="Shop" /><div className="x-card-pad"><CustomerPicker value={customer} onChange={c => { setCustomer(c); setTouched(true); }} /></div></Card>}
        <Card>
          <CardHead title="Products" sub="Quantity is cases plus loose pieces. Leave the rate empty to use the approved price; it is never guessed." />
          <div className="x-card-pad"><ProductPicker onPick={h => add(h)} onPickFree={h => add(h, "COMPLEMENTARY")} /></div>
          {lines.length === 0 ? <EmptyState icon="package" title="No products yet">Search above to add the first product.</EmptyState> : (
            <div className="x-table-wrap"><table className="x-table cards x-inv-lines" aria-label="Invoice lines"><thead><tr><th>Product</th><th>Type</th><th className="num">Cases</th><th className="num">Loose pieces</th><th className="num">Rate per case</th><th /></tr></thead><tbody>
              {lines.map((l, i) => (
                <tr key={l.key}><td className="lead">{l.name}<div className="muted small">{l.code} · {l.perCase} per case</div>{(() => { const n = normalize(l.cases, l.pieces, l.perCase), est = estimateLine(l); return n && n.total > 0 ? <div className="small" data-testid="line-total">{piecesText(n.total)}{l.perCase > 1 && (n.cases !== num(l.cases) || n.loose !== num(l.pieces)) ? ` (counts as ${n.cases} ${n.cases === 1 ? "case" : "cases"} + ${piecesText(n.loose)})` : ""}{est !== null && <> · Line total <b>{rs(est)}</b></>}</div> : null; })()}</td>
                  <td data-label="Type">{l.lineType === "COMPLEMENTARY" ? <span className="x-tag">Complementary</span> : "Ordered"}</td>
                  <td className="num" data-label="Cases"><input className="x-input" aria-label={`Cases for ${l.name}`} inputMode="numeric" value={l.cases} onChange={e => set(l.key, { cases: e.target.value })} /></td>
                  <td className="num" data-label="Loose pieces"><input className="x-input" aria-label={`Loose pieces for ${l.name}`} inputMode="numeric" value={l.pieces} onChange={e => set(l.key, { pieces: e.target.value })} /></td>
                  <td className="num" data-label="Rate per case">{l.lineType === "COMPLEMENTARY" ? <span className="muted">Free</span> :
                    <input className="x-input" aria-label={`Rate per case for ${l.name}`} inputMode="decimal" placeholder={l.defaultRate ? `Approved ${rs(l.defaultRate)}` : "Approved price"} value={l.rate} onChange={e => set(l.key, { rate: e.target.value })} />}</td>
                  <td><Button variant="ghost" sm aria-label={`Remove line ${i + 1}`} onClick={() => { setTouched(true); setLines(ls => ls.filter(x => x.key !== l.key)); }}>Remove</Button></td></tr>
              ))}
            </tbody></table></div>)}
        </Card>
        {!d && <Card><CardHead title="Payment received (optional)" sub="Leave the amount empty if nothing was paid yet. It is recorded against the invoice number once issued." /><div className="x-card-pad x-form-grid">
          <SelectField label="Payment method" value={payMethod} onChange={e => setPayMethod(e.target.value)} options={[{ value: "CASH", label: "Cash" }, { value: "UPI", label: "UPI" }, { value: "BANK_TRANSFER", label: "Bank transfer" }, { value: "OTHER", label: "Other" }]} />
          <Field label="Amount received (Rs.)" inputMode="decimal" value={payAmount} onChange={e => setPayAmount(e.target.value.replace(/[^\d.]/g, ""))} />
          <Field label="Payment reference" value={payRef} maxLength={150} onChange={e => setPayRef(e.target.value)} help="Optional: UPI transaction ID, cheque number…" />
          <label style={{ display: "flex", gap: 8, alignItems: "center" }}><input type="checkbox" checked={issueNow} onChange={e => setIssueNow(e.target.checked)} /> Issue the invoice now (untick to keep it as a draft)</label>
        </div></Card>}
        {!d && <Banner tone="info">A bill recorded here creates an invoice and its payment. It does not change godown or vehicle stock; stock moves only through loading, sales and approved stock operations.</Banner>}
        <Card><CardHead title="Details" /><div className="x-card-pad x-form-grid">
          <Field label="Vehicle number" value={vehicle} maxLength={30} onChange={e => { setVehicle(e.target.value); setTouched(true); }} help="Optional. Printed on the invoice." />
          <div className="full"><TextareaField label="Note or reference" value={notes} maxLength={500} onChange={e => { setNotes(e.target.value); setTouched(true); }} help="Optional. Only staff see this; it is not printed." /></div>
        </div></Card>
        {touched && (problems.length > 0 || dupes) && <Banner tone="warn"><ul className="x-inv-blockers">{problems.map(p => <li key={p}>{p}</li>)}{dupes && <li>A product can appear once per type. Combine the duplicate lines.</li>}</ul></Banner>}
        <div className="x-form-foot" style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
          <Button loading={save.isPending} disabled={problems.length > 0 || dupes || save.isPending || !!(!id && !customer)} onClick={() => save.mutate()}>{!d && issueNow ? (payTrim ? "Save, issue and record payment" : "Save and issue invoice") : "Save draft and preview"}</Button>
          <Button variant="secondary" onClick={() => nav(d ? `/invoices/${d.id}` : "/invoices")}>Cancel</Button>
        </div>
      </div>
    </>
  );
}

function CustomerPicker({ value, onChange }: { value: z.infer<typeof CustomerHit> | null; onChange: (c: z.infer<typeof CustomerHit> | null) => void }) {
  const [text, setText] = useState(""), q = useDebounced(text.trim());
  const r = useQuery({ queryKey: [INV, "lookup", "customers", q], queryFn: () => api(`/invoices/lookup/customers?${new URLSearchParams(q ? { search: q } : {})}`, {}, z.array(CustomerHit)), staleTime: 30_000 });
  if (value) return <div className="x-inv-picked"><div><b>{value.shopName}</b><div className="muted small">{value.customerCode}{value.city ? ` · ${value.city}` : ""}</div></div><Button variant="secondary" sm onClick={() => onChange(null)}>Change</Button></div>;
  return (
    <div className="x-inv-pick">
      <Field label="Find a shop" value={text} onChange={e => setText(e.target.value)} placeholder="Shop, owner, phone or customer ID" autoComplete="off" />
      {r.isError ? <ErrorState error={r.error} onRetry={() => r.refetch()} /> : (
        <ul className="x-inv-hits" aria-label="Shops">{(r.data ?? []).map(c => <li key={c.id}><button type="button" onClick={() => onChange(c)}><b>{c.shopName}</b><span className="muted small"> {c.customerCode}{c.city ? ` · ${c.city}` : ""}</span></button></li>)}
          {r.data && r.data.length === 0 && <li className="muted small">No shop matches.</li>}</ul>)}
    </div>
  );
}

function ProductPicker({ onPick, onPickFree }: { onPick: (h: Hit) => void; onPickFree: (h: Hit) => void }) {
  const [text, setText] = useState(""), q = useDebounced(text.trim());
  const r = useQuery({ queryKey: [INV, "lookup", "products", q], enabled: q.length > 0, queryFn: () => api(`/invoices/lookup/products?${new URLSearchParams({ search: q })}`, {}, z.array(ProductHit)), staleTime: 30_000 });
  return (
    <div className="x-inv-pick">
      <Field label="Add a product" value={text} onChange={e => setText(e.target.value)} placeholder="Search by name or code" autoComplete="off" />
      {text.trim() && (r.isError ? <ErrorState error={r.error} onRetry={() => r.refetch()} /> : (
        <ul className="x-inv-hits" aria-label="Products">{(r.data ?? []).map(h => (
          <li key={h.productId}><span><b>{h.name}</b><span className="muted small"> {h.productCode} · {h.piecesPerCase} per case · {h.ratePerCase ? `approved ${rs(h.ratePerCase)}` : "no approved price"}</span></span>
            <span className="x-inv-hit-actions"><Button sm variant="secondary" onClick={() => { onPick(h); setText(""); }}>Add</Button><Button sm variant="ghost" onClick={() => { onPickFree(h); setText(""); }}>Add as complementary</Button></span></li>))}
          {r.data && r.data.length === 0 && <li className="muted small">No product matches.</li>}</ul>))}
    </div>
  );
}
