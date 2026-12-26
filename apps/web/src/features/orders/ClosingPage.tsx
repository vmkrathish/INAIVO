import { z } from "zod";
import { useState } from "react";
import { Link } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { ClosingDetail, ClosingList, ClosingPreview, ClosingRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, ErrorState, errorText, Field, Modal, PageHeader, Pager, Segmented, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { live, ORD, StateBadge, useOrdersRefresh } from "./shared.tsx";

const LIMIT = 25;
const signed = (n: number) => (n > 0 ? `+${n}` : String(n));

/** Salesman: count the vehicle at the end of the day (blind: expected quantities are never shown). Office and administrator: review. */
export function ClosingPage() {
  const can = useCan(), submit = can("closing:submit"), review = can("closing:review");
  const [tab, setTab] = useState("OPEN"), [offset, setOffset] = useState(0), [open, setOpen] = useState<string | null>(null), [counting, setCounting] = useState(false);
  const status = tab === "OPEN" ? "SUBMITTED" : tab === "ALL" ? undefined : tab;
  const q = useQuery({ queryKey: [ORD, "closings", tab, offset], queryFn: () => api(`/closings?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status ? { status } : {}) })}`, {}, ClosingList), ...live });
  const rows = q.data?.items ?? [];
  return (
    <>
      <PageHeader title={review ? "Vehicle closings" : "Daily closing"} subtitle={review ? "Compare each vehicle's count with the books. A difference becomes an adjustment that an administrator approves; stock never changes here." : "Count what is left on your vehicle at the end of the day."}
        actions={submit ? <Button icon="check" onClick={() => setCounting(true)}>Start today's count</Button> : undefined} />
      <Card>
        <div className="x-toolbar"><Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={review ? [{ value: "OPEN", label: "To review" }, { value: "REVIEWED", label: "Reviewed" }, { value: "REJECTED", label: "Sent back" }, { value: "ALL", label: "All" }] : [{ value: "ALL", label: "All" }, { value: "REJECTED", label: "Sent back" }]} /></div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="warehouse" title="No closings here">Nothing to show.</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Closings"><thead><tr><th>Closing</th><th>Vehicle</th>{review && <th>Salesman</th>}<th className="num">Differences</th><th>Status</th><th /></tr></thead><tbody>
            {rows.map((c: ClosingRow) => <tr key={c.id}><td className="lead">{c.closingNumber}<div className="muted small">{formatDate(c.closingDate)}</div></td><td data-label="Vehicle">{c.vehicleName}<div className="muted small">{c.registrationNumber}</div></td>{review && <td data-label="Salesman">{c.salesmanName}</td>}
              <td className="num" data-label="Differences">{review ? (c.varianceLines === 0 ? "None" : `${c.varianceLines} lines · ${signed(c.variancePieces)} pcs`) : "—"}</td><td data-label="Status"><StateBadge status={c.stage} /></td>
              <td className="num"><Button sm variant="secondary" onClick={() => setOpen(c.id)}>{review && c.status === "SUBMITTED" ? "Review" : "View"}</Button></td></tr>)}
          </tbody></table></div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
      {open && <ClosingDialog id={open} onClose={() => setOpen(null)} />}
      {counting && <CountDialog onClose={() => setCounting(false)} />}
    </>
  );
}

function ClosingDialog({ id, onClose }: { id: string; onClose: () => void }) {
  const can = useCan(), review = can("closing:review"), toast = useToast(), refresh = useOrdersRefresh();
  const q = useQuery({ queryKey: [ORD, "closing", id], queryFn: () => api(`/closings/${id}`, {}, ClosingDetail), ...live });
  const [sendBack, setSendBack] = useState(false);
  const decide = useMutation({
    mutationFn: (v: { approve: boolean; note?: string }) => api(`/closings/${id}/review`, { method: "POST", body: JSON.stringify(v) }, ClosingDetail),
    onSuccess: (r, v) => { refresh(); toast.success(v.approve ? (r.varianceLines ? "Reviewed. Adjustments were sent for administrator approval." : "Reviewed. No differences.") : "Sent back for a recount."); onClose(); },
    onError: e => { refresh(); toast.error(errorText(e)); setSendBack(false); },
  });
  const c = q.data;
  return (
    <Modal title={c ? `Closing ${c.closingNumber}` : "Closing"} onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Close</Button>
      {review && c?.status === "SUBMITTED" && <><Button variant="danger-outline" onClick={() => setSendBack(true)}>Send back</Button><Button loading={decide.isPending} onClick={() => decide.mutate({ approve: true })}>Accept count</Button></>}</>}>
      {q.isLoading ? <SkeletonRows /> : q.isError || !c ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <div style={{ display: "grid", gap: 12 }}>
          <div><StateBadge status={c.stage} /> <span className="muted small">{c.vehicleName} · {c.salesmanName} · {formatDateTime(c.submittedAt)}</span></div>
          {c.reviewNote && <Banner tone="info">Note: {c.reviewNote}</Banner>}
          {review ? <div className="x-table-wrap"><table className="x-table cards" aria-label="Closing lines"><thead><tr><th>Product</th><th className="num">Books say</th><th className="num">Counted</th><th className="num">Difference</th><th>Adjustment</th></tr></thead><tbody>
            {c.items.map(i => <tr key={i.id}><td className="lead">{i.productName}<div className="muted small">{i.productCode}</div></td><td className="num" data-label="Books say">{i.expectedPieces}</td><td className="num" data-label="Counted">{i.actualPieces}</td>
              <td className="num strong" data-label="Difference">{i.variancePieces === 0 ? "0" : <Badge tone="danger">{signed(i.variancePieces)}</Badge>}</td><td data-label="Adjustment">{i.adjustmentNumber ? <Link to="/inventory/adjustments">{i.adjustmentNumber}</Link> : "—"}{i.adjustmentStatus && <div className="muted small">{i.adjustmentStatus.toLowerCase()}</div>}</td></tr>)}
          </tbody></table></div> : <div className="muted">Your count was submitted. {c.stage === "SENT_BACK" ? "The office asked for a recount." : c.stage === "CLOSED" ? "The office has accepted it." : "The office will review it."}</div>}
        </div>)}
      {sendBack && <ConfirmDialog title="Send back for a recount?" confirmLabel="Send back" danger busy={decide.isPending} reason={{ label: "Reason", min: 3 }} onClose={() => setSendBack(false)} onConfirm={n => decide.mutate({ approve: false, note: n })}><span>The salesman will be asked to count again.</span></ConfirmDialog>}
    </Modal>
  );
}

