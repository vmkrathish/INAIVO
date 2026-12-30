import { useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { Button, ErrorState, Field, Thumb } from "../../components/ui.tsx";
import { INV, rs } from "./shared.tsx";
import { SelectButton } from "../orders/QuantityCard.tsx";
import { describe as describeQty, piecesText } from "../../lib/qty.ts";

export const ProductHit = z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), hsnCode: z.string().nullable(), piecesPerCase: z.number().int(), ratePerCase: z.string().nullable(), pieceMrp: z.string().nullable().optional(),
  brand: z.string().nullable().optional(), imageFileId: z.string().uuid().nullable().optional(), sellablePieces: z.number().int().optional() });
export type Hit = z.infer<typeof ProductHit>;

/** The catalogue an ORDER is built from (GET /orders/catalogue): approved products with their ordering units, approved price and the godown stock not yet promised. */
const CatalogueRow = z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), brand: z.string().nullable().optional(), imageFileId: z.string().uuid().nullable().optional(), casePieces: z.number().int().nullable().optional(),
  orderablePieces: z.number().int().optional(), units: z.array(z.object({ id: z.string(), unitCode: z.string(), pieceQuantity: z.number().int(), unitPrice: z.string().nullable() })) });
export type CardHit = Hit & { caseUnitId?: string; pieceUnitId?: string | null; needsPrice?: boolean };
/** A catalogue row in the shape a card reads; nothing when it cannot be ordered by the case. */
const orderHit = (p: z.infer<typeof CatalogueRow>): CardHit[] => {
  const caseU = p.units.find(u => u.unitCode === "CASE"), pieceU = p.units.find(u => u.unitCode === "PIECE"), per = p.casePieces ?? 0;
  if (!caseU || per < 1) return [];
  return [{ productId: p.productId, productCode: p.productCode, name: p.name, hsnCode: null, piecesPerCase: per, ratePerCase: caseU.unitPrice, pieceMrp: null, brand: p.brand, imageFileId: p.imageFileId,
    sellablePieces: p.orderablePieces, caseUnitId: caseU.id, pieceUnitId: pieceU?.id ?? null, needsPrice: caseU.unitPrice === null }];
};
export type Source = "order" | "invoice";
export const catalogueKey = (source: Source) => [INV, "lookup", "catalogue", source];
const load = async (source: Source): Promise<CardHit[]> => source === "order"
  ? (await wholeCatalogue(z.array(CatalogueRow))).flatMap(orderHit)
  : api("/invoices/lookup/products?all=true", {}, z.array(ProductHit));

const matches = (h: Hit, needle: string) => [h.name, h.productCode, h.brand].some(v => (v ?? "").toLowerCase().includes(needle));
const available = (pieces: number, per: number) => pieces === 0 ? "None in the godown" : describeQty(pieces, per);

const PAGE = 500;
/** Every approved product, read page by page: nothing is left out of the row or the search however large the catalogue grows.
 *  Stops on a short page, or on a page that brings nothing new (a server that does not know `offset`). */
export async function wholeCatalogue<T extends { productId: string }>(schema: z.ZodType<T[], z.ZodTypeDef, unknown>): Promise<T[]> {
  const seen = new Map<string, T>();
  for (let offset = 0; ; offset += PAGE) {
    const page = (await api(`/orders/catalogue?inStockOnly=false&limit=${PAGE}${offset ? `&offset=${offset}` : ""}`, {}, schema)) as T[], before = seen.size;
    for (const p of page) seen.set(p.productId, p);
    if (page.length < PAGE || seen.size === before) return [...seen.values()];
  }
}

/** One definition of the catalogue query, so the cards and the line stock limits read the same cached list. */
export const useCatalogue = (source: Source, enabled = true) => useQuery({ queryKey: catalogueKey(source), queryFn: () => load(source), staleTime: 15_000, refetchInterval: 30_000, enabled });

/** A tick adds the product, shows "Added" for a moment and clears itself, so the same product can be ticked again to add more. It cannot be ticked twice while it shows "Added".
 *  `onPick` returns why nothing was added, or null when it was: a refusal is never shown as success. */
export function PickBox({ name, label, disabled, onPick }: { name: string; label: string; disabled?: boolean; onPick: () => string | null }) {
  const [added, setAdded] = useState(false), timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  useEffect(() => () => clearTimeout(timer.current), []);
  const tick = () => { if (added || onPick()) return; setAdded(true); timer.current = setTimeout(() => setAdded(false), 900); };
  return (
    <label className={`x-pick${added ? " added" : ""}${disabled ? " off" : ""}`}>
      <input type="checkbox" checked={added} disabled={disabled || added} onChange={tick} aria-label={`Add ${name}`} />
      <span role="status">{added ? "Added ✓" : label}</span>
    </label>
  );
}

