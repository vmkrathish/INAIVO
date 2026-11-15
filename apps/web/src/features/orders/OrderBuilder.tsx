import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { CatalogueItem, OrderDetail, SaleCustomer } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { fromPaise, toPaise } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, Field, SearchBox, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { idem, live, ORD, rupees, useActionKey, useOrdersRefresh } from "./shared.tsx";
import { useDebounced } from "../inventory/shared.tsx";

interface CartLine { productId: string; name: string; code: string; unitId: string; unitName: string; unitPrice: string | null; qty: number }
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
    if (cart.some(l => l.unitPrice === null)) return setErr("One of the products has no approved price yet. Remove it to continue.");
    place.mutate();
  };
  const add = (p: CatalogueItem, unitId: string, qty: number) => {
    const u = p.units.find(x => x.id === unitId); if (!u || qty < 1) return;
    setErr(""); key.reset();
    setCart(c => { const i = c.findIndex(l => l.productId === p.productId && l.unitId === unitId);
      return i >= 0 ? c.map((l, k) => (k === i ? { ...l, qty: l.qty + qty } : l)) : [...c, { productId: p.productId, name: p.name, code: p.productCode, unitId, unitName: u.displayName, unitPrice: u.unitPrice, qty }]; });
  };
  const items = cat.data ?? [];
  return (
    <div className="x-order-grid">
      <Card>
        <CardHead title={sale ? "Products on your vehicle" : "Products"} sub={sale ? "Only what you are carrying can be sold." : "Prices are the agency's approved prices."} />
        {sale && <div style={{ padding: "0 16px 12px" }}><SelectField label="Sell to" required value={customer} onChange={e => setCustomer(e.target.value)} placeholder={shops.isLoading ? "Loading shops" : "Choose a shop on your route"}
          options={(shops.data ?? []).map(s => ({ value: s.id, label: `${s.shopName} · ${s.city}` }))} /></div>}
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search product" /></div>
        {cat.isLoading ? <SkeletonRows onRetry={() => cat.refetch()} /> : cat.isError ? <ErrorState error={cat.error} onRetry={() => cat.refetch()} /> : items.length === 0 ? (
          <EmptyState icon="package" title={q ? "No products match" : sale ? "Nothing on your vehicle" : "No products yet"}>{q ? "Try a different search." : sale ? "Ask the office to load stock onto your vehicle." : "Products appear here once the agency adds them."}</EmptyState>
        ) : <div className="x-prod-list">{items.map(p => <ProductRow key={p.productId} p={p} sale={sale} onAdd={add} />)}</div>}
      </Card>
      <Card className="x-cart">
        <CardHead title={sale ? "This sale" : "Your cart"} sub={cart.length ? `${cart.length} ${cart.length === 1 ? "item" : "items"}` : "Nothing added yet"} />
        <div style={{ padding: 16, display: "grid", gap: 12 }}>
          {cart.length === 0 ? <span className="muted small">Choose a unit and quantity on a product, then add it.</span> : cart.map((l, i) => (
            <div key={l.productId + l.unitId} className="x-cart-line">
              <div style={{ minWidth: 0 }}><b>{l.name}</b><div className="muted small">{l.unitName} · {rupees(l.unitPrice)} each</div></div>
              <input className="x-input" aria-label={`Quantity of ${l.name}`} inputMode="numeric" value={String(l.qty)} style={{ width: 70 }}
                onChange={e => { const n = Number(e.target.value.replace(/\D/g, "")); key.reset(); setCart(c => c.map((x, k) => (k === i ? { ...x, qty: Math.min(Math.max(n, 1), 100000) } : x))); }} />
              <Button sm variant="ghost" aria-label={`Remove ${l.name}`} onClick={() => { key.reset(); setCart(c => c.filter((_, k) => k !== i)); }}>Remove</Button>
            </div>))}
          {cart.length > 0 && <div style={{ display: "flex", justifyContent: "space-between" }}><span className="muted">Estimated total</span><b>{rupees(total)}</b></div>}
          <TextareaField label="Note (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
          {!sale && <Banner tone="info">The agency confirms your order and keeps the stock for you. You pay only after delivery, as agreed with the agency.</Banner>}
          {err && <small className="x-err" role="alert">{err}</small>}
          <Button block loading={place.isPending} onClick={submit} icon={sale ? "check" : "cart"}>{sale ? "Record sale" : "Place order"}</Button>
        </div>
      </Card>
    </div>
  );
}

function ProductRow({ p, sale, onAdd }: { p: CatalogueItem; sale: boolean; onAdd: (p: CatalogueItem, unitId: string, qty: number) => void }) {
  const [unit, setUnit] = useState(p.units[0]?.id ?? ""), [qty, setQty] = useState("1");
  const out = sale ? (p.onVehiclePieces ?? 0) <= 0 : p.availability === "OUT_OF_STOCK";
  return (
    <div className="x-prod-row">
      <div style={{ minWidth: 0 }}>
        <b>{p.name}</b><div className="muted small">{p.productCode}{p.brand ? ` · ${p.brand}` : ""}</div>
        <div style={{ marginTop: 4 }}>{sale ? <Badge tone={out ? "danger" : "success"}>{out ? "None on vehicle" : `${p.onVehiclePieces} on vehicle`}</Badge> : <Badge tone={out ? "danger" : "success"}>{out ? "Out of stock" : "Available"}</Badge>}
          {!p.priced && <Badge tone="warn">Price not set</Badge>}</div>
      </div>
      <div className="x-prod-ctl">
        <SelectField label="Unit" value={unit} onChange={e => setUnit(e.target.value)} options={p.units.map(u => ({ value: u.id, label: `${u.displayName}${u.unitPrice ? ` · ${rupees(u.unitPrice)}` : ""}` }))} />
        <Field label="Qty" inputMode="numeric" value={qty} onChange={e => setQty(e.target.value.replace(/\D/g, "").slice(0, 6))} style={{ width: 80 }} />
        <Button sm variant="secondary" icon="plus" disabled={out || !p.priced || !unit || Number(qty) < 1} onClick={() => onAdd(p, unit, Number(qty))}>Add</Button>
      </div>
    </div>
  );
}
