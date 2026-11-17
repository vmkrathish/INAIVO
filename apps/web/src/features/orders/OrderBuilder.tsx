import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { CatalogueItem, OrderDetail, SaleCustomer } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { fromPaise, toPaise } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, Field, SearchBox, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { idem, live, ORD, rupees, useActionKey, useOrdersRefresh } from "./shared.tsx";
import { useDebounced } from "../inventory/shared.tsx";
import { fullProductName, packLabel } from "../../lib/pack.ts";
import { check, describe as describeQty, piecesText, split } from "../../lib/qty.ts";

interface CartLine { productId: string; name: string; code: string; unitId: string; unitName: string; unitPrice: string | null; qty: number; pieces: number }
const CART_KEY = "inaivo.cart.v1";

function readCart(): CartLine[] {
  try { const raw = localStorage.getItem(CART_KEY); const v = raw ? JSON.parse(raw) : []; return Array.isArray(v) ? v : []; } catch { return []; }
}
function writeCart(lines: CartLine[]) { try { localStorage.setItem(CART_KEY, JSON.stringify(lines)); } catch { /* private window: the cart simply is not remembered */ } }

/** Estimate only (unit price x quantity, in integer paise). The server prices every line from approved prices and returns the exact total. */
export function estimate(lines: CartLine[]): string {
  let t = 0n;
  for (const l of lines) { const p = toPaise(l.unitPrice ?? ""); if (p !== null) t += p * BigInt(l.qty); }
  return fromPaise(t);
}