/** Every product, shown at once in one horizontally scrolling row; the search box filters what is already loaded. Ticking a card adds it to the list below, or raises the quantity of the line
 *  it already has. "Retail price" is the approved retailer price per case, not the piece MRP or any purchase price. */
export function ProductCarousel({ source, onSelect, isSelected, selectOnce }: { source: Source; onSelect: (h: CardHit) => string | null; isSelected: (productId: string) => boolean;
  /** Edit order: Select adds once and the card reads Selected (no repeat adding). The invoice editor keeps its tick-to-add box. */
  selectOnce?: boolean }) {
  const [text, setText] = useState(""), needle = text.trim().toLowerCase();
  const q = useCatalogue(source);
  const [refused, setRefused] = useState("");
  const track = useRef<HTMLUListElement>(null);
  useEffect(() => { if (track.current) track.current.scrollLeft = 0; }, [needle]);
  const shown = (q.data ?? []).filter(h => !needle || matches(h, needle));
  const pick = (h: CardHit) => { const why = onSelect(h); setRefused(why ?? ""); return why; };
  const scroll = (dir: -1 | 1) => track.current?.scrollBy?.({ left: dir * track.current.clientWidth * 0.8, behavior: "smooth" });
  return (
    <div className="x-pcar">
      <Field label="Search products" value={text} onChange={e => setText(e.target.value)} placeholder="Search by name, code or brand" autoComplete="off" />
      {q.isLoading ? <div className="x-pcar-state" data-testid="products-loading"><span className="x-spin" /> <span className="muted">Loading products…</span></div>
        : q.isError && !q.data ? <ErrorState error={q.error} onRetry={() => q.refetch()} />
        : (q.data ?? []).length === 0 ? <div className="x-pcar-state muted" data-testid="products-none">No approved products are ready to bill. A product needs approval and a case size.</div>
        : <>
          <div className="x-pcar-bar">
            <span className="muted small" data-testid="product-count">{needle ? `${shown.length} of ${q.data!.length} products` : `${shown.length} ${shown.length === 1 ? "product" : "products"}`} · scroll sideways</span>
            <span className="x-pcar-arrows"><Button variant="secondary" sm aria-label="Scroll products left" onClick={() => scroll(-1)}>‹</Button><Button variant="secondary" sm aria-label="Scroll products right" onClick={() => scroll(1)}>›</Button></span>
          </div>
          <p className="x-pcar-said small x-err" role="status" data-testid="select-message">{refused}</p>
          {shown.length === 0 ? <div className="x-pcar-state muted">No product matches.</div> :
            <ul className="x-pcar-track" aria-label="Products" ref={track}>{shown.map(h => {
              const none = h.sellablePieces === 0, picked = isSelected(h.productId), unpriced = !!h.needsPrice;
              return (
                <li key={h.productId} className={`x-pcar-card${picked ? " on" : ""}${none ? " none" : ""}`} data-testid="product-card">
                  <div className="x-pcar-head"><Thumb fileId={h.imageFileId} name={h.name} viewable={false} /><b title={h.name}>{h.name}</b></div>
                  <dl>
                    <div><dt>Brand</dt><dd>{h.brand || "No brand"}</dd></div>
                    <div><dt>Per case</dt><dd>{piecesText(h.piecesPerCase)}</dd></div>
                    <div className="wide"><dt>Available</dt><dd>{h.sellablePieces === undefined ? "Not reported" : available(h.sellablePieces, h.piecesPerCase)}</dd></div>
                    <div className="wide"><dt>Retail price</dt><dd className="price">{h.ratePerCase ? `${rs(h.ratePerCase)} / case` : "Not set"}</dd></div>
                  </dl>
                  {selectOnce ? <SelectButton name={h.name} selected={picked} unavailable={none ? "Out of stock" : unpriced ? "No price yet" : null} onSelect={() => pick(h)} />
                    : <PickBox name={h.name} disabled={none || unpriced} label={none ? "Out of stock" : unpriced ? "No price yet" : picked ? "Add more" : "Add"} onPick={() => pick(h)} />}
                </li>); })}</ul>}
        </>}
    </div>
  );
}
