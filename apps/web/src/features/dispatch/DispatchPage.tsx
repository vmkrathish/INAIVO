import { useEffect, useMemo, useRef, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { RouteRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, ErrorState, errorText, Field, PageHeader, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { newKey } from "../orders/shared.tsx";
import { rs } from "../invoices/shared.tsx";
import { Dispatch, Eligible, PAY_LABEL, PAY_TONE, qtyLabel, Report, VehicleOption } from "./types.ts";
import { ReportView } from "./ReportView.tsx";

interface Applied { routeIds: string[]; allRoutes: boolean; dateFrom: string; dateTo: string; search: string }

/** A compact multi-select with checkboxes: one button that shows what is selected, and a small panel with "All routes" and each active route. Replaces the old block of route chips. */
function RouteMultiSelect({ routes, loading, all, ids, onChange }: { routes: RouteRow[]; loading: boolean; all: boolean; ids: string[]; onChange: (all: boolean, ids: string[]) => void }) {
  const [open, setOpen] = useState(false), box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const away = (e: MouseEvent) => { if (box.current && !box.current.contains(e.target as Node)) setOpen(false); };
    const esc = (e: KeyboardEvent) => { if (e.key === "Escape") setOpen(false); };
    document.addEventListener("mousedown", away); document.addEventListener("keydown", esc);
    return () => { document.removeEventListener("mousedown", away); document.removeEventListener("keydown", esc); };
  }, [open]);
  const chosen = routes.filter(r => ids.includes(r.id));
  const summary = all ? "All routes" : chosen.length === 0 ? "Select routes" : chosen.length <= 2 ? chosen.map(r => r.name).join(", ") : `${chosen.length} routes selected`;
  const toggle = (id: string, on: boolean) => onChange(false, on ? [...ids, id] : ids.filter(i => i !== id));
  return (
    <div className="x-route-select" ref={box}>
      <span className="muted small x-route-label" id="route-select-label">Routes</span>
      <div className="x-route-row">
        <button type="button" className="x-btn secondary x-route-trigger" aria-haspopup="true" aria-expanded={open} aria-labelledby="route-select-label route-select-value" onClick={() => setOpen(o => !o)}>
          <span id="route-select-value" data-testid="route-summary">{loading ? "Loading routes…" : summary}</span><span aria-hidden="true">▾</span></button>
        {(all || ids.length > 0) && <button type="button" className="x-btn ghost sm" onClick={() => onChange(false, [])}>Clear</button>}
      </div>
      {open && (
        <div className="x-route-panel" role="group" aria-label="Routes">
          <label className="x-route-opt strong"><input type="checkbox" checked={all} onChange={e => onChange(e.target.checked, [])} /> All routes</label>
          {routes.map(r => (
            <label key={r.id} className="x-route-opt"><input type="checkbox" checked={all || ids.includes(r.id)} disabled={all} onChange={e => toggle(r.id, e.target.checked)} /> {r.name}{r.code ? ` (${r.code})` : ""}</label>))}
          {routes.length === 0 && !loading && <span className="muted small">No active routes</span>}
        </div>)}
      {!all && chosen.length > 0 && <div className="x-route-chips" data-testid="route-chips">{chosen.map(r => <span key={r.id} className="x-chip x-chip-sm">{r.name}<button type="button" aria-label={`Remove ${r.name}`} onClick={() => toggle(r.id, false)}>×</button></span>)}</div>}
    </div>
  );
}

