import { useEffect, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { MOVEMENT_LABEL, Product, StockStatus } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { Badge, Button, Field, SelectField } from "../../components/ui.tsx";
import { check, describe as describeQty, normalize } from "../../lib/qty.ts";

/** One cache root for every inventory screen: any change invalidates all of it, so the godown, vehicles, My Stock, approvals and reports never show stale numbers. */
export const INV = "inventory";
/** Stock is shared state that other people change: refresh while the screen is open and when the tab regains focus. */
export const live = { refetchInterval: 30_000, refetchOnWindowFocus: true, staleTime: 5_000 } as const;

export function useInventoryRefresh() {
  const qc = useQueryClient();
  return () => { for (const k of [INV, "approvals", "dashboard", "products"]) qc.invalidateQueries({ queryKey: [k] }); };
}

export const pieces = (n: number) => `${n.toLocaleString("en-IN")} ${n === 1 ? "piece" : "pieces"}`;

/** "2 cases + 3 pieces": the way people count stock. Falls back to pieces for a product without a case size. */
export function Qty({ cases, loose, perCase }: { cases: number; loose: number; perCase?: number | null }) {
  if (!perCase || cases === 0) return <>{pieces(loose)}</>;
  return <>{cases} {cases === 1 ? "case" : "cases"}{loose > 0 ? ` + ${loose} ${loose === 1 ? "piece" : "pieces"}` : ""}</>;
}

const STATUS: Record<StockStatus, ["success" | "warn" | "danger", string]> = { IN_STOCK: ["success", "In stock"], LOW: ["warn", "Low stock"], OUT_OF_STOCK: ["danger", "Out of stock"] };
export const StockBadge = ({ status }: { status: StockStatus }) => <Badge tone={STATUS[status][0]}>{STATUS[status][1]}</Badge>;

export const movementLabel = (t: string) => MOVEMENT_LABEL[t] ?? t.replace(/_/g, " ").toLowerCase().replace(/^\w/, c => c.toUpperCase());

/** Debounced copy of a value, for search boxes that call the server. */
export function useDebounced<T>(value: T, ms = 250): T {
  const [v, setV] = useState(value);
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t); }, [value, ms]);
  return v;
}

type ProductT = z.infer<typeof Product>;
/** Approved products only (they are the only ones that can hold stock). */
export function useApprovedProducts() {
  return useQuery({ queryKey: [INV, "products"], queryFn: () => api("/products?status=APPROVED&limit=500", {}, z.array(Product)), staleTime: 60_000 });
}

export interface Line { productId: string; cases: string; loose: string; unitCost?: string }
export const emptyLine = (): Line => ({ productId: "", cases: "", loose: "", unitCost: "" });
const whole = (v: string) => (/^\d{1,7}$/.test(v.trim()) ? Number(v) : v.trim() === "" ? 0 : NaN);

export function lineTotal(l: Line, perCase: number | null | undefined): number | null {
  const c = whole(l.cases), p = whole(l.loose);
  if (Number.isNaN(c) || Number.isNaN(p)) return null;
  if (c > 0 && !perCase) return null;
  return c * (perCase ?? 0) + p;
}

/** Product + cases + loose pieces rows with a live piece total (the same rule the server applies: cases x pieces-per-case + loose). */
export type Availability = (productId: string) => number | null | undefined;

/** The first problem with a line (immediate feedback; the server re-checks). `available` undefined = not checked against stock. */
export function lineProblem(l: Line, perCase: number | null | undefined, available?: number | null): string | null {
  if (!l.productId) return null;
  const c = check(l.cases, l.loose, perCase, available, false);
  return c.ok ? null : c.message;
}

/** True when any line is empty, invalid or over the available stock: the submit button stays disabled. */
export function linesInvalid(lines: Line[], products: ProductT[], available?: Availability, loading = false): boolean {
  if (loading) return true;
  return lines.some(l => {
    const p = products.find(x => x.id === l.productId);
    if (!p) return true;
    const c = check(l.cases, l.loose, p.piecesPerCase, available ? available(l.productId) : undefined, true);
    return !c.ok;
  });
}

