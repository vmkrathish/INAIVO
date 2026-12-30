import { describe } from "../../lib/qty.ts";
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

/** The one sentence a person needs about a closing. */
function result(status: string, wrong: number): [string, "success" | "warn" | "danger"] {
  if (status === "REJECTED") return ["Sent back to count again", "danger"];
  if (wrong === 0) return ["All stock matches", "success"];
  return [wrong === 1 ? "1 product does not match" : `${wrong} products do not match`, "warn"];
}

/** Salesman: count the vehicle at the end of the day (blind: expected quantities are never shown). Office and administrator: review. */
export function ClosingPage() {
  const can = useCan(), submit = can("closing:submit"), review = can("closing:review");
  const [tab, setTab] = useState("ALL"), [offset, setOffset] = useState(0), [open, setOpen] = useState<string | null>(null), [counting, setCounting] = useState(false);
  const status = tab === "OPEN" ? "SUBMITTED" : tab === "ALL" ? undefined : tab;
  const q = useQuery({ queryKey: [ORD, "closings", tab, offset], queryFn: () => api(`/closings?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status ? { status } : {}) })}`, {}, ClosingList), ...live });
  const rows = q.data?.items ?? [];
  return (
    <>
      <PageHeader title={review ? "End of day stock check" : "Daily closing"} subtitle={review ? "See what each salesman counted in the vehicle. Open a card to check it." : "At the end of the day, count what is left in your vehicle."}
        actions={submit ? <Button icon="check" onClick={() => setCounting(true)}>Count my vehicle</Button> : undefined} />
      <Card>
        <div className="x-toolbar"><Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={review ? [{ value: "ALL", label: "All" }, { value: "OPEN", label: "To check" }, { value: "REVIEWED", label: "Accepted" }, { value: "REJECTED", label: "Sent back" }] : [{ value: "ALL", label: "All" }, { value: "REJECTED", label: "Sent back" }]} /></div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="warehouse" title="Nothing here">Nothing to show.</EmptyState> : (
          <div className="x-card-pad" style={{ display: "grid", gap: 10 }}>{rows.map((c: ClosingRow) => { const [text, tone] = result(c.status, c.varianceLines); return (
            <div key={c.id} className="x-shop-card" data-testid="closing-card">
              <div className="head"><div className="name">{c.vehicleName}</div><StateBadge status={c.stage} /></div>
              <div className="muted small">{review ? `${c.salesmanName} · ` : ""}{formatDate(c.closingDate)}<div>{c.registrationNumber} · {c.closingNumber}</div></div>
              {review && <Banner tone={tone}><b>{text}</b></Banner>}
              <div><Button sm variant={review && c.status === "SUBMITTED" ? "primary" : "secondary"} onClick={() => setOpen(c.id)}>{review && c.status === "SUBMITTED" ? "Check" : "View"}</Button></div>
            </div>); })}</div>)}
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
      {review && c?.status === "SUBMITTED" && <><Button variant="danger-outline" onClick={() => setSendBack(true)}>Ask to count again</Button><Button loading={decide.isPending} onClick={() => decide.mutate({ approve: true })}>Accept count</Button></>}</>}>
      {q.isLoading ? <SkeletonRows /> : q.isError || !c ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <div style={{ display: "grid", gap: 12 }}>
          <div><StateBadge status={c.stage} /> <span className="muted small">{c.vehicleName} · {c.salesmanName} · {formatDateTime(c.submittedAt)}</span></div>
          {review ? <>
            {(() => { const [text, tone] = result(c.status, c.items.filter(i => i.variancePieces !== 0).length); return <Banner tone={tone}><b>{text}</b></Banner>; })()}
            {c.reviewNote && <div>Note: {c.reviewNote}</div>}
            {[...c.items.filter(i => i.variancePieces !== 0), ...c.items.filter(i => i.variancePieces === 0)].map(i => (
              <div key={i.id} className="x-shop-card" data-testid="closing-line">
                <div className="name"><b>{i.productName}</b> <span className="muted small">{i.productCode}</span></div>
                <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr 1.4fr", gap: 8, textAlign: "center", alignItems: "center" }}>
                  <div><b>{describe(i.expectedPieces, i.casePieces)}</b><div className="muted small">Should be</div></div>
                  <div><b>{describe(i.actualPieces, i.casePieces)}</b><div className="muted small">Counted</div></div>
                  <div><Badge tone={i.variancePieces === 0 ? "success" : i.variancePieces > 0 ? "warn" : "danger"}>{i.variancePieces === 0 ? "Correct" : i.variancePieces > 0 ? `${describe(i.variancePieces, i.casePieces)} extra` : `${describe(-i.variancePieces, i.casePieces)} missing`}</Badge></div>
                </div>
                {i.adjustmentNumber && <div className="muted small">Correction <Link to="/inventory/adjustments">{i.adjustmentNumber}</Link></div>}
              </div>))}
          </> : <Banner tone="success"><b>Your count was sent</b><div>{c.stage === "SENT_BACK" ? "The office asked you to count again." : c.stage === "CLOSED" ? "The office has accepted it." : "The office will check it."}</div></Banner>}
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
    <Modal title="Count your vehicle" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={!pv.data?.vehicle || !!pv.data?.today} onClick={submit}>Send count ({products.filter(p => (qty[p.productId] ?? "") !== "").length} of {products.length} filled)</Button></>}>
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
