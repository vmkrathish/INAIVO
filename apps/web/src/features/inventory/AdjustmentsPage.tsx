import { mixedText } from "../../lib/qty.ts";
import { useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { Adjustment, AdjustmentList, Location, ProductStock } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, ConfirmDialog, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, Pager, Segmented, SelectField, SkeletonRows, StatusBadge, TextareaField, useToast } from "../../components/ui.tsx";
import { INV, live, pieces, Qty, useApprovedProducts, useInventoryRefresh } from "./shared.tsx";
import { QtyFields } from "../../components/QtyFields.tsx";
import { locationLabel } from "../../lib/locationName.ts";

const LIMIT = 25;
const KIND: Record<string, string> = { DAMAGE: "Damaged stock", SHORTAGE: "Shortage", CORRECTION_ADD: "Correction: add stock", CORRECTION_REMOVE: "Correction: remove stock" };

export function AdjustmentsPage() {
  const can = useCan(), write = can("inventory:write"), approve = can("inventory:approve"), toast = useToast(), refresh = useInventoryRefresh();
  const [tab, setTab] = useState<"PENDING" | "APPROVED" | "REJECTED" | "ALL">("PENDING"), [offset, setOffset] = useState(0), [creating, setCreating] = useState(false), [reject, setReject] = useState<Adjustment | null>(null);
  const q = useQuery({ queryKey: [INV, "adjustments", tab, offset], queryFn: () => api(`/inventory/adjustments?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(tab !== "ALL" ? { status: tab } : {}) })}`, {}, AdjustmentList), ...live });
  const decide = useMutation({
    mutationFn: (v: { id: string; approve: boolean; note?: string }) => api(`/inventory/adjustments/${v.id}/decision`, { method: "POST", body: JSON.stringify({ approve: v.approve, note: v.note }) }, Adjustment),
    onSuccess: (r, v) => { refresh(); setReject(null); toast.success(v.approve ? `${r.adjustmentNumber} approved. Stock updated.` : `${r.adjustmentNumber} rejected.`); },
    onError: e => { refresh(); toast.error(errorText(e)); },
  });
  const rows = q.data?.items ?? [];
  return (
    <>
      <PageHeader title="Damage, Shortage & Adjustments" subtitle="Stock is never edited directly. A damage, shortage or correction is requested here and changes stock only after an administrator approves it."
        actions={write ? <Button icon="plus" onClick={() => setCreating(true)}>New request</Button> : undefined} />
      <Card>
        <div className="x-toolbar"><Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={[{ value: "PENDING", label: "Waiting" }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }, { value: "ALL", label: "All" }]} /></div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="alert" title="No requests here">{tab === "PENDING" ? "Nothing is waiting for approval." : "Nothing to show."}</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Adjustments"><thead><tr><th>Reference</th><th>Type</th><th>Product</th><th>Location</th><th className="num">Quantity</th><th>Reason</th><th>Requested by</th><th>Status</th>{approve && <th />}</tr></thead><tbody>
            {rows.map(a => <tr key={a.id}><td className="lead">{a.adjustmentNumber}<div className="muted small">{formatDateTime(a.requestedAt)}</div></td><td data-label="Type">{KIND[a.kind]}</td><td data-label="Product">{a.productName}<div className="muted small">{a.productCode}</div></td><td data-label="Location">{locationLabel(a.location)}</td>
              <td className="num strong" data-label="Quantity">{mixedText(a.cases, a.loosePieces, a.quantityPieces)}</td><td data-label="Reason" style={{ maxWidth: 260 }}>{a.reason}{a.reviewNote && <div className="muted small">Decision: {a.reviewNote}</div>}</td><td data-label="Requested by">{a.requestedByName}</td><td data-label="Status"><StatusBadge status={a.status} /></td>
              {approve && <td className="num">{a.status === "PENDING" && <span style={{ display: "inline-flex", gap: 6 }}><Button sm variant="danger-outline" onClick={() => setReject(a)}>Reject</Button><Button sm loading={decide.isPending && decide.variables?.id === a.id} onClick={() => decide.mutate({ id: a.id, approve: true })}>Approve</Button></span>}</td>}</tr>)}
          </tbody></table></div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
      {creating && <NewAdjustment onClose={() => setCreating(false)} />}
      {reject && <ConfirmDialog title="Reject this request?" confirmLabel="Reject" danger busy={decide.isPending} reason={{ label: "Reason", min: 3 }} onClose={() => setReject(null)} onConfirm={n => decide.mutate({ id: reject.id, approve: false, note: n })}><span>{reject.adjustmentNumber}: stock will not change.</span></ConfirmDialog>}
    </>
  );
}

