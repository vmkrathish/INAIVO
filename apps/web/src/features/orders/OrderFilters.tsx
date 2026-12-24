import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { Badge, Button, Field, SelectField } from "../../components/ui.tsx";

/** The Orders list filters. Every one maps to a filter the server already has; the server decides what each role may use (staff-only ones are refused for everybody else).
 *  Dates are whole business days: the server reads them as Asia/Kolkata days, so the page sends the plain yyyy-mm-dd the person picked and never converts it. */
export type OrderFilterValues = { orderNumber: string; shop: string; dateFrom: string; dateTo: string; orderType: string; deliveryStatus: string; invoiceStatus: string; origin: string; preparationStatus: string; discountStatus: string; routeId: string };
export const NO_FILTERS: OrderFilterValues = { orderNumber: "", shop: "", dateFrom: "", dateTo: "", orderType: "", deliveryStatus: "", invoiceStatus: "", origin: "", preparationStatus: "", discountStatus: "", routeId: "" };

const DELIVERY = [{ value: "NOT_DISPATCHED", label: "Not dispatched" }, { value: "PARTIALLY_DELIVERED", label: "Partly delivered" }, { value: "DELIVERED", label: "Delivered" }, { value: "CANCELLED", label: "Cancelled" }];
const INVOICE = [{ value: "NONE", label: "No invoice" }, { value: "DRAFT", label: "Draft" }, { value: "ISSUED", label: "Issued" }];
const TYPE = [{ value: "CUSTOMER_ORDER", label: "Customer order" }, { value: "FIELD_SALE", label: "Field sale" }];
const ORIGIN = [{ value: "CUSTOMER", label: "Customer" }, { value: "OFFICE", label: "Office staff" }, { value: "SALESMAN", label: "Salesman" }];
const PREP = [{ value: "NOT_STARTED", label: "Not started" }, { value: "IN_PREPARATION", label: "In preparation" }, { value: "PREPARED", label: "Prepared" }];
const DISCOUNT = [{ value: "NONE", label: "No discount" }, { value: "PENDING_ADMIN_APPROVAL", label: "Waiting for administrator" }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }];

/** Query-string pairs for the filters that are set (the date range is dropped if it is backwards, the form already stops that). */
export function filterParams(v: OrderFilterValues): Record<string, string> {
  const out: Record<string, string> = {};
  (Object.keys(v) as (keyof OrderFilterValues)[]).forEach(k => { const x = v[k].trim(); if (x) out[k] = x; });
  return out;
}
export const activeCount = (v: OrderFilterValues) => Object.keys(filterParams(v)).length;

/** `manage` = office staff / administrator, `rep` = a salesman, otherwise a customer. `flow` = order preparation switched on (the source / preparation / discount filters exist only then). */
export function OrderFilters({ value, onApply, manage, rep, flow }: { value: OrderFilterValues; onApply: (v: OrderFilterValues) => void; manage: boolean; rep: boolean; flow: boolean }) {
  const [open, setOpen] = useState(false), [d, setD] = useState<OrderFilterValues>(value);
  const set = (k: keyof OrderFilterValues) => (e: { target: { value: string } }) => setD(p => ({ ...p, [k]: e.target.value }));
  const routes = useQuery({ queryKey: ["routes", "order-filter"], enabled: manage && open, queryFn: () => api("/routes", {}, z.array(z.object({ id: z.string(), name: z.string(), active: z.boolean() }))), staleTime: 60_000 });
  const backwards = !!d.dateFrom && !!d.dateTo && d.dateFrom > d.dateTo;
  const n = activeCount(value);
  return (
    <div style={{ marginBottom: 12 }}>
      <div style={{ display: "flex", gap: 8, alignItems: "center", flexWrap: "wrap" }}>
        <Button variant="secondary" sm icon="sliders" aria-expanded={open} aria-controls="order-filters" onClick={() => setOpen(o => !o)}>Filters</Button>
        {n > 0 && <Badge>{n} applied</Badge>}
        {n > 0 && <Button variant="ghost" sm onClick={() => { setD(NO_FILTERS); onApply(NO_FILTERS); }}>Clear filters</Button>}
      </div>
      {open && (
        <form id="order-filters" aria-label="Order filters" onSubmit={e => { e.preventDefault(); if (!backwards) onApply(d); }} style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))", gap: 12, marginTop: 12 }}>
          <Field label="Order number" value={d.orderNumber} onChange={set("orderNumber")} maxLength={40} />
          {(manage || rep) && <Field label="Shop" value={d.shop} onChange={set("shop")} maxLength={100} />}
          {manage && <SelectField label="Route" value={d.routeId} onChange={set("routeId")} placeholder="All routes" options={(routes.data ?? []).filter(r => r.active).map(r => ({ value: r.id, label: r.name }))} />}
          <Field label="From date" type="date" value={d.dateFrom} onChange={set("dateFrom")} />
          <Field label="To date" type="date" value={d.dateTo} onChange={set("dateTo")} error={backwards ? "The start date is after the end date" : undefined} />
          <SelectField label="Delivery" value={d.deliveryStatus} onChange={set("deliveryStatus")} placeholder="Any" options={DELIVERY} />
          {manage && <SelectField label="Invoice" value={d.invoiceStatus} onChange={set("invoiceStatus")} placeholder="Any" options={INVOICE} />}
          {manage && <SelectField label="Order type" value={d.orderType} onChange={set("orderType")} placeholder="Any" options={TYPE} />}
          {manage && flow && <SelectField label="Created by" value={d.origin} onChange={set("origin")} placeholder="Anyone" options={ORIGIN} />}
          {manage && flow && <SelectField label="Preparation" value={d.preparationStatus} onChange={set("preparationStatus")} placeholder="Any" options={PREP} />}
          {manage && flow && <SelectField label="Discount" value={d.discountStatus} onChange={set("discountStatus")} placeholder="Any" options={DISCOUNT} />}
          <div style={{ display: "flex", gap: 8, alignItems: "end" }}>
            <Button type="submit" sm disabled={backwards}>Apply filters</Button>
            <Button type="button" variant="ghost" sm onClick={() => { setD(NO_FILTERS); onApply(NO_FILTERS); }}>Reset</Button>
          </div>
        </form>)}
    </div>
  );
}
