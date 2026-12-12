import { useEffect, useMemo, useRef, useState } from "react";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";
import { useMutation, useQueries, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { InvoiceDetail, RouteRow, Vehicle, discountError } from "@inaivo/contracts";
import { api, ApiError } from "../../lib/api.ts";
import { Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, Field, PageHeader, SelectField, SkeletonRows, TextareaField, Thumb, useToast } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { INV, rs, useInvoicesRefresh } from "./shared.tsx";
import { newKey } from "../orders/shared.tsx";
import { reconcile, describe as describeQty, describeProduct, formatQty, lineAmountPaise, parseQty, pieceRatePaise, piecesText } from "../../lib/qty.ts";
import { fromPaise, toPaise } from "../../lib/format.ts";
import { validUpiRef } from "../payments/types.ts";

const ProductHit = z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), hsnCode: z.string().nullable(), piecesPerCase: z.number().int(), ratePerCase: z.string().nullable(), pieceMrp: z.string().nullable().optional(),
  brand: z.string().nullable().optional(), imageFileId: z.string().uuid().nullable().optional(), sellablePieces: z.number().int().optional() });
const CustomerHit = z.object({ id: z.string().uuid(), shopName: z.string(), ownerName: z.string().nullable().optional(), customerCode: z.string(), city: z.string().nullable().optional(), phone: z.string().nullable().optional(),
  routeId: z.string().uuid().nullable().optional(), routeName: z.string().nullable().optional(), routeCode: z.string().nullable().optional() });
type Hit = z.infer<typeof ProductHit>;

