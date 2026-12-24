import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { OrderDetail, OrderEditPreview } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { Banner, Button, Card, CardHead, EmptyState, ErrorState, errorText, Modal, PageHeader, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { ProductCarousel, useCatalogue, type CardHit } from "../invoices/ProductCarousel.tsx";
import { rs } from "../invoices/shared.tsx";
import { ORD, useOrdersRefresh } from "./shared.tsx";

interface Kept { itemId: string; productId: string; name: string; unit: string; perUnit: number; was: number; qty: string; price: string | null; total: string | null }
interface Added { productId: string; name: string; perCase: number; units: { id: string; label: string; pieces: number }[]; unitId: string; qty: string; sellable?: number }

const digits = (v: string) => v.replace(/\D/g, "").slice(0, 6);
const pieces = (n: number) => `${n} ${n === 1 ? "piece" : "pieces"}`;

/** Changes an order that is still waiting for approval, on its ORIGINAL lines: each keeps its unit, pack size and agreed price (nothing is converted or re-priced).
 *  Only a newly added product is priced today. The server lists every change and nothing is saved until it is confirmed. */
export function EditOrderPage() {
  const { id = "" } = useParams(), nav = useNavigate(), toast = useToast(), refresh = useOrdersRefresh();
  const q = useQuery({ queryKey: [ORD, "detail", id], queryFn: () => api(`/orders/${id}`, {}, OrderDetail), staleTime: 0, refetchOnWindowFocus: false });
  const catalogue = useCatalogue("order", true);
  const [kept, setKept] = useState<Kept[]>([]), [added, setAdded] = useState<Added[]>([]), [notes, setNotes] = useState(""), [staffNote, setStaffNote] = useState(""), [rev, setRev] = useState<number | null>(null);
  const [preview, setPreview] = useState<OrderEditPreview | null>(null);
  useEffect(() => {
    const o = q.data;
    if (!o || rev !== null) return;
    setKept(o.items.map(i => ({ itemId: i.id, productId: i.productId, name: i.productName, unit: i.unitName, perUnit: i.quantityPieces / i.orderedQuantity, was: i.orderedQuantity, qty: String(i.orderedQuantity),
      price: i.unitPrice == null ? null : String(i.unitPrice), total: i.lineTotal == null ? null : String(i.lineTotal) })));
    setNotes(o.notes ?? ""); setStaffNote(o.staffNote ?? ""); setRev(o.billingRev ?? 0);
  }, [q.data, rev]);

  const body = () => JSON.stringify({ items: [...kept.map(k => ({ itemId: k.itemId, quantity: Number(k.qty) })), ...added.map(a => ({ productId: a.productId, packagingOptionId: a.unitId, quantity: Number(a.qty) }))],
    notes: notes.trim() || undefined, staffNote: staffNote.trim() || undefined, expectedRev: rev });
  const review = useMutation({ mutationFn: () => api(`/orders/${id}/edit-preview`, { method: "POST", body: body() }, OrderEditPreview), onSuccess: setPreview, onError: e => toast.error(errorText(e)) });
  const save = useMutation({ mutationFn: () => api(`/orders/${id}`, { method: "PUT", body: body() }, OrderDetail),
    onSuccess: o => { refresh(); toast.success(`Order ${o.orderNumber} updated.`); nav(`/orders/${o.id}`); }, onError: e => { setPreview(null); toast.error(errorText(e)); } });

  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  if (q.data && !q.data.editable) return <Card><EmptyState icon="file" title="This order can no longer be edited" action={<Link className="x-btn" to={`/orders/${id}`}>View order</Link>}>Only an order waiting for approval can be changed.</EmptyState></Card>;
  if (rev === null) return <SkeletonRows onRetry={() => q.refetch()} />;
  const o = q.data!;

  const unitsOf = (productId: string) => {
    const h = catalogue.data?.find(x => x.productId === productId);
    if (!h) return [];
    return [...(h.caseUnitId ? [{ id: h.caseUnitId, label: "Case", pieces: h.piecesPerCase }] : []), ...(h.pieceUnitId ? [{ id: h.pieceUnitId, label: "Piece", pieces: 1 }] : [])];
  };
  /** Units of a product that are not on the order yet (a product and unit appear once). */
  const freeUnits = (productId: string) => unitsOf(productId).filter(u => !kept.some(k => k.productId === productId && o.items.find(i => i.id === k.itemId)?.packagingOptionId === u.id));
  const isSelected = (productId: string) => added.some(a => a.productId === productId) || kept.some(k => k.productId === productId);
  /** Ticking a card: one more CASE of the product, on its case line when it has one, never past the godown stock. */
  const select = (h: CardHit): string | null => {
    const per = h.piecesPerCase, sellable = h.sellablePieces;
    const onOrder = kept.filter(k => k.productId === h.productId).reduce((t, x) => t + Number(x.qty) * x.perUnit, 0)
      + added.filter(a => a.productId === h.productId).reduce((t, x) => t + Number(x.qty) * (x.units.find(u => u.id === x.unitId)?.pieces ?? 1), 0);
    if (sellable !== undefined && sellable <= 0) return `${h.name}: nothing is available in the godown.`;
    if (sellable !== undefined && onOrder === 0 && sellable < per) {   // under a case left and none on the order: take what exists, by the piece
      const piece = freeUnits(h.productId).find(u => u.id === h.pieceUnitId);
      if (!piece) return `${h.name}: less than a full case is available.`;
      setAdded(a => [...a, { productId: h.productId, name: h.name, perCase: per, units: freeUnits(h.productId), unitId: piece.id, qty: String(sellable), sellable }]);
      return null;
    }
    if (sellable !== undefined && sellable - onOrder < per) return sellable <= onOrder ? `${h.name}: all the available stock is already on the order.` : `${h.name}: only ${sellable - onOrder} more pieces available, less than a case. Enter loose pieces to add them.`;
    const more = (qty: string) => String((Number(qty) || 0) + 1);
    const fresh = added.find(a => a.productId === h.productId && a.unitId === h.caseUnitId);
    if (fresh) { setAdded(a => a.map(x => (x === fresh ? { ...x, qty: more(x.qty) } : x))); return null; }
    const line = kept.find(k => k.productId === h.productId && o.items.find(i => i.id === k.itemId)?.packagingOptionId === h.caseUnitId);
    if (line) { setKept(ks => ks.map(k => (k.itemId === line.itemId ? { ...k, qty: more(k.qty) } : k))); return null; }
    const units = freeUnits(h.productId), caseUnit = units.find(u => u.id === h.caseUnitId);
    if (!caseUnit) return `${h.name} cannot be ordered by the case at the moment.`;
    setAdded(a => [...a, { productId: h.productId, name: h.name, perCase: per, units, unitId: caseUnit.id, qty: "1", sellable }]);
    return null;
  };

  const problems: string[] = [];
  if (!kept.length && !added.length) problems.push("An order needs at least one product.");
  for (const line of [...kept, ...added]) if (!(Number(line.qty) > 0)) problems.push(`${line.name}: enter a quantity, or remove the line.`);
  for (const productId of new Set([...kept, ...added].map(l => l.productId))) {
    const k = kept.filter(x => x.productId === productId), a = added.filter(x => x.productId === productId);
    const sellable = catalogue.data?.find(x => x.productId === productId)?.sellablePieces;
    const now = k.reduce((t, x) => t + Number(x.qty) * x.perUnit, 0) + a.reduce((t, x) => t + Number(x.qty) * (x.units.find(u => u.id === x.unitId)?.pieces ?? 1), 0);
    const before = k.reduce((t, x) => t + x.was * x.perUnit, 0);
    // only an INCREASE is stopped here; approval checks the whole order against the stock again
    if (sellable !== undefined && now > sellable && (a.length > 0 || now > before)) problems.push(`${(k[0] ?? a[0])!.name}: only ${pieces(sellable)} available in the godown.`);
  }
  const nothing = !!preview && preview.changes.length === 0;

  return (
    <>
      <PageHeader title={`Edit order ${o.orderNumber}`} crumbs={[{ to: "/orders", label: "Orders" }, { to: `/orders/${id}`, label: o.orderNumber }, { label: "Edit" }]}
        subtitle={`${o.shopName} · waiting for approval. Each product keeps the unit and price agreed on this order.`} />
      <Card>
        <CardHead title="Products on this order" sub="Change a quantity or remove a line. Units and prices are not converted." />
        <div className="x-card-pad" role="group" aria-label="Order lines">
          {kept.map(k => (
            <div key={k.itemId} className="x-bill-line" data-testid="edit-line">
              <div className="x-bill-line-head"><div className="info"><b>{k.name}</b>
                <div className="muted small">{k.unit}{k.perUnit > 1 ? ` of ${pieces(k.perUnit)}` : ""} · {k.price === null ? "price to be confirmed" : `${rs(k.price)} a piece (agreed)`}</div></div>
                <Button variant="ghost" sm aria-label={`Remove ${k.name} ${k.unit}`} onClick={() => setKept(l => l.filter(x => x.itemId !== k.itemId))}>Remove</Button></div>
              <label className="x-field"><span className="small muted">Quantity ({k.unit}) · was {k.was}</span>
                <input className="x-input" inputMode="numeric" aria-label={`Quantity of ${k.name} in ${k.unit}`} value={k.qty} onChange={e => { const v = digits(e.target.value); setKept(l => l.map(x => x.itemId === k.itemId ? { ...x, qty: v } : x)); }} /></label>
            </div>))}
          {added.map(a => (
            <div key={a.productId} className="x-bill-line" data-testid="added-line">
              <div className="x-bill-line-head"><div className="info"><b>{a.name}</b><div className="muted small">New on this order · today's price · 1 case = {pieces(a.perCase)}</div></div>
                <Button variant="ghost" sm aria-label={`Remove ${a.name}`} onClick={() => setAdded(l => l.filter(x => x.productId !== a.productId))}>Remove</Button></div>
              <div className="x-form-grid">
                <SelectField label="Unit" value={a.unitId} onChange={e => setAdded(l => l.map(x => x.productId === a.productId ? { ...x, unitId: e.target.value } : x))} options={a.units.map(u => ({ value: u.id, label: u.label }))} />
                <label className="x-field"><span className="small muted">Quantity</span>
                  <input className="x-input" inputMode="numeric" aria-label={`Quantity of ${a.name}`} value={a.qty} onChange={e => { const v = digits(e.target.value); setAdded(l => l.map(x => x.productId === a.productId ? { ...x, qty: v } : x)); }} /></label>
              </div>
            </div>))}
        </div>
      </Card>
      <Card><CardHead title="Add a product" /><div className="x-card-pad"><ProductCarousel source="order" onSelect={select} isSelected={isSelected} /></div></Card>
      <Card><CardHead title="Details" /><div className="x-card-pad x-form-grid">
        <div className="full"><TextareaField label="Note or reference" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} help="Saved on the order." /></div>
        <div className="full"><TextareaField label="Internal note (office only)" value={staffNote} maxLength={500} onChange={e => setStaffNote(e.target.value)} help="Optional. The customer never sees this." /></div>
      </div></Card>
      {problems.length > 0 && <Banner tone="warn"><ul className="x-inv-blockers">{problems.map(p => <li key={p}>{p}</li>)}</ul></Banner>}
      <div className="x-bill-bar">
        <Button variant="secondary" onClick={() => nav(`/orders/${id}`)}>Cancel</Button>
        <Button loading={review.isPending} disabled={problems.length > 0} onClick={() => review.mutate()}>Review changes</Button>
      </div>
      {preview && <Modal title="Confirm the changes" onClose={() => setPreview(null)} footer={<><Button variant="secondary" onClick={() => setPreview(null)}>Keep editing</Button><Button icon="check" loading={save.isPending} onClick={() => save.mutate()}>Confirm and save</Button></>}>
        <div style={{ display: "grid", gap: 10 }} data-testid="change-summary">
          {nothing ? <span>No product, quantity or price changes. Only the notes are saved.</span> : <ul className="x-list">{preview.changes.map(c => (
            <li key={`${c.kind}-${c.productName}-${c.unitName}`}><b>{c.productName}</b> ({c.unitName}): {c.kind === "REMOVED" ? `removed (was ${c.quantityBefore}, ${rs(c.lineTotalBefore ?? "0")})`
              : c.kind === "ADDED" ? `added ${c.quantityAfter} at today's price, ${rs(c.lineTotalAfter ?? "0")}` : `quantity ${c.quantityBefore} → ${c.quantityAfter}, ${rs(c.lineTotalBefore ?? "0")} → ${rs(c.lineTotalAfter ?? "0")}`}</li>))}</ul>}
          <div>Order total before discount: <b>{rs(preview.subtotalBefore ?? "0")} → {rs(preview.subtotalAfter)}</b></div>
          {preview.notesChanged && <div className="muted small">The note is changed too.</div>}
        </div>
      </Modal>}
    </>
  );
}
