import { wholeCatalogue } from "../invoices/ProductCarousel.tsx";
import { useEffect, useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { createPortal } from "react-dom";
import { useSearchParams } from "react-router-dom";
import { z } from "zod";
import { CatalogueItem, OrderDetail, OrderDraft, OrderDraftSummary, OrderQuote, SaleCustomer } from "@inaivo/contracts";
import { api, apiVoid, ApiError } from "../../lib/api.ts";
import { QtyFields } from "../../components/QtyFields.tsx";
import { QuantityCard, SelectButton } from "./QuantityCard.tsx";
import { Badge, Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, SearchBox, SkeletonRows, TextareaField, Thumb, useToast } from "../../components/ui.tsx";
import { idem, live, ORD, rupees, useActionKey, useOrdersRefresh } from "./shared.tsx";
import { CustomerSearch, type PickedCustomer } from "./CustomerSearch.tsx";
import { QuickFilters } from "./QuickFilters.tsx";
import { filterProducts, NO_FILTERS } from "../../lib/productFilters.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useDebounced } from "../inventory/shared.tsx";
import { fullProductName } from "../../lib/pack.ts";
import { check, piecesText, split, totalFor, stockError, mixedText, mixedSplit, describe } from "../../lib/qty.ts";

/**
 * The ordering workspace shared by Create Bill (staff and salesmen choose the customer) and the customer's own Shop.
 * 1 Customer (staff only) -> 2 Select products (any number, at once) -> 3 Quantities in one table -> 4 Review and Submit Order.
 * Everything priced here comes from the server's quote; nothing is calculated on this screen. Submitting creates an ORDER in SUBMITTED state through POST /orders:
 * no invoice, no payment, no vehicle, no stock reserved or deducted. A customer's identity is the signed-in session, never a field.
 */
type Entry = { cases: string; loose: string };
type Mode = "order" | "office";
const shopKey = (userId: string | undefined) => `inaivo.shop.v2.${userId ?? "anonymous"}`; // one cart per signed-in account: a shared device never shows one shop's cart to another

function readSel(userId: string | undefined): Record<string, Entry> {
  try { const raw = localStorage.getItem(shopKey(userId)); const v = raw ? JSON.parse(raw) : {}; return v && typeof v === "object" && !Array.isArray(v) ? v : {}; } catch { return {}; }
}
const writeSel = (userId: string | undefined, v: Record<string, Entry>) => { try { localStorage.setItem(shopKey(userId), JSON.stringify(v)); } catch { /* private window: the cart is simply not remembered */ } };

interface Computed { total: number; items: { unitId: string; qty: number }[]; error: string }
function compute(p: CatalogueItem, e: Entry, limit: number | undefined): Computed {
  const caseUnit = p.units.find(u => u.unitCode === "CASE") ?? p.units.find(u => u.unitCode !== "PIECE"), pieceUnit = p.units.find(u => u.unitCode === "PIECE");
  const per = caseUnit ? (caseUnit.pieceQuantity ?? p.casePieces ?? null) : null;
  const over = stockError(e.cases, e.loose, per, limit);
  if (over) return { total: totalFor(e.cases, e.loose, per) ?? 0, items: [], error: over };
  const chk = check(e.cases, e.loose, per, limit, false);
  if (!chk.ok) return { total: 0, items: [], error: chk.message };
  if (chk.total < 1) return { total: 0, items: [], error: "Enter cases or loose pieces" };
  const n = split(chk.total, per);
  if (n.loose > 0 && !pieceUnit) return { total: chk.total, items: [], error: "Loose pieces cannot be ordered for this product" };
  return { total: chk.total, error: "", items: [...(caseUnit && n.cases > 0 ? [{ unitId: caseUnit.id, qty: n.cases }] : []), ...(pieceUnit && n.loose > 0 ? [{ unitId: pieceUnit.id, qty: n.loose }] : [])] };
}

const STEPS_OFFICE = ["Customer", "Products", "Quantities", "Review & submit"], STEPS_OWN = ["Products", "Quantities", "Review & submit"];

export function OrderWorkspace({ mode, onDone }: { mode: Mode; onDone: (o: OrderDetail) => void }) {
  const office = mode === "office", userId = useAuth(s => s.user?.id), toast = useToast(), refresh = useOrdersRefresh(), key = useActionKey(), reviewRef = useRef<HTMLDivElement>(null);
  const [search, setSearch] = useState(""), q = useDebounced(search), [sel, setSel] = useState<Record<string, Entry>>(() => (office ? {} : readSel(userId))), [order, setOrder] = useState<string[]>(() => (office ? [] : Object.keys(readSel(userId))));
  const [draft, setDraft] = useState<{ id: string; rev: number; savedAt: string; blocker?: { code: string; message: string } | null } | null>(null), dkey = useActionKey(), qc = useQueryClient();
  const [customer, setCustomer] = useState(""), [picked, setPicked] = useState<PickedCustomer | null>(null), [notes, setNotes] = useState(""), [err, setErr] = useState("");
  useEffect(() => { if (!office) writeSel(userId, sel); }, [sel, office, userId]);

  // Opened from a customer's profile (/create-bill?customer=<id>&q=<code>): preselect that customer, but only if the server's own picker offers them to THIS user (a salesman: on his routes, active).
  const [params] = useSearchParams(), wanted = office ? params.get("customer") : null, wantedQ = params.get("q") ?? "";
  const pre = useQuery({
    queryKey: [ORD, "preselect", wanted, wantedQ], enabled: !!wanted && wantedQ.length >= 2 && !picked,
    queryFn: () => api(`/orders/customer-picker?${new URLSearchParams({ search: wantedQ, limit: "25" })}`, {}, z.array(SaleCustomer)),
  });
  const preFound = pre.data?.find(c => c.id === wanted);
  useEffect(() => { if (preFound && !picked) { setPicked(preFound); setCustomer(preFound.id); } }, [preFound, picked]);

  // Create Bill loads the whole catalogue once and filters it here, so a search never empties the row while the server answers. The customer's Shop searches on the server.
  const sent = office ? "" : q;
  const cat = useQuery({ queryKey: [ORD, "catalogue", mode, sent], queryFn: () => office ? wholeCatalogue(z.array(CatalogueItem)) : api(`/orders/catalogue?${new URLSearchParams({ ...(sent ? { search: sent } : {}), inStockOnly: "false" })}`, {}, z.array(CatalogueItem)), ...live });
  // Selected products stay in the cart even when a search hides them from the grid, so remember each one's catalogue row.
  const known = useRef(new Map<string, CatalogueItem>());
  for (const p of cat.data ?? []) known.current.set(p.productId, p);
  const needle = office ? search.trim().toLowerCase() : "";
  const [filters, setFilters] = useState(NO_FILTERS);
  const items = filterProducts(cat.data ?? [], filters).filter(p => !needle || [p.name, p.productCode, p.brand].some(v => (v ?? "").toLowerCase().includes(needle)));
  const limitOf = (p: CatalogueItem) => p.orderablePieces;
  const rows = order.flatMap(id => { const p = known.current.get(id); return p ? [{ p, e: sel[id] ?? { cases: "", loose: "" }, c: compute(p, sel[id] ?? { cases: "", loose: "" }, limitOf(p)) }] : []; });
  const lines = rows.flatMap(r => (r.c.error ? [] : r.c.items.map(i => ({ productId: r.p.productId, packagingOptionId: i.unitId, quantity: i.qty }))));
  const allValid = rows.length > 0 && rows.every(r => !r.c.error);
  const lineKey = lines.map(l => `${l.productId}:${l.packagingOptionId}:${l.quantity}`).join("|");
  const typedInvalid = rows.some(r => r.c.error && (r.e.cases !== "" || r.e.loose !== ""));   // amounts are hidden rather than shown for only part of the cart
  const quotable = !typedInvalid && lines.length > 0 && (!office || !!customer);
  const quote = useQuery({
    queryKey: [ORD, "quote", mode, customer, lineKey], enabled: quotable, staleTime: 10_000, placeholderData: prev => prev,
    queryFn: () => api("/orders/quote", { method: "POST", body: JSON.stringify({ ...(office ? { customerId: customer } : {}), items: lines }) }, OrderQuote),
  });
  const lineTotal = (productId: string) => {
    const ls = (quote.data?.lines ?? []).filter(l => l.productId === productId && l.lineTotal != null);
    if (ls.length === 0) return null;
    return ls.reduce((n, l) => n + Number(l.lineTotal), 0).toFixed(2);   // display-only sum of the server's own line totals (a case line + a loose line)
  };

  const draftBody = () => ({ ...(office && customer ? { customerId: customer } : {}), notes: notes.trim() || undefined, items: lines });
  /** Saves the cart as the creator's draft: creates it the first time (one draft per Idempotency-Key, so a retry never makes a second), then updates it by revision. Nothing is invoiced, paid or reserved. */
  const saveDraftRequest = async (): Promise<OrderDraft> => {
    const d = draft
      ? await api(`/order-drafts/${draft.id}`, { method: "PUT", body: JSON.stringify({ ...draftBody(), customerId: office && customer ? customer : null, rev: draft.rev }) }, OrderDraft)
      : await api("/order-drafts", { method: "POST", headers: idem(dkey.get()), body: JSON.stringify(draftBody()) }, OrderDraft);
    dkey.reset(); setDraft({ id: d.id, rev: d.rev, savedAt: d.updatedAt, blocker: d.blocker ?? null });
    void qc.invalidateQueries({ queryKey: [ORD, "drafts"] });
    return d;
  };
  const saveDraft = useMutation({
    mutationFn: saveDraftRequest,
    onSuccess: () => toast.success("Draft saved. Nothing is sent until you submit it."),
    onError: e => setErr(errorText(e)),
  });
  const place = useMutation({
    mutationFn: async () => {
      if (draft) { const d = await saveDraftRequest(); return api(`/order-drafts/${d.id}/submit`, { method: "POST", body: JSON.stringify({ rev: d.rev }) }, OrderDetail); }   // the draft becomes the order: same checks, one order
      return api("/orders", { method: "POST", headers: idem(key.get()), body: JSON.stringify({ ...(office ? { customerId: customer } : {}), notes: notes.trim() || undefined, items: lines }) }, OrderDetail);
    },
    onSuccess: o => { key.reset(); dkey.reset(); setDraft(null); setSel({}); setOrder([]); if (!office) writeSel(userId, {}); setNotes(""); refresh(); void qc.invalidateQueries({ queryKey: [ORD, "drafts"] }); toast.success(`Order ${o.orderNumber} submitted`); onDone(o); },
    onError: e => {
      refresh();
      if (e instanceof ApiError && e.code === "IDEMPOTENCY_KEY_REUSED") { key.reset(); setErr("This order was already sent with different items. Check the cart and submit it again as a new order."); return; }
      setErr(errorText(e));   // any other failure keeps the same key: a retry of this very action can never create a second order
    },
  });
  const draftsQ = useQuery({ queryKey: [ORD, "drafts"], queryFn: () => api("/order-drafts", {}, z.array(OrderDraftSummary)), ...live });
  const openDraft = useMutation({
    mutationFn: async (id: string) => {
      const d = await api(`/order-drafts/${id}`, {}, OrderDraft);
      const all = await wholeCatalogue(z.array(CatalogueItem));
      return { d, all };
    },
    onSuccess: ({ d, all }) => {
      const byId = new Map(all.map(p => [p.productId, p]));
      const nextSel: Record<string, Entry> = {}, nextOrder: string[] = [];
      for (const l of d.lines) {
        const p = byId.get(l.productId); if (!p) continue;
        known.current.set(p.productId, p);
        if (!nextOrder.includes(p.productId)) { nextOrder.push(p.productId); nextSel[p.productId] = { cases: "", loose: "" }; }
        const unit = p.units.find(u => u.id === l.packagingOptionId);
        if (unit?.unitCode === "PIECE") nextSel[p.productId]!.loose = String(l.quantity); else nextSel[p.productId]!.cases = String(l.quantity);
      }
      key.reset(); dkey.reset(); setErr("");
      setSel(nextSel); setOrder(nextOrder); setNotes(d.notes ?? ""); setDraft({ id: d.id, rev: d.rev, savedAt: d.updatedAt, blocker: d.blocker ?? null });
      if (office) { if (d.customerId) { setCustomer(d.customerId); setPicked({ id: d.customerId, customerCode: d.customerCode, shopName: d.shopName ?? "", ownerName: "", city: "", phone: "" }); } else { setCustomer(""); setPicked(null); } }
      if (nextOrder.length < new Set(d.lines.map(l => l.productId)).size) setErr("Some products in this draft are no longer available and were left out.");
    },
    onError: e => setErr(errorText(e)),
  });
  const discard = useMutation({
    mutationFn: (id: string) => apiVoid(`/order-drafts/${id}`, { method: "DELETE" }).then(() => id),
    onSuccess: id => { if (draft?.id === id) { setDraft(null); dkey.reset(); } void qc.invalidateQueries({ queryKey: [ORD, "drafts"] }); toast.success("Draft discarded"); },
    onError: e => setErr(errorText(e)),
  });
  const saveDraftClick = () => {
    setErr("");
    const typed = rows.find(r => r.c.error && (r.e.cases !== "" || r.e.loose !== "")); if (typed) return setErr(`${typed.p.name}: ${typed.c.error}`);
    if (lines.length === 0) return setErr("Enter a quantity for at least one product to save a draft.");
    const bad = rows.find(r => r.c.error); if (bad) return setErr(`${bad.p.name}: ${bad.c.error}`);
    saveDraft.mutate();
  };
  const submit = () => {
    setErr("");
    if (office && !customer) return setErr("Choose the customer this order is for.");
    if (order.length === 0) return setErr("Select at least one product.");
    const bad = rows.find(r => r.c.error);
    if (bad) return setErr(`${bad.p.name}: ${bad.c.error}`);
    const unpriced = office ? rows.find(r => !r.p.priced) : undefined;   // staff never bill a product without an approved price (same rule as New order)
    if (unpriced) return setErr(`${unpriced.p.name} has no approved price yet. Remove it, or have its price approved, before submitting.`);
    place.mutate();
  };

  const toggle = (p: CatalogueItem) => { setErr(""); key.reset(); known.current.set(p.productId, p);
    if (order.includes(p.productId)) { setOrder(o => o.filter(x => x !== p.productId)); setSel(s => { const n = { ...s }; delete n[p.productId]; return n; }); }
    else { setOrder(o => [...o, p.productId]); setSel(s => ({ ...s, [p.productId]: { cases: "", loose: "" } })); } };
  const setQty = (id: string, cases: string, loose: string) => { key.reset(); setSel(s => ({ ...s, [id]: { cases, loose } })); };
  const remove = (id: string) => { key.reset(); setOrder(o => o.filter(x => x !== id)); setSel(s => { const n = { ...s }; delete n[id]; return n; }); };

  const steps = office ? STEPS_OFFICE : STEPS_OWN, at = office ? (!customer ? 0 : order.length === 0 ? 1 : !allValid ? 2 : 3) : (order.length === 0 ? 0 : !allValid ? 1 : 2);
  const totalPieces = rows.reduce((n, r) => n + r.c.total, 0);
  const cartSplit = mixedSplit(rows.map(r => [r.c.total ?? 0, r.p.casePieces] as const));

  return (
    <div data-testid="order-workspace">
      <ol className="x-steps" aria-label="Order steps">{steps.map((s, i) => <li key={s} className={i < at ? "done" : i === at ? "now" : ""} aria-current={i === at ? "step" : undefined}><span>{i + 1}</span>{s}</li>)}</ol>
      <div className="x-order-grid">
        <div style={{ display: "grid", gap: 16, minWidth: 0, gridTemplateColumns: "minmax(0, 1fr)" }}>
          {(draftsQ.data?.length ?? 0) > 0 && <Card><CardHead title="Your drafts" sub="Saved carts that have not been submitted. Only you can see them." />
            <ul className="x-draftlist" data-testid="draft-list" style={{ listStyle: "none", margin: 0, padding: "0 16px 16px", display: "grid", gap: 8 }}>
              {draftsQ.data!.map(d => <li key={d.id} data-testid="draft-row" style={{ display: "flex", gap: 8, flexWrap: "wrap", alignItems: "center", justifyContent: "space-between", border: "1px solid var(--border, #e5e7eb)", borderRadius: 10, padding: "8px 12px" }}>
                <span><Badge>Draft</Badge> <b>{d.shopName ?? (office ? "No customer yet" : "My order")}</b><span className="muted small"> · {d.lineCount} {d.lineCount === 1 ? "line" : "lines"} · {piecesText(d.pieces)} · saved {new Date(d.updatedAt).toLocaleString("en-IN", { day: "2-digit", month: "short", hour: "2-digit", minute: "2-digit" })}</span>{draft?.id === d.id && <span className="muted small"> · open</span>}{d.blocker && <div className="small x-err" data-testid="draft-row-blocker">Cannot be submitted now: {d.blocker.message}</div>}</span>
                <span style={{ display: "flex", gap: 8 }}><Button sm variant="secondary" loading={openDraft.isPending && openDraft.variables === d.id} onClick={() => openDraft.mutate(d.id)} aria-label={`Open draft ${d.shopName ?? ""}`.trim()}>Open</Button>
                  <Button sm variant="danger-outline" disabled={discard.isPending} onClick={() => discard.mutate(d.id)} aria-label={`Discard draft ${d.shopName ?? ""}`.trim()}>Discard</Button></span>
              </li>)}
            </ul></Card>}
          {draft?.blocker && <Banner tone="warn"><span data-testid="draft-blocker"><b>This draft cannot be submitted right now.</b> {draft.blocker.message}</span></Banner>}
          {draft && <Banner tone="info"><span data-testid="draft-banner">Editing a saved draft (saved {new Date(draft.savedAt).toLocaleTimeString("en-IN", { hour: "2-digit", minute: "2-digit" })}). It is still a draft: Submit Order sends it to the agency.</span></Banner>}
          {office && <Card><CardHead title="Customer" sub="Search by customer ID, shop name, owner or phone." />
            <div style={{ padding: "0 16px 16px" }}><CustomerSearch value={picked} onChange={c => { key.reset(); setPicked(c); setCustomer(c?.id ?? ""); }} />{wanted && !picked && pre.isSuccess && !preFound && <Banner tone="warn">That customer cannot be selected here. Only active customers you are allowed to order for are listed, so search for another or ask the office.</Banner>}</div></Card>}
          <Card>
            <CardHead title="Select products" sub={order.length ? `${order.length} selected. Choose as many as you need, then enter quantities.` : "Choose as many products as you need, then enter quantities. Prices are the agency's approved prices."} />
            <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search by product name, code or brand" /></div>
            <QuickFilters products={cat.data ?? []} value={filters} onChange={setFilters} />
            {cat.isLoading ? <SkeletonRows onRetry={() => cat.refetch()} /> : cat.isError ? <ErrorState error={cat.error} onRetry={() => cat.refetch()} /> : items.length === 0 ? (
              <EmptyState icon="package" title={q || filters.categoryId || filters.brandId ? "No products match" : "No products yet"}>{q || filters.categoryId || filters.brandId ? "Try a different search or filter." : "Products appear here once the agency adds them."}</EmptyState>
            ) : <div className="x-hscroll" data-testid="product-scroller" role="list" aria-label="Matching products" tabIndex={0}>{items.map(p => <ProductCard key={p.productId} p={p} selected={order.includes(p.productId)} onToggle={() => toggle(p)} selectOnce={office} />)}</div>}
          </Card>
          <Card>
            <CardHead title="Quantities" sub={order.length ? "Enter cases and loose pieces for each selected product." : "Selected products appear here."} />
            {rows.length === 0 ? <div style={{ padding: "0 16px 16px" }} className="muted small" data-testid="cart-empty">Nothing selected yet. Select products above.</div> : (
              <div className="x-qcard-list" data-testid="cart-table">
                {rows.map(({ p, e, c }) => {
                  const caseUnit = p.units.find(u => u.unitCode === "CASE") ?? p.units.find(u => u.unitCode !== "PIECE"), pieceUnit = p.units.find(u => u.unitCode === "PIECE");
                  const per = caseUnit ? (caseUnit.pieceQuantity ?? p.casePieces ?? null) : null, lt = lineTotal(p.productId), untouched = e.cases === "" && e.loose === "";
                  return (
                    <QuantityCard key={p.productId} testId="cart-row" name={p.name} title={fullProductName(p.name, p.casePieces, p.caseLabel)} code={p.productCode} imageFileId={p.imageFileId} perCase={per} available={limitOf(p)}
                      total={totalFor(e.cases, e.loose, per) ?? 0} removeLabel={`Remove ${p.name}`} onRemove={() => remove(p.productId)}
                      amount={<div className="x-cart-sum">{lt !== null && <span className="small" data-testid="line-total">Line total <b>{rupees(lt)}</b></span>}{p.priced ? null : <Badge tone="warn">Price to be confirmed</Badge>}</div>}
                      error={c.error && !untouched ? <small className="x-err" role="alert">{c.error}</small> : null}>
                      <QtyFields strict perCase={per} cases={e.cases} loose={e.loose} casesDisabled={!caseUnit} looseDisabled={!pieceUnit} hideSummary
                        casesAria={`Cases of ${p.name}`} looseAria={`Loose pieces of ${p.name}`} casesLabel="Cases" looseLabel="Loose pieces" onChange={(a, b) => setQty(p.productId, a, b)} />
                    </QuantityCard>
                  );
                })}
              </div>)}
          </Card>
        </div>
        <Card className="x-cart">
          <div ref={reviewRef} id="review" />
          <CardHead title={office ? "Review order" : "Your cart"} sub={order.length ? `${order.length} ${order.length === 1 ? "product" : "products"}` : "Nothing added yet"} />
          <div style={{ padding: 16, display: "grid", gap: 12 }}>
            {order.length === 0 ? <span className="muted small">Select products to build the order.</span> : typedInvalid ? <small className="x-err">Fix the quantities marked above to see the amounts.</small> : <OrderSummary lines={order.length} pieces={totalPieces} split={cartSplit} quote={quote.data} loading={quotable && quote.isFetching} failed={quotable && quote.isError ? quote.error : null} needsCustomer={office && !customer} />}
            {rows.some(r => !r.p.priced) && <Banner tone="info">Some items have no price yet. The agency confirms the price when it confirms the order.</Banner>}
            <TextareaField label="Note (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
            {office ? <Banner tone="info">The order goes to the agency for review like any customer order. No invoice is made and no stock is kept or deducted until the agency approves it.</Banner>
              : <Banner tone="info">The agency reviews your order and keeps the stock for you once it is approved. You pay only after delivery, as agreed with the agency.</Banner>}
            {err && <small className="x-err" role="alert">{err}</small>}
            <Button block loading={place.isPending} disabled={place.isPending || saveDraft.isPending || order.length === 0 || !!draft?.blocker} onClick={submit} icon="cart">Submit Order</Button>
            <Button block variant="secondary" loading={saveDraft.isPending} disabled={place.isPending || saveDraft.isPending || order.length === 0} onClick={saveDraftClick} icon="file">{draft ? "Save draft" : "Save as draft"}</Button>
          </div>
        </Card>
      </div>
      {order.length > 0 && createPortal(<div className="x-sticky-bar" data-testid="sticky-bar">   {/* on <body>: a page card with a transform would otherwise trap this fixed bar inside the page instead of the screen */}
        <span><b>{order.length}</b> {order.length === 1 ? "product" : "products"} · {mixedText(cartSplit.cases, cartSplit.loose, totalPieces)}{quote.data?.finalAmount != null && <> · <b>{rupees(quote.data.finalAmount)}</b></>}</span>
        <Button sm onClick={() => reviewRef.current?.scrollIntoView({ behavior: "smooth", block: "start" })}>Review</Button>
      </div>, document.body)}
    </div>
  );
}

/** "1,040 cases (12,480 pieces)" from a piece count and the case size; a loose remainder is shown as "3 cases + 5 pieces (41 pieces)". */
export function stockText(pieces: number, per: number | null | undefined): string {
  const n = (x: number) => x.toLocaleString("en-IN");
  if (!per || per <= 0) return `${n(pieces)} pieces`;
  const c = Math.floor(pieces / per), r = pieces % per;
  return `${n(c)} ${c === 1 ? "case" : "cases"}${r ? ` + ${n(r)} ${r === 1 ? "piece" : "pieces"}` : ""} (${n(pieces)} pieces)`;
}

function ProductCard({ p, selected, onToggle, selectOnce }: { p: CatalogueItem; selected: boolean; onToggle: () => void; selectOnce?: boolean }) {
  const out = p.availability === "OUT_OF_STOCK", caseUnit = p.units.find(u => u.unitCode === "CASE") ?? p.units.find(u => u.unitCode !== "PIECE");
  // The figure an order is checked against: godown stock not already reserved (the same for every role). Vehicle stock is a different thing and is not shown here.
  const pieces = p.orderablePieces, stock = pieces == null ? null : stockText(pieces, p.casePieces);
  return (
    <div role="listitem" className={`x-pcard${selected ? " is-selected" : ""}${out ? " is-out" : ""}`} data-testid="product-card" data-selected={selected}>
      <Thumb fileId={p.imageFileId} name={p.name} size="lg" viewable={false} />
      <div className="x-pcard-body">
        <b>{p.name}</b>
        <div className="muted small">Code: {p.productCode}</div>
        {(p.brand || selectOnce) && <div className="muted small">Brand: {p.brand || "No brand"}</div>}
        {p.casePieces ? <div className="muted small">{p.casePieces} pieces per case</div> : null}
        <div className="small">{caseUnit?.unitPrice ? <>{selectOnce ? "Retail price per case" : "Approved case price"}: <b>{rupees(caseUnit.unitPrice)}</b></> : <span className="muted">Price to be confirmed</span>}</div>
        {stock != null && <div className="small" data-testid="card-stock">Available to order: {stock}</div>}
        {p.godownPhysicalPieces != null && <div className="muted small" data-testid="card-godown">In godown: {stockText(p.godownPhysicalPieces, p.casePieces)} · Reserved: {describe(p.godownReservedPieces ?? 0, p.casePieces)}</div>}
        <div>{p.availability && <Badge tone={out ? "danger" : "success"}>{out ? "Out of stock" : "Available"}</Badge>}</div>
      </div>
      {selectOnce ? <SelectButton name={p.name} selected={selected} unavailable={out ? "Out of stock" : !p.priced ? "No price yet" : null} onSelect={onToggle} />
        : <Button sm variant={selected ? "primary" : "secondary"} aria-pressed={selected} aria-label={`${selected ? "Deselect" : "Select"} ${p.name}`} disabled={out && !selected} onClick={onToggle}>{selected ? "Selected ✓" : "Select"}</Button>}
    </div>
  );
}

/** The order summary: product count, total quantity and the amounts the SERVER calculated (nothing here is a price calculation). The discount shown is view-only: this screen has no discount
 *  input for anyone. A default discount is recorded on the order when it is created; office staff request any other discount on the order, and only an administrator approves it. */
function OrderSummary({ lines, pieces, split: cs, quote, loading, failed, needsCustomer }: { lines: number; pieces: number; split: { cases: number; loose: number }; quote: OrderQuote | undefined; loading: boolean; failed: unknown; needsCustomer: boolean }) {
  const d = quote?.discount;
  const discount = !d ? null : d.state === "DEFAULT_APPLIES" ? `${d.type == null ? "Agency discount" : d.type === "PERCENT" ? `${Number(d.value)}% default discount` : `${rupees(d.value)} default discount`}${d.amount !== undefined && d.amount !== null ? ` · −${rupees(d.amount)}` : ""}`
    : d.state === "NONE" ? "No default discount" : "Any discount is decided by the agency";
  return (
    <div className="x-summary" data-testid="order-summary" aria-label="Order summary" style={{ display: "grid", gap: 6, borderTop: "1px solid var(--border, #e5e7eb)", paddingTop: 10 }}>
      <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">Products</span><b>{quote?.productCount ?? lines}</b></div>
      <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">Total quantity</span><b>{mixedText(cs.cases, cs.loose, quote?.totalPieces ?? pieces)}</b></div>
      {needsCustomer ? <span className="muted small">Choose the customer to see the amounts.</span> : failed ? <small className="x-err" role="alert">{errorText(failed)}</small> : !quote ? <span className="muted small" role="status">{loading ? "Calculating…" : "Enter quantities to see the amounts."}</span> : <>
        <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">Subtotal</span><b data-testid="quote-subtotal">{quote.subtotal === undefined ? "—" : rupees(quote.subtotal)}</b></div>
        <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">Discount</span><span data-testid="quote-discount">{discount}</span></div>
        <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">Estimated final amount</span><b data-testid="quote-final">{quote.finalAmount === null || quote.finalAmount === undefined ? "—" : rupees(quote.finalAmount)}</b></div>
        {quote.unpricedLines > 0 && <span className="muted small">Some items have no approved price yet; the agency prices them when it reviews the order.</span>}
        <span className="muted small">Amounts are calculated by the agency's system. The agency confirms the final amount after it prepares the order.</span>
      </>}
    </div>
  );
}