interface Line { key: string; productId: string; name: string; code: string; brand?: string | null; imageFileId?: string | null; perCase: number; qty: string; pieceMrp: string | null; rate: string; defaultRate: string | null; lineType: "ORDERED" | "COMPLEMENTARY"; orderItemId?: string; note?: string }
/** The bill keeps one quantity string in the cases.pieces notation (5.02 = 5 cases and 2 pieces); the two boxes edit its two halves, so every rule that reads it is unchanged. */
const splitQty = (qty: string) => { const i = qty.indexOf("."); return i < 0 ? { cases: qty, loose: "" } : { cases: qty.slice(0, i), loose: qty.slice(i + 1).replace(/^0+(?=\d)/, "") }; };
const joinQty = (cases: string, loose: string) => { const c = cases.replace(/\D/g, "").slice(0, 6), l = loose.replace(/\D/g, "").slice(0, 3); return l === "" ? c : `${c}.${l}`; };
/** Typing in either box converts at once with the product's own pack size (13 loose at 12 per case becomes 1 case + 1 piece; at 1 per case loose pieces become cases). The total is kept; only digits are accepted. */
const normQty = (cases: string, loose: string, perCase: number, cap?: number) => { const r = reconcile(cases, loose, perCase, cap); return joinQty(r.cases, r.loose === "" && r.cases !== "" ? "" : r.loose); };
/** The quantity the boxes must show, and the note to give when it was reduced to what the godown can still sell (never an excessive value left in the boxes). */
function fitQty(cases: string, loose: string, perCase: number, cap: number | undefined): { qty: string; note?: string } {
  const r = reconcile(cases, loose, perCase, cap);
  return { qty: joinQty(r.cases, r.loose === "" && r.cases !== "" ? "" : r.loose), note: cap !== undefined && r.capped && r.total === cap ? (cap === 0 ? "Nothing is available in the godown." : `Adjusted to the maximum available: ${cap < perCase ? `${cap} ${cap === 1 ? "piece" : "pieces"}` : describeQty(cap, perCase)}.`) : undefined };
}
/** Estimated line amount for the screen only (the server computes the real one): whole cases x case rate + loose pieces x piece rate, in whole paise. */
function estimateLine(l: Line): string | null {
  if (l.lineType === "COMPLEMENTARY") return "0.00";
  const rate = toPaise((l.rate.trim() || l.defaultRate) ?? ""), q = parseQty(l.qty, l.perCase);
  if (rate === null || !q.ok) return null;
  return fromPaise(lineAmountPaise(rate, q.cases, q.loose, l.perCase));
}
const casesAndPieces = (c: number, l: number) => `${c} ${c === 1 ? "case" : "cases"}${l > 0 ? ` + ${l} ${l === 1 ? "piece" : "pieces"}` : ""}`;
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
  const [discType, setDiscType] = useState<"NONE" | "FIXED" | "PERCENT">("NONE"), [discValue, setDiscValue] = useState(""), [discReason, setDiscReason] = useState(""), [discDirty, setDiscDirty] = useState(false);
  useEffect(() => {
    const d = existing.data;
    if (!d || loadedFor === d.updatedAt) return;
    setLoadedFor(d.updatedAt); setVehicle(d.vehicleNumber ?? ""); setNotes(d.notes ?? "");
    setDiscType(d.discountType ?? "NONE"); setDiscValue(d.discountValue ?? ""); setDiscReason(d.discountReason ?? ""); setDiscDirty(false);
    setLines(d.lines.map((l, i) => {
      const per = l.piecesPerCase ?? 1;
      return { key: `${l.productId}-${i}`, productId: l.productId, name: l.productName, code: l.productCode ?? "", perCase: per, qty: formatQty(l.quantityPieces, per), pieceMrp: l.pieceMrp ?? null,
        rate: l.lineType === "COMPLEMENTARY" ? "" : (l.ratePerCase ?? ""), defaultRate: null, lineType: l.lineType, orderItemId: l.orderItemId ?? undefined };
    }));
  }, [existing.data, loadedFor]);

  const checkStock = !existing.data || existing.data.sourceType === "MANUAL";
  const codes = useMemo(() => [...new Set(lines.map(l => l.code).filter(Boolean))], [lines]);
  const stockQs = useQueries({ queries: codes.map(c => ({ queryKey: [INV, "lookup", "products", c], enabled: checkStock, queryFn: () => api(`/invoices/lookup/products?${new URLSearchParams({ search: c })}`, {}, z.array(ProductHit)), staleTime: 15_000, refetchInterval: 30_000 })) });
  const sellable = (productId: string): number | undefined => {
    if (!checkStock) return undefined;
    for (const q of stockQs) { const h = q.data?.find(x => x.productId === productId); if (h?.sellablePieces !== undefined) return h.sellablePieces; }
    return undefined;
  };

  /** What this line may still take: the godown's sellable stock minus what the other lines of the same product already use (the server adds them together too). */
  const capFor = (ls: Line[], l: Line): number | undefined => {
    const av = sellable(l.productId);
    if (av === undefined) return undefined;
    const others = ls.reduce((t, x) => { if (x.key === l.key || x.productId !== l.productId) return t; const p = parseQty(x.qty, x.perCase); return t + (p.ok ? p.total : 0); }, 0);
    return Math.max(0, av - others);
  };
  // when the stock figures arrive or change, lines already on the bill are brought within them too (idempotent: a fitted line is left alone)
  const stockKey = stockQs.map(q => (q.data ?? []).map(h => `${h.productId}:${h.sellablePieces}`).join(",")).join("|");
  useEffect(() => {
    if (!checkStock) return;
    setLines(ls => {
      let changed = false;
      const next = ls.map(l => {
        const p = parseQty(l.qty, l.perCase), cap = capFor(ls, l);
        if (!p.ok || cap === undefined || p.total <= cap) return l;
        const f = fitQty(String(p.cases), String(p.loose), l.perCase, cap);
        changed = true; return { ...l, qty: f.qty, note: f.note };
      });
      return changed ? next : ls;
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [stockKey, checkStock]);

  const body = () => ({
    vehicleNumber: vehicle.trim() || undefined, notes: notes.trim() || undefined,
    ...(converting && discDirty ? { discount: { type: discType, value: discType === "NONE" ? "0" : discValue.trim(), reason: discReason.trim() || undefined } } : {}),
    lines: lines.map(l => { const q = parseQty(l.qty, l.perCase), n = q.ok ? q : { cases: 0, loose: 0 }; return { productId: l.productId, cases: n.cases, pieces: n.loose, lineType: l.lineType, ...(l.lineType === "ORDERED" && l.rate.trim() ? { ratePerCase: l.rate.trim() } : {}), ...(l.orderItemId ? { orderItemId: l.orderItemId } : {}) }; }),
  });
  const converting = existing.data?.sourceType === "ORDER";   // the discount belongs to turning an order into an invoice, not to the Create Bill screen
  const estSubtotal = lines.reduce((t, l) => t + (toPaise(estimateLine(l) ?? "") ?? 0n), 0n);
  const discErr = converting ? discountError(discType, discValue, Number(estSubtotal) / 100) : null;
  const discPaise = BigInt(Math.round(Number(discValue || "0") * 100));   // whole paise; percent is value x 100 hundredths of a percent
  const estDiscount = discType === "NONE" || discErr || !discValue.trim() ? 0n : discType === "PERCENT" ? (estSubtotal * discPaise + 5000n) / 10000n : discPaise;
  const problems = (() => {
    const out: string[] = [];
    if (discErr) out.push(discErr);
    if (!id && !customer) out.push("Choose the shop.");
    if (lines.length === 0) out.push("Add at least one product.");
    lines.forEach((l, i) => {
      const q = parseQty(l.qty, l.perCase);
      if (!q.ok) out.push(`Line ${i + 1}: ${q.message}.`);
      else { const av = capFor(lines, l); if (av !== undefined && q.total > av) out.push(`Line ${i + 1}: only ${describeQty(av, l.perCase)} available in the godown.`); }
      if (!rateOk(l.rate)) out.push(`Line ${i + 1}: the rate can have at most 2 decimals.`);
      if (l.lineType === "ORDERED" && !l.rate.trim() && l.defaultRate === null && !existing.data) out.push(`Line ${i + 1}: ${l.name} has no approved price, so enter a rate.`);
    });
    return out;
  })();
  const payTrim = payAmount.trim(), payValid = payTrim === "" || /^\d+(\.\d{1,2})?$/.test(payTrim) && Number(payTrim) > 0;
  if (!id && !payValid) problems.push("Enter the payment received as a number with at most 2 decimals.");
  const upiRefBad = !id && payTrim !== "" && payMethod === "UPI" && !validUpiRef(payRef);   // the database requires a 6-40 character UPI transaction reference (migration 0043)
  if (upiRefBad) problems.push("A UPI payment needs its transaction reference: 6-40 letters, digits or . _ @ / -");
  if (!id && payTrim !== "" && !issueNow) problems.push("A payment can only be recorded on an issued invoice. Choose “Issue invoice now”.");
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
  const add = (h: Hit, lineType: Line["lineType"] = "ORDERED") => { setTouched(true); setLines(ls => [...ls, { key: `${h.productId}-${Date.now()}`, productId: h.productId, name: h.name, code: h.productCode, brand: h.brand, imageFileId: h.imageFileId, perCase: h.piecesPerCase, qty: "1", pieceMrp: h.pieceMrp ?? null, rate: "", defaultRate: h.ratePerCase, lineType }]); };
  const d = existing.data;
  const nLines = lines.length, recv = payTrim !== "" && payValid && !id ? (toPaise(payTrim) ?? 0n) : 0n;
  const afterDisc = estSubtotal - estDiscount, balance = afterDisc > recv ? afterDisc - recv : 0n;
  const blocked = problems.length > 0 || dupes || save.isPending || !!(!id && !customer);
  const primary = !d && issueNow ? (payTrim ? "Save, issue and record payment" : "Save and issue invoice") : "Save draft and preview";
  return (
    <>
      <PageHeader title={d ? `Edit draft${d.invoiceNumber ? ` ${d.invoiceNumber}` : ""}` : "Create Bill"} crumbs={[{ to: "/invoices", label: "Invoices" }, { label: d ? "Edit draft" : "New" }]}
        subtitle={d ? `${d.shopName} · ${d.sourceType === "ORDER" ? `from order ${d.orderNumber ?? ""}` : "manual"}` : "Record a customer’s purchase: pick the shop, add the products, note any payment received. Amounts, balance and credit are calculated by the server."} />
      <div className="x-bill">
        <div className="x-bill-main">
          {!d && <Card><CardHead title="1 · Shop" sub="Search first; narrow by route if you like." /><div className="x-card-pad"><CustomerPicker value={customer} onChange={c => { setCustomer(c); setTouched(true); }} /></div></Card>}
          <Card>
            <CardHead title={d ? "Products" : "2 · Products"} sub="Enter whole cases and loose pieces in separate boxes: 3 cases; 3 loose pieces; or 5 cases and 2 pieces. Leave the case rate empty to use the approved price; it is never guessed." />
            <div className="x-card-pad"><ProductPicker onPick={h => add(h)} onPickFree={h => add(h, "COMPLEMENTARY")} /></div>
            {lines.length === 0 ? <div className="x-bill-empty"><span aria-hidden="true"><Icon name="package" /></span><div><b>No products yet</b><div className="muted small">Search above to add the first product.</div></div></div> : (
              <div className="x-card-pad x-bill-lines" role="group" aria-label="Invoice lines">
                {lines.map((l, i) => { const q = parseQty(l.qty, l.perCase), est = estimateLine(l), caseP = toPaise((l.rate.trim() || l.defaultRate) ?? ""), av = capFor(lines, l);
                  const over = q.ok && av !== undefined && q.total > av, bad = !q.ok || over, free = l.lineType === "COMPLEMENTARY"; return (
                  <div key={l.key} data-testid="invoice-line" className={`x-bill-line${bad ? " bad" : ""}${free ? " free" : ""}`}>
                    <div className="x-bill-line-head">
                      <span className="x-bill-no" aria-label={`Line ${i + 1}`}>{i + 1}</span>
                      <Thumb fileId={l.imageFileId} name={l.name} viewable={false} />
                      <div className="info"><b data-testid="line-description">{describeProduct(l.name, l.perCase, free)}</b>
                        <div className="muted small">{l.code}{l.brand ? ` · ${l.brand}` : ""}</div></div>
                      <Button variant="ghost" sm aria-label={`Remove line ${i + 1}`} onClick={() => { setTouched(true); setLines(ls => ls.filter(x => x.key !== l.key)); }}>Remove</Button>
                    </div>
                    <div className="x-bill-line-body">
                      <div className="x-qty-cell">
                        <div className="x-qty-pair" data-testid="qty-pair">
                          <label className="x-qty-box x-qty-box--cases"><span className="x-qty-tag">Cases</span>
                            <input className="x-input x-qty-input" inputMode="numeric" maxLength={7} autoComplete="off" placeholder="Enter number of cases" aria-label={`Cases for ${l.name}`} aria-invalid={bad || undefined} value={splitQty(l.qty).cases}
                              onChange={e => { const f = fitQty(e.target.value, splitQty(l.qty).loose, l.perCase, av); set(l.key, { qty: f.qty, note: f.note }); }} /></label>
                          <label className="x-qty-box x-qty-box--loose"><span className="x-qty-tag">Loose Pieces</span>
                            <input className="x-input x-qty-input" inputMode="numeric" maxLength={7} autoComplete="off" placeholder="Enter number of pieces" aria-label={`Loose pieces for ${l.name}`} aria-invalid={bad || undefined} value={splitQty(l.qty).loose}
                              onChange={e => { const f = fitQty(splitQty(l.qty).cases, e.target.value, l.perCase, av); set(l.key, { qty: f.qty, note: f.note }); }} /></label>
                        </div>
                        <div className="muted small x-qty-pack" data-testid="pack-size">{`1 case = ${l.perCase} ${l.perCase === 1 ? "piece" : "pieces"}. Extra loose pieces turn into cases automatically.`}</div>
                        <div className={`small ${bad ? "x-err" : "muted"}`} data-testid="qty-hint" role={bad ? "alert" : undefined}>{!q.ok ? q.message : over ? `Only ${describeQty(av!, l.perCase)} available in the godown. You asked for ${describeQty(q.total, l.perCase)}; reduce it to the maximum or less.` : `${casesAndPieces(q.cases, q.loose)} = ${piecesText(q.total)}`}</div>
                        {l.note && !bad && <div className="small x-qty-note" role="status" data-testid="qty-note">{l.note}</div>}
                        {over && av! > 0 && <Button variant="ghost" sm data-testid="use-max" onClick={() => set(l.key, { qty: normQty(String(Math.floor(av! / l.perCase)), String(av! % l.perCase), l.perCase), note: undefined })}>Use the maximum ({describeQty(av!, l.perCase)})</Button>}
                      </div>
                      <dl className="x-bill-prices">
                        <div><dt>Piece MRP</dt><dd>{l.pieceMrp ? rs(l.pieceMrp) : "—"}</dd></div>
                        <div><dt>Piece rate</dt><dd data-testid="piece-rate">{free ? rs("0.00") : caseP === null ? "—" : rs(fromPaise(pieceRatePaise(caseP, l.perCase)))}</dd></div>
                        <div className="rate"><dt>Case rate</dt><dd>{free ? <span className="muted">Free</span> :
                          <input className="x-input x-rate-input" inputMode="decimal" aria-label={`Case rate for ${l.name}`} placeholder={l.defaultRate ? rs(l.defaultRate).replace("₹", "") : "Rate"} value={l.rate} onChange={e => set(l.key, { rate: e.target.value })} />}</dd></div>
                        <div className="total"><dt>Line total</dt><dd data-testid="line-total"><b>{est !== null ? rs(est) : "—"}</b></dd></div>
                      </dl>
                    </div>
                  </div>); })}
              </div>)}
          </Card>
          {converting && <Card>
            <CardHead title="Discount" sub="Optional. Give this shop a fixed amount or a percentage off the bill. It is shown separately on the invoice and recorded with your name and the time." />
            <div className="x-card-pad x-form-grid">
              <SelectField label="Discount type" value={discType} onChange={e => { setDiscType(e.target.value as "NONE" | "FIXED" | "PERCENT"); setDiscDirty(true); setTouched(true); }}
                options={[{ value: "NONE", label: "No discount" }, { value: "FIXED", label: "Fixed amount (₹)" }, { value: "PERCENT", label: "Percentage (%)" }]} />
              {discType !== "NONE" && <Field label={discType === "PERCENT" ? "Percentage off (%)" : "Amount off (₹)"} inputMode="decimal" value={discValue} error={discErr ?? undefined}
                onChange={e => { setDiscValue(e.target.value.replace(/[^\d.]/g, "")); setDiscDirty(true); setTouched(true); }} />}
              {discType !== "NONE" && <div className="full"><Field label="Reason or remarks" value={discReason} maxLength={300} onChange={e => { setDiscReason(e.target.value); setDiscDirty(true); }} help="Optional, e.g. negotiated rate or festival offer." /></div>}
              {d?.discountSource === "CUSTOMER_POLICY" && !discDirty && <div className="full"><Banner tone="info">This is the shop's standing discount, copied onto this bill. Change or remove it here if this bill is different.</Banner></div>}
              <div className="full small muted" data-testid="discount-estimate">Bill amount {rs(fromPaise(estSubtotal))}{estDiscount > 0n ? ` · discount ${rs(fromPaise(estDiscount))} · after discount ${rs(fromPaise(estSubtotal - estDiscount))}` : ""}. The final amounts, tax and round-off are calculated by the server when you save.</div>
            </div>
          </Card>}
          {!d && <Card><CardHead title="3 · Payment received" sub="All optional. Leave the amount empty if nothing was paid yet. It is recorded against the invoice number once issued." /><div className="x-card-pad x-form-grid x-pay-grid">
            <SelectField label="Payment method" value={payMethod} onChange={e => setPayMethod(e.target.value)} options={[{ value: "CASH", label: "Cash" }, { value: "UPI", label: "UPI" }, { value: "BANK_TRANSFER", label: "Bank transfer" }, { value: "OTHER", label: "Other" }]} />
            <Field label="Amount received (₹)" inputMode="decimal" value={payAmount} onChange={e => setPayAmount(e.target.value.replace(/[^\d.]/g, ""))} placeholder="0.00" error={payValid ? undefined : "Enter an amount such as 500 or 500.50"} help={payValid ? "Optional. Leave empty if nothing was paid." : undefined} />
            <Field label="Payment reference" value={payRef} maxLength={150} onChange={e => setPayRef(e.target.value)} error={upiRefBad ? "Enter the UPI transaction reference: 6-40 letters, digits or . _ @ / -" : undefined} help={payMethod === "UPI" ? "Required for UPI when an amount is entered." : "Optional: cheque number, bank reference…"} />
          </div></Card>}
          {!d && <Banner tone="info">A bill recorded here creates an invoice and its payment. It does not change godown or vehicle stock; stock moves only through loading, sales and approved stock operations.</Banner>}
          <Card><CardHead title={d ? "Details" : "Details (optional)"} /><div className="x-card-pad x-form-grid">
            <VehiclePicker value={vehicle} onChange={v => { setVehicle(v); setTouched(true); }} />
            <div className="full"><TextareaField label="Note or reference" value={notes} maxLength={500} onChange={e => { setNotes(e.target.value); setTouched(true); }} help="Optional. Only staff see this; it is not printed." /></div>
          </div></Card>
        </div>
        <aside className="x-bill-side" aria-label="Bill summary">
          <Card className="x-bill-summary">
            <CardHead title="Bill summary" sub={nLines ? `${nLines} ${nLines === 1 ? "product line" : "product lines"}` : "Add products to see the amounts"} />
            <div className="x-card-pad">
              {nLines === 0 ? <div className="muted small">Nothing to total yet.</div> : <dl className="x-sum" data-testid="bill-summary">
                <div><dt>Gross amount</dt><dd>{rs(fromPaise(estSubtotal))}</dd></div>
                {converting && estDiscount > 0n && <div><dt>Discount applied</dt><dd>− {rs(fromPaise(estDiscount))}</dd></div>}
                <div className="strong"><dt>Payable (estimate)</dt><dd>{rs(fromPaise(afterDisc))}</dd></div>
                {!d && <div><dt>Amount received</dt><dd>{rs(fromPaise(recv))}</dd></div>}
                {!d && <div className="due"><dt>Balance due (estimate)</dt><dd>{rs(fromPaise(balance))}</dd></div>}
              </dl>}
              <p className="x-sum-note small muted">Prices are GST-inclusive. These figures add up the lines on screen; the server calculates the final invoice (tax split, round-off, credit) when you save.</p>
            </div>
          </Card>
          {touched && (problems.length > 0 || dupes) && <Banner tone="warn"><ul className="x-inv-blockers">{problems.map(p => <li key={p}>{p}</li>)}{dupes && <li>A product can appear once per type. Combine the duplicate lines.</li>}</ul></Banner>}
          <div className="x-bill-actions">
            {!d && <fieldset className="x-mode"><legend>What happens when you save?</legend>
              <label className={`x-mode-opt${issueNow ? " on" : ""}`}><input type="radio" name="bill-mode" checked={issueNow} onChange={() => setIssueNow(true)} /><span><b>Issue invoice now</b><small>Creates the numbered invoice and records any payment.</small></span></label>
              <label className={`x-mode-opt${!issueNow ? " on" : ""}`}><input type="radio" name="bill-mode" checked={!issueNow} onChange={() => setIssueNow(false)} /><span><b>Save as draft</b><small>Keeps an unnumbered draft to check and issue later. No payment can be recorded yet.</small></span></label>
            </fieldset>}
            <div className="x-bill-bar">
              <Button variant="secondary" onClick={() => nav(d ? `/invoices/${d.id}` : "/invoices")}>Cancel</Button>
              <Button loading={save.isPending} disabled={blocked} onClick={() => save.mutate()}>{primary}</Button>
            </div>
          </div>
        </aside>
      </div>
    </>
  );
}

const rows = <T,>(q: { data?: T[] }) => q.data ?? [];

/** Shops appear only after something is typed (never the whole customer list). A route narrows the matches; both work together. */
function CustomerPicker({ value, onChange }: { value: z.infer<typeof CustomerHit> | null; onChange: (c: z.infer<typeof CustomerHit> | null) => void }) {
  const [text, setText] = useState(""), [routeId, setRouteId] = useState(""), q = useDebounced(text.trim());
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000 });
  const r = useQuery({ queryKey: [INV, "lookup", "customers", q, routeId], enabled: q.length > 0,
    queryFn: () => api(`/invoices/lookup/customers?${new URLSearchParams({ search: q, ...(routeId ? { routeId } : {}) })}`, {}, z.array(CustomerHit)), staleTime: 30_000 });
  if (value) {
    const facts: [string, string | null | undefined][] = [["Contact / owner", value.ownerName], ["Phone", value.phone], ["Customer ID", value.customerCode], ["Route", value.routeName ? `${value.routeName}${value.routeCode ? ` (${value.routeCode})` : ""}` : null]];
    return (
      <div className="x-shop-card" data-testid="shop-summary">
        <div className="head"><div className="name">{value.shopName}</div><Button variant="secondary" sm onClick={() => onChange(null)}>Change</Button></div>
        <dl className="x-shop-facts">{facts.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v || "Not recorded"}</dd></div>)}</dl>
      </div>
    );
  }
  const searching = q.length > 0;
  return (
    <div className="x-inv-pick">
      <div className="x-shop-filter">
        <Field label="Find a shop" value={text} onChange={e => setText(e.target.value)} placeholder="Shop, owner, phone or customer ID" autoComplete="off" />
        <SelectField label="Route" value={routeId} onChange={e => setRouteId(e.target.value)} placeholder="All Routes" options={rows(routes).filter(x => x.active).map(x => ({ value: x.id, label: `${x.name}${x.code ? ` (${x.code})` : ""}` }))} />
        <Button variant="secondary" disabled={!text && !routeId} onClick={() => { setText(""); setRouteId(""); }}>Clear</Button>
      </div>
      {!searching ? <small className="muted" data-testid="shop-hint">Type a shop name, owner, phone number or customer ID to find a shop.</small>
        : r.isError ? <ErrorState error={r.error} onRetry={() => r.refetch()} /> : (
        <ul className="x-inv-hits" aria-label="Shops">{(r.data ?? []).map(c => <li key={c.id} className="shop"><button type="button" onClick={() => onChange(c)}>
            <b style={{ overflowWrap: "anywhere" }}>{c.shopName}</b>
            <span className="muted small">{[c.ownerName, c.phone, c.customerCode, c.routeName].filter(Boolean).join(" · ")}</span></button></li>)}
          {r.isLoading && <li className="muted small">Searching…</li>}
          {r.data && r.data.length === 0 && <li className="muted small">No shop matches{routeId ? " on this route" : ""}.</li>}</ul>)}
    </div>
  );
}

