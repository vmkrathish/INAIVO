import { useEffect, useRef, useState } from "react";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { InvoiceDetail } from "@inaivo/contracts";
import { api, ApiError } from "../../lib/api.ts";
import { Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, Field, PageHeader, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { INV, rs, useInvoicesRefresh } from "./shared.tsx";
import { newKey } from "../orders/shared.tsx";

const ProductHit = z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), hsnCode: z.string().nullable(), piecesPerCase: z.number().int(), ratePerCase: z.string().nullable() });
const CustomerHit = z.object({ id: z.string().uuid(), shopName: z.string(), ownerName: z.string().nullable().optional(), customerCode: z.string(), city: z.string().nullable().optional(), phone: z.string().nullable().optional() });
type Hit = z.infer<typeof ProductHit>;

interface Line { key: string; productId: string; name: string; code: string; perCase: number; cases: string; pieces: string; rate: string; defaultRate: string | null; lineType: "ORDERED" | "COMPLEMENTARY"; orderItemId?: string }
const num = (v: string) => (v.trim() === "" ? 0 : Number(v));
const whole = (v: string) => /^\d{0,7}$/.test(v.trim());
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
    lines: lines.map(l => ({ productId: l.productId, cases: num(l.cases), pieces: num(l.pieces), lineType: l.lineType, ...(l.lineType === "ORDERED" && l.rate.trim() ? { ratePerCase: l.rate.trim() } : {}), ...(l.orderItemId ? { orderItemId: l.orderItemId } : {}) })),
  });
  const problems = (() => {
    const out: string[] = [];
    if (!id && !customer) out.push("Choose the shop.");
    if (lines.length === 0) out.push("Add at least one product.");
    lines.forEach((l, i) => {
      if (!whole(l.cases) || !whole(l.pieces)) out.push(`Line ${i + 1}: use whole numbers.`);
      else if (num(l.cases) + num(l.pieces) < 1) out.push(`Line ${i + 1}: enter a quantity.`);
      else if (num(l.pieces) >= l.perCase && l.perCase > 1) out.push(`Line ${i + 1}: loose pieces must be fewer than ${l.perCase} (one case).`);
      if (!rateOk(l.rate)) out.push(`Line ${i + 1}: the rate can have at most 2 decimals.`);
      if (l.lineType === "ORDERED" && !l.rate.trim() && l.defaultRate === null && !existing.data) out.push(`Line ${i + 1}: ${l.name} has no approved price, so enter a rate.`);
    });
    return out;
  })();
  const dupes = new Set(lines.map(l => `${l.productId}|${l.lineType}|${l.orderItemId ?? ""}`)).size !== lines.length;

  const save = useMutation({
    mutationFn: async () => id
      ? api(`/invoices/${id}`, { method: "PUT", body: JSON.stringify({ ...body(), expectedUpdatedAt: existing.data!.updatedAt }) }, InvoiceDetail)
      : api("/invoices", { method: "POST", headers: { "Idempotency-Key": key.current }, body: JSON.stringify({ customerId: customer!.id, ...body() }) }, InvoiceDetail),
    onSuccess: d => { refresh(); toast.success("Draft saved. Check the preview, then issue it."); nav(`/invoices/${d.id}`); },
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
      <PageHeader title={d ? `Edit draft${d.invoiceNumber ? ` ${d.invoiceNumber}` : ""}` : "New invoice"} crumbs={[{ to: "/invoices", label: "Invoices" }, { label: d ? "Edit draft" : "New" }]}
        subtitle={d ? `${d.shopName} · ${d.sourceType === "ORDER" ? `from order ${d.orderNumber ?? ""}` : "manual"}` : "Pick the shop and the products. Amounts, balance and credit are calculated when you save."} />
      <div style={{ display: "grid", gap: 16 }}>
        {!d && <Card><CardHead title="Shop" /><div className="x-card-pad"><CustomerPicker value={customer} onChange={c => { setCustomer(c); setTouched(true); }} /></div></Card>}
        <Card>
          <CardHead title="Products" sub="Quantity is cases plus loose pieces. Leave the rate empty to use the approved price; it is never guessed." />
          <div className="x-card-pad"><ProductPicker onPick={h => add(h)} onPickFree={h => add(h, "COMPLEMENTARY")} /></div>
          {lines.length === 0 ? <EmptyState icon="package" title="No products yet">Search above to add the first product.</EmptyState> : (
            <div className="x-table-wrap"><table className="x-table cards x-inv-lines" aria-label="Invoice lines"><thead><tr><th>Product</th><th>Type</th><th className="num">Cases</th><th className="num">Loose pieces</th><th className="num">Rate per case</th><th /></tr></thead><tbody>
              {lines.map((l, i) => (
                <tr key={l.key}><td className="lead">{l.name}<div className="muted small">{l.code} · {l.perCase} per case</div></td>
                  <td data-label="Type">{l.lineType === "COMPLEMENTARY" ? <span className="x-tag">Complementary</span> : "Ordered"}</td>
                  <td className="num" data-label="Cases"><input className="x-input" aria-label={`Cases for ${l.name}`} inputMode="numeric" value={l.cases} onChange={e => set(l.key, { cases: e.target.value })} /></td>
                  <td className="num" data-label="Loose pieces"><input className="x-input" aria-label={`Loose pieces for ${l.name}`} inputMode="numeric" value={l.pieces} onChange={e => set(l.key, { pieces: e.target.value })} /></td>
                  <td className="num" data-label="Rate per case">{l.lineType === "COMPLEMENTARY" ? <span className="muted">Free</span> :
                    <input className="x-input" aria-label={`Rate per case for ${l.name}`} inputMode="decimal" placeholder={l.defaultRate ? `Approved ${rs(l.defaultRate)}` : "Approved price"} value={l.rate} onChange={e => set(l.key, { rate: e.target.value })} />}</td>
                  <td><Button variant="ghost" sm aria-label={`Remove line ${i + 1}`} onClick={() => { setTouched(true); setLines(ls => ls.filter(x => x.key !== l.key)); }}>Remove</Button></td></tr>
              ))}
            </tbody></table></div>)}
        </Card>
        <Card><CardHead title="Details" /><div className="x-card-pad x-form-grid">
          <Field label="Vehicle number" value={vehicle} maxLength={30} onChange={e => { setVehicle(e.target.value); setTouched(true); }} help="Optional. Printed on the invoice." />
          <div className="full"><TextareaField label="Internal note" value={notes} maxLength={500} onChange={e => { setNotes(e.target.value); setTouched(true); }} help="Optional. Only staff see this; it is not printed." /></div>
        </div></Card>
        {touched && (problems.length > 0 || dupes) && <Banner tone="warn"><ul className="x-inv-blockers">{problems.map(p => <li key={p}>{p}</li>)}{dupes && <li>A product can appear once per type. Combine the duplicate lines.</li>}</ul></Banner>}
        <div className="x-form-foot" style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
          <Button loading={save.isPending} disabled={problems.length > 0 || dupes} onClick={() => save.mutate()}>Save draft and preview</Button>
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
