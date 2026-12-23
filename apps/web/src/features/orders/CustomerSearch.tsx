import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { RouteRow, SaleCustomer } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { Button, ErrorState } from "../../components/ui.tsx";
import { useDebounced } from "../inventory/shared.tsx";
import { ORD } from "./shared.tsx";

export type PickedCustomer = z.infer<typeof SaleCustomer>;
export const MIN_SEARCH = 2, SEARCH_LIMIT = 25, SEARCH_DEBOUNCE_MS = 300;

/** Type-ahead customer search for placing an order on someone's behalf. The server searches customer ID, shop name, owner and phone; this asks only after a short pause and at least MIN_SEARCH characters. */
export function CustomerSearch({ value, onChange }: { value: PickedCustomer | null; onChange: (c: PickedCustomer | null) => void }) {
  const can = useCan(), rep = !can("order:manage") && can("order:create");   // a salesman is offered only the customers on routes he works (the server enforces it)
  const [text, setText] = useState(""), [route, setRoute] = useState("");
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000, retry: false, enabled: !value });
  const choices = (routes.data ?? []).filter(r => r.active !== false);
  const term = useDebounced(text.trim(), SEARCH_DEBOUNCE_MS);
  const typing = text.trim() !== term;                                  // the pause has not elapsed yet
  const long = text.trim().length >= MIN_SEARCH || !!route, ready = term.length >= MIN_SEARCH;   // `long`: what is typed now; `ready`: what the server may be asked
  const q = useQuery({
    queryKey: [ORD, "customer-search", term, route], enabled: (ready || !!route) && !value, staleTime: 15_000,
    queryFn: () => api(`/orders/customer-picker?${new URLSearchParams({ search: ready ? term : "", limit: String(SEARCH_LIMIT), ...(route ? { routeId: route } : {}) })}`, {}, z.array(SaleCustomer)),
  });
  if (value) {
    return (
      <div className="x-field" data-testid="picked-customer">
        <span className="x-label">Order for</span>
        <div style={{ display: "flex", gap: 8, alignItems: "center", flexWrap: "wrap" }}>
          <b>{value.shopName}</b><span className="muted small">{value.customerCode ? `${value.customerCode} · ` : ""}{value.ownerName} · {value.city} · {value.phone}</span>
          <Button sm variant="secondary" onClick={() => { onChange(null); setText(""); }}>Change</Button>
        </div>
      </div>
    );
  }
  const rows = q.data ?? [];
  return (
    <div className="x-field">
      <label className="x-label" htmlFor="customer-search">Order for <span aria-hidden="true">*</span></label>
      {choices.length > 0 && <select aria-label="Route" className="x-input" style={{ marginBottom: 6 }} value={route} onChange={e => setRoute(e.target.value)}>
        <option value="">All routes{rep ? " (yours)" : ""}</option>{choices.map(r => <option key={r.id} value={r.id}>{r.name}</option>)}</select>}
      <input id="customer-search" className="x-input" type="search" autoComplete="off" placeholder="Search by customer ID, shop name, owner or phone" value={text} onChange={e => setText(e.target.value)} />
      {!long ? <small className="muted">Type at least {MIN_SEARCH} characters of the customer ID, shop name, owner or phone number.{rep ? " Only customers on your routes are listed." : ""}</small>
        : (typing && !route) || (!ready && !route) || q.isLoading ? <small className="muted" role="status">Searching…</small>
        : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} />
        : rows.length === 0 ? <small className="muted" role="status">{rep ? `No customer on your routes matches “${term}”. If the shop is not on your route, ask the office to place the order.` : `No customer matches “${term}”. Check the spelling or try the phone number.`}</small>
        : <ul className="x-list" aria-label="Matching customers" style={{ maxHeight: 240, overflow: "auto", margin: "6px 0 0", padding: 0, listStyle: "none" }}>
          {rows.map(c => <li key={c.id}><button type="button" className="x-input" style={{ width: "100%", textAlign: "left", cursor: "pointer" }} onClick={() => onChange(c)}>
            <b>{c.shopName}</b> <span className="muted small">{c.customerCode ? `${c.customerCode} · ` : ""}{c.ownerName} · {c.city} · {c.phone}</span></button></li>)}
          {rows.length >= SEARCH_LIMIT && <li className="muted small" style={{ padding: "6px 2px" }}>Showing the first {SEARCH_LIMIT}. Type more to narrow the list.</li>}
        </ul>}
    </div>
  );
}