/** Searchable list of the active vehicles; the choice is saved as the vehicle number (printed on the invoice). A number typed on an older draft stays selectable. */
function VehiclePicker({ value, onChange }: { value: string; onChange: (v: string) => void }) {
  const [open, setOpen] = useState(false), [text, setText] = useState("");
  const vq = useQuery({ queryKey: [INV, "vehicles", "active"], queryFn: () => api("/inventory/vehicles", {}, z.array(Vehicle)), staleTime: 60_000 });
  const active = rows(vq).filter(v => v.active), known = active.find(v => v.registrationNumber === value);
  const needle = text.trim().toLowerCase(), shown = active.filter(v => !needle || v.registrationNumber.toLowerCase().includes(needle) || v.vehicleName.toLowerCase().includes(needle));
  const label = value ? (known ? `${known.registrationNumber} · ${known.vehicleName}` : value) : "No vehicle";
  const pick = (v: string) => { onChange(v); setOpen(false); setText(""); };
  return (
    <div className="x-field" style={{ position: "relative" }}>
      <label htmlFor="bill-vehicle">Vehicle</label>
      <button id="bill-vehicle" type="button" className="x-input" aria-haspopup="listbox" aria-expanded={open} onClick={() => setOpen(o => !o)} style={{ textAlign: "left", overflowWrap: "anywhere", height: "auto", minHeight: 40 }}>{label}</button>
      {open && <div className="x-inv-pick" style={{ position: "absolute", zIndex: 20, left: 0, right: 0, top: "100%", background: "var(--surface)", padding: 8, border: "1px solid var(--line)", borderRadius: "var(--radius)", boxShadow: "var(--shadow)" }}>
        <input className="x-input" autoFocus aria-label="Search vehicles" placeholder="Search vehicle number or name" value={text} onChange={e => setText(e.target.value)} />
        <ul className="x-inv-hits" role="listbox" aria-label="Vehicles">
          <li><button type="button" role="option" aria-selected={!value} onClick={() => pick("")}><b>No vehicle</b></button></li>
          {value && !known && <li><button type="button" role="option" aria-selected onClick={() => pick(value)}><b>{value}</b> <span className="muted small">entered earlier</span></button></li>}
          {shown.map(v => <li key={v.id}><button type="button" role="option" aria-selected={v.registrationNumber === value} onClick={() => pick(v.registrationNumber)}><b>{v.registrationNumber}</b> <span className="muted small">{v.vehicleName}</span></button></li>)}
          {vq.isLoading && <li className="muted small">Loading vehicles…</li>}{vq.isError && <li className="x-err small">Vehicles could not be loaded.</li>}
          {vq.data && shown.length === 0 && <li className="muted small">No vehicle matches.</li>}
        </ul></div>}
      <small className="x-help">Optional. Printed on the invoice.</small>
    </div>
  );
}