/** Shared by the customer's shop (cart, place order) and the salesman's sale screen (pick the shop, record the sale). Prices and stock come from the server. */
export function OrderBuilder({ mode, onDone }: { mode: "order" | "sale"; onDone: (o: OrderDetail) => void }) {
  const sale = mode === "sale", toast = useToast(), refresh = useOrdersRefresh(), key = useActionKey();
  const [search, setSearch] = useState(""), q = useDebounced(search), [cart, setCart] = useState<CartLine[]>(() => (sale ? [] : readCart())), [customer, setCustomer] = useState(""), [notes, setNotes] = useState(""), [err, setErr] = useState("");
  useEffect(() => { if (!sale) writeCart(cart); }, [cart, sale]);
  const cat = useQuery({ queryKey: [ORD, "catalogue", mode, q], queryFn: () => api(`/orders/catalogue?${new URLSearchParams({ ...(q ? { search: q } : {}), inStockOnly: sale ? "true" : "false" })}`, {}, z.array(CatalogueItem)), ...live });
  const shops = useQuery({ queryKey: [ORD, "sale-customers"], enabled: sale, queryFn: () => api("/sales/customers", {}, z.array(SaleCustomer)), staleTime: 60_000 });
  const total = useMemo(() => estimate(cart), [cart]);
  const place = useMutation({
    mutationFn: () => api(sale ? "/sales" : "/orders", { method: "POST", headers: idem(key.get()), body: JSON.stringify({ ...(sale ? { customerId: customer } : {}), notes: notes.trim() || undefined,
      items: cart.map(l => ({ productId: l.productId, packagingOptionId: l.unitId, quantity: l.qty })) }) }, OrderDetail),
    onSuccess: o => { key.reset(); setCart([]); setNotes(""); refresh(); toast.success(sale ? `Sale ${o.orderNumber} recorded` : `Order ${o.orderNumber} placed`); onDone(o); },
    onError: e => { refresh(); setErr(errorText(e)); },   // the same key stays: a retry of this very action can never create a second one
  });
  const submit = () => {
    setErr("");
    if (sale && !customer) return setErr("Choose the shop you are selling to.");
    if (cart.length === 0) return setErr("Add at least one product.");
    if (overLimit) return setErr(overLimit);
    if (sale && cart.some(l => l.unitPrice === null)) return setErr("One of the products has no approved price yet. Remove it to continue.");
    place.mutate();
  };
  /** Case quantity and loose pieces are two lines of the same product (each unit keeps its own conversion). */
  const add = (p: CatalogueItem, parts: { unitId: string; qty: number }[]) => {
    setErr(""); key.reset();
    setCart(c => {
      let next = c;
      for (const { unitId, qty } of parts) {
        const u = p.units.find(x => x.id === unitId); if (!u || qty < 1) continue;
        const i = next.findIndex(l => l.productId === p.productId && l.unitId === unitId);
        next = i >= 0 ? next.map((l, k) => (k === i ? { ...l, qty: Math.min(l.qty + qty, 100000) } : l))
          : [...next, { productId: p.productId, name: fullProductName(p.name, p.casePieces, p.caseLabel), code: p.productCode, unitId, unitName: u.displayName, unitPrice: u.unitPrice, qty, pieces: u.pieceQuantity }];
      }
      return next;
    });
  };
  const items = cat.data ?? [];
  /** Pieces this person may still take, per product (customer: orderable stock; salesman: on the vehicle). The server re-checks every order. */
  const limitOf = (p: CatalogueItem) => (sale ? p.onVehiclePieces : p.orderablePieces);
  const inCart = (productId: string) => cart.filter(l => l.productId === productId).reduce((n, l) => n + l.qty * l.pieces, 0);
  const overLimit = (() => {
    for (const id of new Set(cart.map(l => l.productId))) {
      const p = items.find(x => x.productId === id), lim = p ? limitOf(p) : undefined;
      if (p && lim !== undefined && inCart(id) > lim) return `${p.name}: only ${describeQty(Math.max(0, lim), p.casePieces)} available; your cart has ${describeQty(inCart(id), p.casePieces)}.`;
    }
    return "";
  })();
  return (
    <div className="x-order-grid">
      <Card>
        <CardHead title={sale ? "Products on your vehicle" : "Products"} sub={sale ? "Only what you are carrying can be sold." : "Prices are the agency's approved prices."} />
        {sale && <div style={{ padding: "0 16px 12px" }}><SelectField label="Sell to" required value={customer} onChange={e => setCustomer(e.target.value)} placeholder={shops.isLoading ? "Loading shops" : "Choose a shop on your route"}
          options={(shops.data ?? []).map(s => ({ value: s.id, label: `${s.shopName} · ${s.city}` }))} /></div>}
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search product" /></div>
        {cat.isLoading ? <SkeletonRows onRetry={() => cat.refetch()} /> : cat.isError ? <ErrorState error={cat.error} onRetry={() => cat.refetch()} /> : items.length === 0 ? (
          <EmptyState icon="package" title={q ? "No products match" : sale ? "Nothing on your vehicle" : "No products yet"}>{q ? "Try a different search." : sale ? "Ask the office to load stock onto your vehicle." : "Products appear here once the agency adds them."}</EmptyState>
        ) : <div className="x-prod-list">{items.map(p => <ProductRow key={p.productId} p={p} sale={sale} onAdd={add} limit={limitOf(p)} inCart={inCart(p.productId)} />)}</div>}
      </Card>
      <Card className="x-cart">
        <CardHead title={sale ? "This sale" : "Your cart"} sub={cart.length ? `${cart.length} ${cart.length === 1 ? "item" : "items"}` : "Nothing added yet"} />
        <div style={{ padding: 16, display: "grid", gap: 12 }}>
          {cart.length === 0 ? <span className="muted small">Choose a unit and quantity on a product, then add it.</span> : cart.map((l, i) => (
            <div key={l.productId + l.unitId} className="x-cart-line">
              <div style={{ minWidth: 0 }}><b>{l.name}</b><div className="muted small">{l.unitName} · {l.unitPrice === null ? "Price to be confirmed" : `${rupees(l.unitPrice)} each`} · {l.pieces} pcs</div></div>
              <input className="x-input" aria-label={`Quantity of ${l.name}`} inputMode="numeric" value={String(l.qty)} style={{ width: 70 }}
                onChange={e => { const n = Number(e.target.value.replace(/\D/g, "")); key.reset(); setCart(c => c.map((x, k) => (k === i ? { ...x, qty: Math.min(Math.max(n, 1), 100000) } : x))); }} />
              <Button sm variant="ghost" aria-label={`Remove ${l.name}`} onClick={() => { key.reset(); setCart(c => c.filter((_, k) => k !== i)); }}>Remove</Button>
            </div>))}
          {cart.length > 0 && <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">{cart.some(l => l.unitPrice === null) ? "Estimated total (priced items)" : "Estimated total"}</span><b>{rupees(total)}</b></div>}
          {cart.some(l => l.unitPrice === null) && <Banner tone="info">Some items have no price yet. The agency confirms the price when it confirms your order.</Banner>}
          <TextareaField label="Note (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
          {!sale && <Banner tone="info">The agency confirms your order and keeps the stock for you. You pay only after delivery, as agreed with the agency.</Banner>}
          {overLimit && <small className="x-err" role="alert">{overLimit}</small>}
          {err && <small className="x-err" role="alert">{err}</small>}
          <Button block loading={place.isPending} disabled={!!overLimit || place.isPending} onClick={submit} icon={sale ? "check" : "cart"}>{sale ? "Record sale" : "Place order"}</Button>
        </div>
      </Card>
    </div>
  );
}

function ProductRow({ p, sale, onAdd, limit, inCart }: { p: CatalogueItem; sale: boolean; onAdd: (p: CatalogueItem, parts: { unitId: string; qty: number }[]) => void; limit?: number; inCart: number }) {
  const caseUnit = p.units.find(u => u.unitCode === "CASE") ?? p.units.find(u => u.unitCode !== "PIECE"), pieceUnit = p.units.find(u => u.unitCode === "PIECE");
  const [cases, setCases] = useState(""), [loose, setLoose] = useState("");
  const out = sale ? (p.onVehiclePieces ?? 0) <= 0 : p.availability === "OUT_OF_STOCK";
  const per = caseUnit?.pieceQuantity ?? p.casePieces ?? null;
  const left = limit === undefined ? undefined : Math.max(0, limit - inCart);
  // One shared rule (lib/qty.ts, same as the server): cases x pieces per case + loose, extra loose pieces become whole cases.
  const chk = check(cases, loose, per, left, false), norm = chk.ok ? split(chk.total, per) : null, total = chk.ok ? chk.total : 0;
  const needsPieceUnit = !!norm && norm.loose > 0 && !pieceUnit;
  const reason = out ? (sale ? "None on your vehicle" : "Out of stock") : sale && !p.priced ? "No approved price yet: ask the office" : !chk.ok ? chk.message : total < 1 ? "Enter a case or piece quantity" : needsPieceUnit ? "Loose pieces cannot be ordered for this product" : "";
  const pack = packLabel(p.casePieces, p.caseLabel);
  return (
    <div className="x-prod-row">
      <div style={{ minWidth: 0 }}>
        <b>{p.name}</b>{pack && <span className="muted small"> – {pack}</span>}<div className="muted small">{p.productCode}{p.brand ? ` · ${p.brand}` : ""}</div>
        <div style={{ marginTop: 4 }}>{sale ? <Badge tone={out ? "danger" : "success"}>{out ? "None on vehicle" : `${piecesText(p.onVehiclePieces ?? 0)} on vehicle`}</Badge> : <Badge tone={out ? "danger" : "success"}>{out ? "Out of stock" : "Available"}</Badge>}
          {!p.priced && <Badge tone="warn">{sale ? "Price not set" : "Price to be confirmed"}</Badge>}</div>
      </div>
      <div className="x-prod-ctl">
        {caseUnit && <Field label={`${caseUnit.displayName}s${caseUnit.unitPrice ? ` · ${rupees(caseUnit.unitPrice)}` : ""}`} inputMode="numeric" value={cases} placeholder="0" disabled={out} onChange={e => setCases(e.target.value.replace(/\D/g, "").slice(0, 5))} style={{ width: 96 }} />}
        {pieceUnit && <Field label={`Pieces${pieceUnit.unitPrice ? ` · ${rupees(pieceUnit.unitPrice)}` : ""}`} inputMode="numeric" value={loose} placeholder="0" disabled={out} onChange={e => setLoose(e.target.value.replace(/\D/g, "").slice(0, 6))} style={{ width: 96 }} />}
        <Button sm variant="secondary" icon="plus" disabled={!!reason} onClick={() => {
          if (!norm) return;
          onAdd(p, [...(caseUnit && norm.cases > 0 ? [{ unitId: caseUnit.id, qty: norm.cases }] : []), ...(pieceUnit && norm.loose > 0 ? [{ unitId: pieceUnit.id, qty: norm.loose }] : [])]); setCases(""); setLoose("");
        }}>Add</Button>
      </div>
      <small className={reason && !out && !chk.ok ? "x-err" : out ? "x-err" : "muted"} role={!chk.ok ? "alert" : undefined} style={{ gridColumn: "1 / -1" }}>{reason || (total > 0 ? `${piecesText(total)} in total${norm && per && (norm.cases !== Number(cases || 0) || norm.loose !== Number(loose || 0)) ? ` · counts as ${norm.cases} ${norm.cases === 1 ? "case" : "cases"}${norm.loose ? ` + ${piecesText(norm.loose)}` : ""}` : ""}` : "")}{!reason && left !== undefined && !out && <span className="muted"> · up to {describeQty(left, per)} available</span>}</small>
    </div>
  );
}