/** Merge Bills & Prepare Route Dispatch: filter -> select invoices -> merge into one report -> confirm with vehicle and salesman. Nothing is listed before a filter is applied. */
export function DispatchPage() {
  const can = useCan(), manage = can("dispatch:manage"), nav = useNavigate(), toast = useToast();
  const [allRoutes, setAllRoutes] = useState(false), [routeIds, setRouteIds] = useState<string[]>([]), [dateFrom, setFrom] = useState(""), [dateTo, setTo] = useState(""), [search, setSearch] = useState("");
  const [applied, setApplied] = useState<Applied | null>(null), [picked, setPicked] = useState<string[]>([]), [report, setReport] = useState<Report | null>(null);
  const [vehicleId, setVehicleId] = useState(""), [notes, setNotes] = useState(""), [date, setDate] = useState(""), [confirming, setConfirming] = useState(false);
  const key = useRef(newKey());
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000 });
  const vehicles = useQuery({ queryKey: ["dispatch", "vehicles"], enabled: manage, queryFn: () => api("/dispatches/vehicles", {}, z.array(VehicleOption)), staleTime: 30_000 });
  const params = useMemo(() => {
    if (!applied) return "";
    const p = new URLSearchParams();
    applied.routeIds.forEach(r => p.append("routeIds", r));
    if (applied.allRoutes) p.set("allRoutes", "true");
    if (applied.dateFrom) p.set("dateFrom", applied.dateFrom);
    if (applied.dateTo) p.set("dateTo", applied.dateTo);
    if (applied.search) p.set("search", applied.search);
    return p.toString();
  }, [applied]);
  const list = useQuery({ queryKey: ["dispatch", "eligible", params], enabled: !!applied, queryFn: () => api(`/dispatches/eligible-invoices?${params}`, {}, Eligible), staleTime: 5_000 });
  const items = list.data?.items ?? [];
  const activeRoutes = (routes.data ?? []).filter(r => r.active);
  const hasFilter = allRoutes || routeIds.length > 0 || !!dateFrom || !!dateTo || !!search.trim();

  const apply = () => { setApplied({ routeIds: allRoutes ? [] : routeIds, allRoutes, dateFrom, dateTo, search: search.trim() }); setPicked([]); setReport(null); key.current = newKey(); };
  const reset = () => { setAllRoutes(false); setRouteIds([]); setFrom(""); setTo(""); setSearch(""); setApplied(null); setPicked([]); setReport(null); };
  const toggle = (id: string) => { setPicked(p => (p.includes(id) ? p.filter(x => x !== id) : [...p, id])); setReport(null); key.current = newKey(); };

  const merge = useMutation({ mutationFn: () => api("/dispatches/preview", { method: "POST", body: JSON.stringify({ invoiceIds: picked }) }, Report), onSuccess: setReport, onError: e => toast.error(errorText(e)) });
  const vehicle = (vehicles.data ?? []).find(v => v.id === vehicleId);
  const [manPick, setManPick] = useState("");
  const men = vehicle?.salesmen ?? [], several = men.length > 1;
  const man = several ? men.find(m => m.id === manPick) : undefined;
  const salesmanId = several ? man?.id : vehicle?.salesmanId ?? undefined, salesmanName = several ? man?.name : vehicle?.salesmanName;
  const routeNames = useMemo(() => Array.from(new Set((report?.shops ?? []).map(s => s.routeName).filter(Boolean))).join(", ") || "No route recorded", [report]);
  const confirm = useMutation({
    mutationFn: () => api("/dispatches", { method: "POST", headers: { "Idempotency-Key": key.current }, body: JSON.stringify({ invoiceIds: picked, vehicleId, salesmanId, routeIds: applied && !applied.allRoutes ? applied.routeIds : [], dispatchDate: date || undefined, notes: notes.trim() || undefined }) }, Dispatch),
    onSuccess: d => { toast.success(`Dispatch ${d.dispatchNumber} prepared`); nav(`/dispatches/${d.id}`); }, onError: e => { setConfirming(false); toast.error(errorText(e)); },
  });

  return (
    <>
      <PageHeader title="Merge Bills & Prepare Route Dispatch" subtitle="Pick issued invoices by route and date, merge them into one route-sales sheet, then confirm the dispatch. Original invoices are never changed; no stock moves."
        crumbs={[{ to: "/inventory/vehicles", label: "Vehicles & Loading" }, { label: "Route dispatch" }]} actions={<Link className="x-btn secondary" to="/dispatches">Dispatch history</Link>} />
      <Card>
        <CardHead title="1. Filter invoices" sub="Invoices that are not delivered and not already on a dispatch" />
        <div className="x-card-pad" style={{ display: "grid", gap: 12 }}>
          <RouteMultiSelect routes={activeRoutes} loading={routes.isLoading} all={allRoutes} ids={routeIds}
            onChange={(all, ids) => { setAllRoutes(all); setRouteIds(ids); }} />
          <div style={{ display: "grid", gap: 12, gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))" }}>
            <Field label="From date" type="date" value={dateFrom} onChange={e => setFrom(e.target.value)} />
            <Field label="To date" type="date" value={dateTo} onChange={e => setTo(e.target.value)} />
            <Field label="Search" placeholder="Shop, invoice number or customer" value={search} onChange={e => setSearch(e.target.value)} onKeyDown={e => { if (e.key === "Enter" && hasFilter) apply(); }} />
          </div>
          <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}><Button icon="search" disabled={!hasFilter} onClick={apply}>Show invoices</Button><Button variant="secondary" onClick={reset}>Reset</Button>
            {!hasFilter && <span className="muted small" style={{ alignSelf: "center" }}>Choose All Routes, a route, a date or a search to see invoices.</span>}</div>
        </div>
      </Card>

      {applied && (
        <Card>
          <CardHead title="2. Select invoices" sub={list.data ? `${items.length} shown${list.data.total > items.length ? ` of ${list.data.total}` : ""} · ${picked.length} selected` : undefined}
            action={<span style={{ display: "inline-flex", gap: 6, flexWrap: "wrap" }}><Button sm variant="secondary" disabled={!items.length} onClick={() => { setPicked(items.map(i => i.invoiceId)); setReport(null); key.current = newKey(); }}>Select All</Button>
              <Button sm variant="secondary" disabled={!picked.length} onClick={() => { setPicked([]); setReport(null); }}>Clear Selection</Button></span>} />
          {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : items.length === 0 ? (
            <EmptyState icon="file" title="No eligible invoices">Nothing matches these filters. Delivered, cancelled, draft and already-dispatched invoices are not listed.</EmptyState>
          ) : (
            <div className="x-table-wrap"><table className="x-table cards" aria-label="Eligible invoices"><thead><tr><th aria-label="Select" /><th>Shop</th><th>Invoice</th><th>Date</th><th>Products</th><th className="num">Total</th><th>Payment</th></tr></thead><tbody>
              {items.map(i => (
                <tr key={i.invoiceId} data-testid="eligible-row">
                  <td><input type="checkbox" aria-label={`Select invoice ${i.invoiceNumber} of ${i.shopName}`} checked={picked.includes(i.invoiceId)} onChange={() => toggle(i.invoiceId)} /></td>
                  <td className="lead"><span className="name" style={{ overflowWrap: "anywhere" }}>{i.shopName}</span><br /><span className="muted small">{[i.customerCode, i.routeName].filter(Boolean).join(" · ")}</span></td>
                  <td data-label="Invoice">{i.invoiceNumber}</td><td data-label="Date">{formatDate(i.invoiceDate)}</td>
                  <td data-label="Products" className="small">{i.products.map((p, n) => <div key={n}>{p.complementary ? "Complimentary: " : ""}{p.name} – {qtyLabel(p.cases, p.loose)}</div>)}</td>
                  <td className="num strong" data-label="Total">{rs(i.total)}</td>
                  <td data-label="Payment"><Badge tone={PAY_TONE[i.paymentStatus] as "success"}>{PAY_LABEL[i.paymentStatus]}</Badge>{i.paymentStatus !== "PAID" && <div className="muted small">Due {rs(i.due)}</div>}</td>
                </tr>))}
            </tbody></table></div>
          )}
          <div className="x-card-pad"><Button disabled={picked.length === 0} loading={merge.isPending} onClick={() => merge.mutate()}>Merge Bills{picked.length ? ` (${picked.length})` : ""}</Button></div>
        </Card>
      )}

      {report && (
        <>
          <ReportView report={report} />
          <Card>
            <CardHead title="3. Confirm & prepare dispatch" sub="Review the report above, then choose the vehicle" />
            {!manage ? <div className="x-card-pad"><Banner tone="info">Your role can review the merged report but cannot prepare a dispatch.</Banner></div> : (
              <div className="x-card-pad" style={{ display: "grid", gap: 12 }}>
                <div style={{ display: "grid", gap: 12, gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))" }}>
                  <SelectField label="Vehicle" value={vehicleId} onChange={e => { setVehicleId(e.target.value); setManPick(""); }} placeholder="Choose a vehicle" options={(vehicles.data ?? []).map(v => ({ value: v.id, label: `${v.registrationNumber} – ${v.vehicleName}` }))} />
                  {several ? <SelectField label="Responsible salesman" value={manPick} onChange={e => setManPick(e.target.value)} placeholder="Choose who takes it" options={men.map(m => ({ value: m.id, label: m.name }))} /> : <div className="x-field"><label>Responsible salesman</label><div className="x-input" style={{ display: "flex", alignItems: "center" }} data-testid="salesman">{vehicle ? (vehicle.salesmanName ?? "No salesman assigned to this vehicle") : "Choose a vehicle first"}</div></div>}
                  <Field label="Dispatch date" type="date" value={date} onChange={e => setDate(e.target.value)} help="Leave empty for today" />
                </div>
                <TextareaField label="Note (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
                <div><Button disabled={!vehicleId || (several && !man) || confirm.isPending} onClick={() => setConfirming(true)}>Confirm &amp; Prepare Dispatch</Button></div>
              </div>)}
          </Card>
        </>
      )}
      {confirming && report && (
        <ConfirmDialog title="Confirm & Prepare Dispatch" confirmLabel="Confirm dispatch" busy={confirm.isPending} onClose={() => setConfirming(false)} onConfirm={() => confirm.mutate()}>
          <div data-testid="confirm-summary" style={{ display: "grid", gap: 6 }}>
            <div><b>{report.totals.invoiceCount}</b> invoices · <b>{report.totals.shopCount}</b> shops</div>
            <div>Routes: {routeNames}</div>
            <div>Vehicle: {vehicle ? `${vehicle.registrationNumber} – ${vehicle.vehicleName}` : "—"} · Salesman: {salesmanName ?? "none assigned"}</div>
            <div>Products: {report.products.map(p => `${p.name} ${qtyLabel(p.total.cases, p.total.loose)}`).join("; ")}</div>
            <div>Invoiced {rs(report.totals.invoiceTotal)} · Balance due {rs(report.totals.due)}</div>
            <div className="muted small">Each shop is sent only its own order details. No stock moves and the original invoices stay unchanged.</div>
          </div>
        </ConfirmDialog>)}
    </>
  );
}