function CountDialog({ onClose }: { onClose: () => void }) {
  const toast = useToast(), refresh = useOrdersRefresh();
  const [vehicleId, setVehicleId] = useState("");
  const pv = useQuery({ queryKey: [ORD, "closing-preview", vehicleId], queryFn: () => api(`/closings/preview${vehicleId ? `?vehicleId=${vehicleId}` : ""}`, {}, ClosingPreview) });
  const mine = useQuery({ queryKey: [ORD, "my-vehicles"], queryFn: () => api("/inventory/my-vehicles", {}, z.array(z.object({ id: z.string(), vehicleName: z.string() }))), retry: false });
  const [qty, setQty] = useState<Record<string, string>>({}), [notes, setNotes] = useState(""), [err, setErr] = useState("");
  const save = useMutation({
    mutationFn: (lines: { productId: string; actualPieces: number }[]) => api("/closings", { method: "POST", body: JSON.stringify({ vehicleId: pv.data?.vehicle?.id, notes: notes.trim() || undefined, lines }) }, ClosingDetail),
    onSuccess: r => { refresh(); toast.success(`Closing ${r.closingNumber} submitted`); onClose(); }, onError: e => { refresh(); setErr(errorText(e)); },
  });
  const products = pv.data?.products ?? [];
  const submit = () => {
    setErr("");
    if (products.some(p => (qty[p.productId] ?? "") === "")) return setErr("Enter a count for every product. Enter 0 if none are left.");
    save.mutate(products.map(p => ({ productId: p.productId, actualPieces: Number(qty[p.productId]) })));
  };
  return (
    <Modal title="Count your vehicle" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={!pv.data?.vehicle || !!pv.data?.today} onClick={submit}>Submit count</Button></>}>
      {pv.isLoading ? <SkeletonRows /> : pv.isError ? <ErrorState error={pv.error} onRetry={() => pv.refetch()} /> : !pv.data?.vehicle ? <Banner tone="warn">No vehicle is assigned to you.</Banner> : pv.data.today ? (
        <Banner tone="info">Today's closing ({pv.data.today.closingNumber}) is already {pv.data.today.status.toLowerCase()}.</Banner>
      ) : (
        <div style={{ display: "grid", gap: 12 }}>
          {(mine.data?.length ?? 0) > 1 && <Segmented value={pv.data?.vehicle?.id ?? ""} onChange={id => { setVehicleId(id); setQty({}); setErr(""); }} options={mine.data!.map(v => ({ value: v.id, label: v.vehicleName }))} />}
          <Banner tone="info">Count the pieces physically on {pv.data.vehicle.vehicleName}. The office compares your count with the books.</Banner>
          {products.map(p => <Field key={p.productId} label={`${p.productName} (pieces)`} inputMode="numeric" value={qty[p.productId] ?? ""} onChange={e => setQty(s => ({ ...s, [p.productId]: e.target.value.replace(/\D/g, "").slice(0, 7) }))} />)}
          <TextareaField label="Note (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
          {err && <small className="x-err" role="alert">{err}</small>}
        </div>)}
    </Modal>
  );
}
