import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { PriceHistory, Product } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { caseMrpText, formatDate, money, toPaise } from "../../lib/format.ts";
import { Badge, Banner, Button, errorText, ErrorState, Field, Modal, SkeletonRows, StatusBadge, useToast } from "../../components/ui.tsx";

type P = z.infer<typeof Product>;

/** Propose a new MRP and retailer case price. Case MRP is calculated live (exact paise arithmetic) and the server re-checks everything. */
export function PriceModal({ product, onClose }: { product: P; onClose: () => void }) {
  const can = useCan(), qc = useQueryClient(), toast = useToast(), cost = can("product:approve");
  const [mrp, setMrp] = useState(product.pieceMrp ?? ""), [retail, setRetail] = useState(product.retailerCasePrice ?? ""), [dist, setDist] = useState(product.distributorCasePrice ?? ""), [now, setNow] = useState(false);
  const ppc = product.piecesPerCase;
  const caseMrp = caseMrpText(mrp, ppc ?? undefined), mrpOk = toPaise(mrp) !== null, retailBlank = retail.trim() === "", retailOk = retailBlank || toPaise(retail) !== null, distOk = dist.trim() === "" || toPaise(dist) !== null;
  const tooHigh = caseMrp !== null && !retailBlank && retailOk && toPaise(retail)! > toPaise(caseMrp)!;
  const mut = useMutation({
    mutationFn: () => api(`/products/${product.id}/prices`, { method: "POST", body: JSON.stringify({ pieceMrp: mrp, retailerCasePrice: retailBlank ? null : retail, distributorCasePrice: !cost || dist.trim() === "" ? null : dist, approveNow: now && !retailBlank }) }, z.array(PriceHistory)),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["products"] }); qc.invalidateQueries({ queryKey: ["product", product.id] }); qc.invalidateQueries({ queryKey: ["prices", product.id] }); qc.invalidateQueries({ queryKey: ["approvals"] }); qc.invalidateQueries({ queryKey: ["dashboard"] });
      toast.success(now ? "Price approved and now in effect." : "Price submitted for approval."); onClose(); },
  });
  return (
    <Modal title={`Price for ${product.name}`} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={mut.isPending} disabled={!mrpOk || !retailOk || !distOk || tooHigh || !ppc} onClick={() => mut.mutate()}>{now ? "Save and approve" : "Submit for approval"}</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        {!ppc && <Banner tone="danger">Set the pieces per case before pricing this product.</Banner>}
        {product.pendingPrice && <Banner tone="warn">A price change is already waiting for approval. Decide it first.</Banner>}
        <div className="x-form-grid">
          <Field label="Individual piece MRP" prefix="₹" inputMode="decimal" value={mrp} onChange={e => setMrp(e.target.value)} error={mrp && !mrpOk ? "Enter an amount such as 40 or 40.50" : undefined} />
          <Field label="Retailer selling price per case (optional)" prefix="₹" inputMode="decimal" value={retail} onChange={e => setRetail(e.target.value)} help="Leave empty to enter it later: a price cannot be approved without it." error={retail && !retailOk ? "Enter an amount such as 350" : tooHigh ? "This cannot be higher than the case MRP" : undefined} />
          {cost && <Field label="Distributor purchase cost per case (optional)" prefix="₹" inputMode="decimal" value={dist} onChange={e => setDist(e.target.value)} help="What the agency pays its supplier. Internal: only administrators see it; never a selling price." error={dist && !distOk ? "Enter an amount such as 300" : undefined} />}
        </div>
        <dl className="x-dl" style={{ background: "var(--surface-2)", padding: 14, borderRadius: 10 }}><dt>Pieces per case</dt><dd>{ppc ?? "—"}</dd><dt>Total case MRP</dt><dd>{caseMrp ? money(caseMrp) : "—"} <span className="muted small">= piece MRP × pieces per case</span></dd></dl>
        {can("product:approve") && !retailBlank && <label className="x-check"><input type="checkbox" checked={now} onChange={e => setNow(e.target.checked)} /><span>Approve immediately <span className="muted small">(you are the administrator)</span></span></label>}
        {mut.error && <Banner tone="danger">{errorText(mut.error)}</Banner>}
      </div>
    </Modal>
  );
}