export function LinesEditor({ lines, onChange, withCost, available, availableLabel = "Available" }: { lines: Line[]; onChange: (l: Line[]) => void; withCost?: boolean; available?: Availability; availableLabel?: string }) {
  const products = useApprovedProducts();
  const list = products.data ?? [];
  const set = (i: number, patch: Partial<Line>) => onChange(lines.map((l, k) => (k === i ? { ...l, ...patch } : l)));
  return (
    <div style={{ display: "grid", gap: 12 }}>
      {products.isError && <small className="x-err">The product list could not be loaded. Close this window and try again.</small>}
      {lines.map((l, i) => {
        const p = list.find(x => x.id === l.productId), total = p ? lineTotal(l, p.piecesPerCase) : null;
        const avail = available && p ? available(p.id) : undefined, problem = p ? lineProblem(l, p.piecesPerCase, avail) : null, norm = p ? normalize(l.cases, l.loose, p.piecesPerCase) : null;
        const taken = new Set(lines.filter((_, k) => k !== i).map(x => x.productId));
        return (
          <div key={i} style={{ display: "grid", gap: 8, padding: 12, border: "1px solid var(--line)", borderRadius: 12 }}>
            <SelectField label={`Product ${i + 1}`} value={l.productId} onChange={e => set(i, { productId: e.target.value })} placeholder="Choose a product"
              options={list.filter(x => !taken.has(x.id)).map(x => ({ value: x.id, label: `${x.name} (${x.productCode})${x.piecesPerCase ? ` · ${x.piecesPerCase}/case` : ""}` }))} />
            <div style={{ display: "grid", gap: 8, gridTemplateColumns: "repeat(auto-fit,minmax(120px,1fr))" }}>
              <Field label="Cases" inputMode="numeric" value={l.cases} onChange={e => set(i, { cases: e.target.value.replace(/\D/g, "") })} disabled={!!p && !p.piecesPerCase} />
              <Field label="Loose pieces" inputMode="numeric" value={l.loose} onChange={e => set(i, { loose: e.target.value.replace(/\D/g, "") })} />
              {withCost && <Field label="Cost / piece (₹)" inputMode="decimal" value={l.unitCost ?? ""} onChange={e => set(i, { unitCost: e.target.value.replace(/[^\d.]/g, "") })} />}
            </div>
            {p && available && <small className="muted" data-testid="available">{avail === undefined ? "Checking stock…" : <>{availableLabel}: <b>{describeQty(Math.max(0, avail ?? 0), p.piecesPerCase)}</b>{norm && norm.total > 0 && <> · Requested: <b>{describeQty(norm.total, p.piecesPerCase)}</b></>}</>}</small>}
            {problem && <small className="x-err" role="alert">{problem}</small>}
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
              <span className="muted small">{p ? (total !== null && total > 0 ? <>Total: <b>{pieces(total)}</b>{norm && p.piecesPerCase && (norm.cases !== Number(l.cases || 0) || norm.loose !== Number(l.loose || 0)) && <> · counts as <b>{describeQty(norm.total, p.piecesPerCase).replace(/ \(.*\)$/, "")}</b></>}</> : "Enter cases and/or loose pieces") : "Pick a product first"}</span>
              {lines.length > 1 && <Button sm variant="ghost" type="button" onClick={() => onChange(lines.filter((_, k) => k !== i))}>Remove</Button>}
            </div>
          </div>
        );
      })}
      <div><Button sm variant="secondary" type="button" icon="plus" onClick={() => onChange([...lines, emptyLine()])}>Add another product</Button></div>
    </div>
  );
}

/** Turns editor rows into the API body, or returns a message for the first problem so nothing invalid is sent. */
export function linesToItems(lines: Line[], products: ProductT[], withCost?: boolean): { items: Record<string, unknown>[] } | { error: string } {
  const items: Record<string, unknown>[] = [];
  for (const [i, l] of lines.entries()) {
    const p = products.find(x => x.id === l.productId);
    if (!p) return { error: `Choose a product for line ${i + 1}.` };
    const total = lineTotal(l, p.piecesPerCase);
    if (total === null) return { error: `${p.name}: enter whole numbers${p.piecesPerCase ? "" : " (loose pieces only: this product has no case size)"}.` };
    if (total <= 0) return { error: `${p.name}: enter a quantity greater than zero.` };
    const item: Record<string, unknown> = { productId: p.id, cases: Number(l.cases || 0), loose: Number(l.loose || 0) };
    if (withCost) {
      const c = (l.unitCost ?? "").trim();
      if (c !== "" && !/^\d+(\.\d{1,4})?$/.test(c)) return { error: `${p.name}: enter the cost as a number, for example 12.50.` };
      item.unitCost = c === "" ? 0 : Number(c);
    }
    items.push(item);
  }
  return { items };
}