function NewAdjustment({ onClose }: { onClose: () => void }) {
  const toast = useToast(), refresh = useInventoryRefresh(), products = useApprovedProducts();
  const locs = useQuery({ queryKey: [INV, "locations"], queryFn: () => api("/inventory/locations", {}, z.array(Location)), staleTime: 60_000 });
  const [loc, setLoc] = useState(""), [product, setProduct] = useState(""), [kind, setKind] = useState("DAMAGE"), [cases, setCases] = useState(""), [loose, setLoose] = useState(""), [reason, setReason] = useState(""), [err, setErr] = useState("");
  const p = (products.data ?? []).find(x => x.id === product), total = Number(cases || 0) * (p?.piecesPerCase ?? 0) + Number(loose || 0);
  // Taking stock out (damage, shortage, correction: remove) cannot exceed what is physically at that location; adding stock has no limit.
  const removes = kind !== "CORRECTION_ADD";
  const held = useQuery({ queryKey: [INV, "stock", "product", product], enabled: !!product && !!loc && removes, queryFn: () => api(`/inventory/stock/${product}`, {}, ProductStock), ...live });
  const atLoc = !removes || !product || !loc ? undefined : held.data ? ([...held.data.godown, ...held.data.vehicles].find(r => r.locationId === loc)?.availablePieces ?? 0) : held.isError ? 0 : undefined;
  const save = useMutation({
    mutationFn: (body: unknown) => api("/inventory/adjustments", { method: "POST", body: JSON.stringify(body) }, Adjustment),
    onSuccess: r => { refresh(); toast.success(`${r.adjustmentNumber} sent for administrator approval`); onClose(); }, onError: e => setErr(errorText(e)),
  });
  const submit = () => {
    setErr("");
    if (!loc) return setErr("Choose where the stock is.");
    if (!p) return setErr("Choose a product.");
    if (Number(cases || 0) > 0 && !p.piecesPerCase) return setErr("This product has no case size: enter loose pieces only.");
    if (!(total > 0)) return setErr("Enter a quantity greater than zero.");
    if (reason.trim().length < 3) return setErr("Give a reason (at least 3 characters).");
    save.mutate({ locationId: loc, productId: product, kind, cases: Number(cases || 0), loose: Number(loose || 0), reason: reason.trim() });
  };
  return (
    <Modal title="New damage / shortage / adjustment" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} onClick={submit}>Submit for approval</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">Nothing changes until an administrator approves this request.</Banner>
        <SelectField label="What happened" value={kind} onChange={e => setKind(e.target.value)} options={Object.entries(KIND).map(([value, label]) => ({ value, label }))} />
        <SelectField label="Where is the stock" required value={loc} onChange={e => setLoc(e.target.value)} placeholder="Choose godown or vehicle" options={(locs.data ?? []).filter(l => l.active).map(l => ({ value: l.id, label: locationLabel(l.name) }))} />
        <SelectField label="Product" required value={product} onChange={e => setProduct(e.target.value)} placeholder="Choose a product" options={(products.data ?? []).map(x => ({ value: x.id, label: `${x.name} (${x.productCode})` }))} />
        <QtyFields perCase={p?.piecesPerCase} cases={cases} loose={loose} disabled={!p} available={atLoc} where="at this location" onChange={(c, l) => { setCases(c); setLoose(l); }} hideSummary />
        {p && total > 0 && <span className="muted small">Total: <b>{pieces(total)}</b> (<Qty cases={Number(cases || 0)} loose={Number(loose || 0)} perCase={p.piecesPerCase} />)</span>}
        <TextareaField label="Reason" value={reason} maxLength={500} onChange={e => setReason(e.target.value)} help="Shown to the administrator and kept in the record." />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}