export function PriceHistoryModal({ product, onClose }: { product: P; onClose: () => void }) {
  const cost = useCan()("product:approve");
  const q = useQuery({ queryKey: ["prices", product.id], queryFn: () => api(`/products/${product.id}/prices`, {}, z.array(PriceHistory)) });
  return (
    <Modal title={`Price history · ${product.name}`} onClose={onClose} wide footer={<Button variant="secondary" onClick={onClose}>Close</Button>}>
      {q.isLoading ? <SkeletonRows rows={3} onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Proposed</th><th className="num">Piece MRP</th><th className="num">Case MRP</th><th className="num">Retailer / case</th>{cost && <th className="num">Distributor cost / case</th>}<th>Status</th><th>By</th></tr></thead><tbody>
          {q.data!.map(h => <tr key={h.id}>
            <td className="lead">{formatDate(h.createdAt)}<div className="muted small">{h.approvalStatus === "APPROVED" ? `In effect ${formatDate(h.effectiveFrom)}${h.effectiveTo ? ` to ${formatDate(h.effectiveTo)}` : " onwards"}` : h.rejectionReason ? `Reason: ${h.rejectionReason}` : "Waiting for approval"}</div></td>
            <td className="num" data-label="Piece MRP">{h.pieceMrp ? money(h.pieceMrp) : "—"}</td><td className="num" data-label="Case MRP">{h.caseMrp ? money(h.caseMrp) : "—"}{h.piecesPerCase && <div className="muted small">{h.piecesPerCase} pcs/case</div>}</td>
            <td className="num strong" data-label="Retailer / case">{h.retailerCasePrice ? money(h.retailerCasePrice) : <Badge tone="warn">Price not yet approved</Badge>}</td>{cost && <td className="num" data-label="Distributor cost / case">{h.distributorCasePrice ? money(h.distributorCasePrice) : "—"}</td>}<td data-label="Status"><StatusBadge status={h.approvalStatus} /></td>
            <td data-label="By" className="small">{h.createdByName ?? "—"}{h.approvedByName && <div className="muted">approved: {h.approvedByName}</div>}</td></tr>)}
        </tbody></table></div>)}
    </Modal>
  );
}

/** Administrator: enter the retailer selling price on a price that is still waiting for approval (an imported price starts without one). */
export function RetailerPriceModal({ priceId, productId, productName, caseMrp, onClose }: { priceId: string; productId: string; productName: string; caseMrp: string | null; onClose: () => void }) {
  const qc = useQueryClient(), toast = useToast();
  const [retail, setRetail] = useState("");
  const ok = toPaise(retail) !== null, tooHigh = ok && caseMrp !== null && toPaise(retail)! > toPaise(caseMrp)!;
  const mut = useMutation({
    mutationFn: () => api(`/prices/${priceId}/retailer-price`, { method: "PUT", body: JSON.stringify({ retailerCasePrice: retail }) }, z.array(PriceHistory)),
    onSuccess: () => { for (const k of ["products", "product", "prices", "approvals", "dashboard"]) qc.invalidateQueries({ queryKey: [k] }); toast.success("Retailer price saved. You can now approve the price."); onClose(); },
  });
  return (
    <Modal title={`Retailer price for ${productName}`} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={mut.isPending} disabled={!ok || tooHigh} onClick={() => mut.mutate()}>Save retailer price</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        <Field label="Retailer selling price per case" prefix="₹" inputMode="decimal" autoFocus value={retail} onChange={e => setRetail(e.target.value)}
          help={caseMrp ? `Cannot be higher than the case MRP (${money(caseMrp)}).` : undefined} error={retail && !ok ? "Enter an amount such as 350" : tooHigh ? "This cannot be higher than the case MRP" : undefined} />
        <div className="muted small">This is the price retailers pay. It is entered separately from the purchase cost, which is never used as a selling price.</div>
        {mut.error && <Banner tone="danger">{errorText(mut.error)}</Banner>}
      </div>
    </Modal>
  );
}