function ProductPicker({ onPick, onPickFree }: { onPick: (h: Hit) => void; onPickFree: (h: Hit) => void }) {
  const [text, setText] = useState(""), q = useDebounced(text.trim());
  const r = useQuery({ queryKey: [INV, "lookup", "products", q], enabled: q.length > 0, queryFn: () => api(`/invoices/lookup/products?${new URLSearchParams({ search: q })}`, {}, z.array(ProductHit)), staleTime: 30_000 });
  return (
    <div className="x-inv-pick">
      <Field label="Add a product" value={text} onChange={e => setText(e.target.value)} placeholder="Search by name, code or brand" autoComplete="off" />
      {text.trim() && (r.isError ? <ErrorState error={r.error} onRetry={() => r.refetch()} /> : (
        <ul className="x-inv-hits" aria-label="Products">{(r.data ?? []).map(h => { const none = h.sellablePieces === 0; return (
          <li key={h.productId} className="x-prod-hit" data-testid="product-hit">
            <Thumb fileId={h.imageFileId} name={h.name} />
            <div className="info"><b>{h.name}</b>
              <span className="muted small">{h.productCode}{h.brand ? ` · ${h.brand}` : ""} · {h.piecesPerCase} {h.piecesPerCase === 1 ? "piece" : "pieces"} per case</span>
              <span className="muted small">{h.ratePerCase ? `Approved ${rs(h.ratePerCase)} per case` : "No approved price"}{h.sellablePieces !== undefined ? ` · ${none ? "Nothing available in the godown" : `Available: ${describeQty(h.sellablePieces, h.piecesPerCase)}`}` : ""}</span></div>
            <div className="acts"><Button sm className="x-btn-add" icon="plus" disabled={none} onClick={() => { onPick(h); setText(""); }}>Add</Button>
              <Button sm className="x-btn-comp" icon="gift" disabled={none} onClick={() => { onPickFree(h); setText(""); }}>Add as complementary</Button></div></li>); })}
          {r.data && r.data.length === 0 && <li className="muted small">No product matches.</li>}</ul>))}
    </div>
  );
}
