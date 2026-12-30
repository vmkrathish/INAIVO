import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { OrderDetail, OrderEditPreview } from "@inaivo/contracts";
import type { z } from "zod";
import { api } from "../../lib/api.ts";
import { Button, Card, CardHead, EmptyState, ErrorState, errorText, Modal, PageHeader, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { ProductCarousel, useCatalogue, type CardHit } from "../invoices/ProductCarousel.tsx";
import { rs } from "../invoices/shared.tsx";
import { ORD, useOrdersRefresh } from "./shared.tsx";
import { QtyFields } from "../../components/QtyFields.tsx";
import { totalFor, stockError } from "../../lib/qty.ts";
import { QuantityCard } from "./QuantityCard.tsx";
import { boxItems, isCaseLine, isPieceLine } from "./editLines.ts";

interface Kept { itemId: string; unit: string; perUnit: number; was: number; price: string | null; qty: string }
/** One product on the order: a Cases box and a Loose pieces box over its case line and its piece line. `others` are lines that are neither (a half or quarter case). */
interface Row { productId: string; name: string; code: string | null; caseLine?: Kept; pieceLine?: Kept; others: Kept[]; cases: string; loose: string }

const digits = (v: string) => v.replace(/\D/g, "").slice(0, 6);
const pieces = (n: number) => `${n} ${n === 1 ? "piece" : "pieces"}`;
const original = (r: Row) => !!(r.caseLine || r.pieceLine || r.others.length);
const before = (r: Row) => (r.caseLine ? r.caseLine.was * r.caseLine.perUnit : 0) + (r.pieceLine?.was ?? 0) + r.others.reduce((t, k) => t + k.was * k.perUnit, 0);
const otherPieces = (r: Row) => r.others.reduce((t, k) => t + Number(k.qty) * k.perUnit, 0);
const asOrdered = (r: Row): Row => ({ ...r, cases: r.caseLine ? String(r.caseLine.was) : "", loose: r.pieceLine ? String(r.pieceLine.was) : "", others: r.others.map(k => ({ ...k, qty: String(k.was) })) });

function rowsOf(o: z.infer<typeof OrderDetail>): Row[] {
  const by = new Map<string, Row>();
  for (const i of o.items) {
    const perUnit = i.orderedQuantity === 0 ? 1 : i.quantityPieces / i.orderedQuantity;
    const k: Kept = { itemId: i.id, unit: i.unitName, perUnit, was: i.orderedQuantity, price: i.unitPrice == null ? null : String(i.unitPrice), qty: String(i.orderedQuantity) };
    const r: Row = by.get(i.productId) ?? { productId: i.productId, name: i.productName, code: i.productCode, others: [], cases: "", loose: "" };
    if (!r.pieceLine && isPieceLine(k.unit, perUnit)) r.pieceLine = k; else if (!r.caseLine && isCaseLine(k.unit, perUnit)) r.caseLine = k; else r.others.push(k);
    by.set(i.productId, r);
  }
  return [...by.values()].map(asOrdered);
}

/** Changes an order that is still waiting for approval. Quantities are entered as cases and loose pieces, exactly as on Create Bill; a line that stays keeps its agreed price.
 *  A product that was not on the order is priced today; extra cases or loose pieces of one that was use its agreed price. The server lists every change and nothing is saved until it is confirmed. */
export function EditOrderPage() {
  const { id = "" } = useParams(), nav = useNavigate(), toast = useToast(), refresh = useOrdersRefresh();
  const q = useQuery({ queryKey: [ORD, "detail", id], queryFn: () => api(`/orders/${id}`, {}, OrderDetail), staleTime: 0, refetchOnWindowFocus: false });
  const catalogue = useCatalogue("order", true);
  const [lines, setLines] = useState<Row[]>([]), [removed, setRemoved] = useState<Row[]>([]), [notes, setNotes] = useState(""), [staffNote, setStaffNote] = useState(""), [rev, setRev] = useState<number | null>(null);
  const [preview, setPreview] = useState<OrderEditPreview | null>(null);
  useEffect(() => {
    const o = q.data;
    if (!o || rev !== null) return;
    setLines(rowsOf(o)); setRemoved([]); setNotes(o.notes ?? ""); setStaffNote(o.staffNote ?? ""); setRev(o.billingRev ?? 0);
  }, [q.data, rev]);

  const hitOf = (productId: string) => catalogue.data?.find(x => x.productId === productId);
  const perOf = (r: Row) => r.caseLine?.perUnit ?? (hitOf(r.productId)?.piecesPerCase || null);
  const totalOf = (r: Row) => (totalFor(r.cases, r.loose, perOf(r)) ?? 0) + otherPieces(r);
  const itemsOf = (r: Row) => [...r.others.map(k => ({ itemId: k.itemId, quantity: Number(k.qty) })),
    ...boxItems({ productId: r.productId, cases: Number(r.cases), loose: Number(r.loose), caseItemId: r.caseLine?.itemId, pieceItemId: r.pieceLine?.itemId, caseUnitId: hitOf(r.productId)?.caseUnitId, pieceUnitId: hitOf(r.productId)?.pieceUnitId })];
  const body = () => JSON.stringify({ items: lines.flatMap(itemsOf), notes: notes.trim() || undefined, staffNote: staffNote.trim() || undefined, expectedRev: rev });
  const review = useMutation({ mutationFn: () => api(`/orders/${id}/edit-preview`, { method: "POST", body: body() }, OrderEditPreview), onSuccess: setPreview, onError: e => { void catalogue.refetch(); toast.error(errorText(e)); } });
  const save = useMutation({ mutationFn: () => api(`/orders/${id}`, { method: "PUT", body: body() }, OrderDetail),
    onSuccess: o => { refresh(); toast.success(`Order ${o.orderNumber} updated.`); nav(`/orders/${o.id}`); }, onError: e => { setPreview(null); void catalogue.refetch(); toast.error(errorText(e)); } });

  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  if (q.data && !q.data.editable) return <Card><EmptyState icon="file" title="This order can no longer be edited" action={<Link className="x-btn" to={`/orders/${id}`}>View order</Link>}>Only an order waiting for approval can be changed.</EmptyState></Card>;
  if (rev === null) return <SkeletonRows onRetry={() => q.refetch()} />;
  const o = q.data!;

  const isSelected = (productId: string) => lines.some(r => r.productId === productId);
  /** Select adds a product once. One that was on the order and was removed comes back as it was, at its agreed price. */
  const select = (h: CardHit): string | null => {
    if (isSelected(h.productId)) return null;
    const back = removed.find(r => r.productId === h.productId);
    if (back) { setRemoved(rs_ => rs_.filter(r => r !== back)); setLines(l => [...l, asOrdered(back)]); }
    else setLines(l => [...l, { productId: h.productId, name: h.name, code: h.productCode, others: [], cases: "", loose: "" }]);
    return null;
  };
  const patch = (productId: string, p: Partial<Row>) => setLines(l => l.map(r => (r.productId === productId ? { ...r, ...p } : r)));
  const remove = (r: Row) => { setLines(l => l.filter(x => x.productId !== r.productId)); if (original(r)) setRemoved(x => [...x, r]); };

  const problemOf = (r: Row): string | null => {
    const per = perOf(r), total = totalOf(r), sellable = hitOf(r.productId)?.sellablePieces;
    if (totalFor(r.cases, r.loose, per) === null) return "Enter whole numbers only.";
    if (total <= 0) return "Enter a quantity, or remove the product.";
    if (r.others.some(k => !(Number(k.qty) > 0))) return "Every line needs a quantity.";
    // only an INCREASE is stopped here; approval checks the whole order against the stock again
    if (sellable !== undefined && total > before(r)) return stockError(r.cases, r.loose, per, sellable - otherPieces(r));
    return null;
  };
  /** The agreed prices of the lines a row keeps. Cases or loose pieces added to a product already on the order use its agreed price. */
  const priceNote = (r: Row) => {
    if (!original(r)) return "New on this order · today's price";
    const agreed = [r.caseLine, r.pieceLine, ...r.others].flatMap(k => k ? [`${k.unit}${k.perUnit > 1 ? ` of ${pieces(k.perUnit)}` : ""}: ${k.price === null ? "price to be confirmed" : `${rs(k.price)} a piece (agreed)`}`] : []);
    return [...agreed, ...(!r.caseLine && Number(r.cases) > 0 ? [addedNote(r, "Cases")] : []), ...(!r.pieceLine && Number(r.loose) > 0 ? [addedNote(r, "Loose pieces")] : [])]
      .map(t => <div key={t}>{t}</div>);
  };
  const addedNote = (r: Row, what: string) => [r.caseLine, r.pieceLine, ...r.others].some(k => k && k.price !== null) ? `${what} are added at the agreed price.` : `${what} are priced at today's price.`;
  const ready = lines.length > 0 && lines.every(r => !problemOf(r));
  const nothing = !!preview && preview.changes.length === 0;

  return (
    <>
      <PageHeader title={`Edit order ${o.orderNumber}`} crumbs={[{ to: "/orders", label: "Orders" }, { to: `/orders/${id}`, label: o.orderNumber }, { label: "Edit" }]}
        subtitle={`${o.shopName} · waiting for approval. Each product keeps the price agreed on this order.`} />
      <Card><CardHead title="Add a product" /><div className="x-card-pad"><ProductCarousel source="order" onSelect={select} isSelected={isSelected} selectOnce /></div></Card>
      <Card>
        <CardHead title="Products on this Order" sub="Enter cases and loose pieces, or remove a product. Agreed prices are kept." />
        {lines.length === 0 ? <div className="x-card-pad"><small className="x-err">An order needs at least one product.</small></div> : (
          <div className="x-qcard-list" role="group" aria-label="Order lines">
            {lines.map(r => {
              const hit = hitOf(r.productId), per = perOf(r), problem = problemOf(r);
              return (
                <QuantityCard key={r.productId} testId="edit-line" name={r.name} code={r.code} imageFileId={hit?.imageFileId} perCase={per} available={hit?.sellablePieces} note={priceNote(r)} total={totalOf(r)}
                  removeLabel={`Remove ${r.name}`} onRemove={() => remove(r)} error={problem ? <small className="x-err" role="alert">{problem}</small> : null}>
                  <QtyFields strict autoApply={false} hideSummary perCase={per} cases={r.cases} loose={r.loose}
                    casesDisabled={!r.caseLine && !hit?.caseUnitId} looseDisabled={!r.pieceLine && !hit?.pieceUnitId} casesLabel="Cases" looseLabel="Loose pieces" casesAria={`Cases of ${r.name}`} looseAria={`Loose pieces of ${r.name}`}
                    onChange={(cases, loose) => patch(r.productId, { cases, loose })} />
                  {r.others.map(k => (
                    <label key={k.itemId} className="x-field"><span className="small muted">Quantity ({k.unit})</span>
                      <input className="x-input" inputMode="numeric" aria-label={`Quantity of ${r.name} in ${k.unit}`} value={k.qty} onChange={e => patch(r.productId, { others: r.others.map(x => (x.itemId === k.itemId ? { ...x, qty: digits(e.target.value) } : x)) })} /></label>))}
                </QuantityCard>);
            })}
          </div>)}
      </Card>
      <Card><CardHead title="Details" /><div className="x-card-pad x-form-grid">
        <div className="full"><TextareaField label="Note or reference" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} help="Saved on the order." /></div>
        <div className="full"><TextareaField label="Internal note (office only)" value={staffNote} maxLength={500} onChange={e => setStaffNote(e.target.value)} help="Optional. The customer never sees this." /></div>
      </div></Card>
      <div className="x-bill-bar">
        <Button variant="secondary" onClick={() => nav(`/orders/${id}`)}>Cancel</Button>
        <Button loading={review.isPending} disabled={!ready} onClick={() => review.mutate()}>Review changes</Button>
      </div>
      {preview && <Modal title="Confirm the changes" onClose={() => setPreview(null)} footer={<><Button variant="secondary" onClick={() => setPreview(null)}>Keep editing</Button><Button icon="check" loading={save.isPending} onClick={() => save.mutate()}>Confirm and save</Button></>}>
        <div style={{ display: "grid", gap: 10 }} data-testid="change-summary">
          {nothing ? <span>No product, quantity or price changes. Only the notes are saved.</span> : <ul className="x-list">{preview.changes.map(c => (
            <li key={`${c.kind}-${c.productName}-${c.unitName}`}><b>{c.productName}</b> ({c.unitName}): {c.kind === "REMOVED" ? `removed (was ${c.quantityBefore}, ${rs(c.lineTotalBefore ?? "0")})`
              : c.kind === "ADDED" ? `added ${c.quantityAfter} at ${c.priceBasis === "AGREED" ? "the agreed price" : "today's price (newly priced)"}, ${rs(c.lineTotalAfter ?? "0")}` : `quantity ${c.quantityBefore} → ${c.quantityAfter}, ${rs(c.lineTotalBefore ?? "0")} → ${rs(c.lineTotalAfter ?? "0")}`}</li>))}</ul>}
          <div>Order total before discount: <b>{rs(preview.subtotalBefore ?? "0")} → {rs(preview.subtotalAfter)}</b></div>
          {preview.notesChanged && <div className="muted small">The note is changed too.</div>}
        </div>
      </Modal>}
    </>
  );
}
