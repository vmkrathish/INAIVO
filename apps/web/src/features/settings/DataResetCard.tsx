import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useNavigate } from "react-router-dom";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ErrorState, errorText, Field, Modal, useToast } from "../../components/ui.tsx";

const Info = z.object({ partial: z.boolean().optional(), counts: z.record(z.unknown()),
  history: z.array(z.object({ at: z.string(), by: z.string().nullish(), reason: z.string().nullish(), parts: z.array(z.string()).nullish() }).passthrough()) });
type Counts = Record<string, unknown>;
const c = (x: Counts, k: string) => String(x[k] ?? 0);

/** What can be reset, each on its own. Products, prices, people, vehicles and settings are never in this list. */
const PARTS: { group: string; code: string; title: string; detail: (x: Counts) => string }[] = [
  { group: "Sales and money", code: "SALES", title: "Orders and bills", detail: x => `${c(x, "orders")} orders, ${c(x, "invoices")} bills, ${c(x, "deliveries")} deliveries, ${c(x, "dispatches")} dispatches. Payments go with them.` },
  { group: "Sales and money", code: "PAYMENTS", title: "Payments only", detail: x => `${c(x, "payments")} payments. Bills stay and become unpaid.` },
  { group: "Stock", code: "GODOWN", title: "Godown stock count", detail: x => `${c(x, "godownPieces")} pieces become zero.` },
  { group: "Stock", code: "VEHICLE", title: "Vehicle stock and loads", detail: x => `${c(x, "vehiclePieces")} pieces in vehicles, ${c(x, "vehicleLoads")} loads.` },
  { group: "Stock", code: "INWARD", title: "Stock inward entries", detail: x => `${c(x, "stockInwards")} entries and purchase orders. Godown count stays.` },
  { group: "Stock", code: "HISTORY", title: "Stock history", detail: x => `${c(x, "stockHistory")} lines. Stock counts stay.` },
  { group: "Other", code: "CLOSINGS", title: "Daily closings", detail: x => `${c(x, "vehicleClosings")} closings.` },
  { group: "Other", code: "NOTIFICATIONS", title: "Notifications", detail: x => `${c(x, "notifications")} notifications.` },
];
const names = (codes?: string[] | null) => PARTS.filter(p => codes?.includes(p.code)).map(p => p.title).join(", ");

/** Administrator only, at the end of Settings. The server checks the password and does the work. */
export function DataResetCard() {
  const q = useQuery({ queryKey: ["data-reset"], queryFn: () => api("/settings/data-reset", {}, Info) });
  const [open, setOpen] = useState(false);
  if (q.isLoading) return null;
  if (q.isError || !q.data) return <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card>;
  const d = q.data;
  return (
    <Card data-testid="data-reset-card">
      <CardHead title="Reset records" sub="Choose what to clear: bills, payments, stock counts, history and more. Products, prices, customers, users and vehicles stay." />
      <div className="x-card-pad" style={{ display: "grid", gap: 10 }}>
        <div><Button variant="danger" disabled={d.partial !== true} onClick={() => setOpen(true)}>Reset records</Button></div>
        {d.history.length > 0 && <><b>Reset history</b>{d.history.map((h, i) => <div key={i} className="small">{formatDateTime(h.at)} · {h.by ?? ""}<div>{names(h.parts)}</div><div>{h.reason}</div></div>)}</>}
      </div>
      {open && <ResetDialog counts={d.counts} onClose={() => setOpen(false)} />}
    </Card>
  );
}

function ResetDialog({ counts, onClose }: { counts: Counts; onClose: () => void }) {
  const toast = useToast(), qc = useQueryClient(), nav = useNavigate();
  const [picked, setPicked] = useState<string[]>([]);   // nothing is chosen until the administrator chooses it
  const [confirming, setConfirming] = useState(false), [understood, setUnderstood] = useState(false), [password, setPassword] = useState(""), [reason, setReason] = useState("");
  const locked = (code: string) => code === "PAYMENTS" && picked.includes("SALES");   // a bill cannot go while its money stays
  const on = (code: string) => picked.includes(code) || locked(code);
  const chosen = PARTS.filter(p => on(p.code));
  const run = useMutation({
    mutationFn: () => api("/settings/data-reset", { method: "POST", body: JSON.stringify({ password, reason: reason.trim(), godownStock: on("GODOWN") ? "ZERO" : "KEEP", parts: chosen.map(p => p.code) }) }, z.unknown()),
    onSuccess: () => { toast.success("The chosen records were reset."); void qc.invalidateQueries(); onClose(); nav("/"); },
    onError: () => setPassword(""),
  });
  const ready = picked.length > 0 && understood && password !== "" && reason.trim().length >= 10;
  const back = () => { if (!confirming) return onClose(); setConfirming(false); setUnderstood(false); setPassword(""); run.reset(); };
  return (
    <Modal title={confirming ? "Confirm reset" : "What to reset?"} onClose={onClose} footer={<>
      <Button variant="secondary" disabled={run.isPending} onClick={back}>{confirming ? "Back" : "Cancel"}</Button>
      <Button variant="danger" loading={run.isPending} disabled={confirming ? !ready : picked.length === 0} onClick={() => (confirming ? run.mutate() : setConfirming(true))}>{confirming ? "Remove records" : "Next"}</Button>
    </>}>
      {!confirming ? <div style={{ display: "grid", gap: 10 }}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}><b>{chosen.length} of {PARTS.length} chosen</b>
          <Button variant="secondary" sm onClick={() => setPicked(picked.length === PARTS.length ? [] : PARTS.map(p => p.code))}>{picked.length === PARTS.length ? "Clear" : "Select all"}</Button></div>
        {["Sales and money", "Stock", "Other"].map(g => <div key={g} style={{ display: "grid", gap: 6 }}><b className="small">{g}</b>
          {PARTS.filter(p => p.group === g).map(p => <label key={p.code} style={{ display: "flex", gap: 10, alignItems: "flex-start" }}>
            <input type="checkbox" aria-label={p.title} checked={on(p.code)} disabled={locked(p.code)} onChange={e => setPicked(x => (e.target.checked ? [...x, p.code] : x.filter(y => y !== p.code)))} />
            <span><b>{p.title}</b><div className="muted small">{locked(p.code) ? "Included with orders and bills." : p.detail(counts)}</div></span></label>)}</div>)}
        <p className="small" style={{ margin: 0 }}>Always stays: products, categories, brands, manufacturers, prices, users, customers, routes, vehicles, agency profile and settings.</p>
      </div> : <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="danger"><b>This removes the chosen records for good. It cannot be undone. Take a backup first.</b></Banner>
        <div>{chosen.map(p => <div key={p.code}><b>• {p.title}</b></div>)}</div>
        {on("GODOWN") && !on("SALES") && <p className="small" style={{ margin: 0 }}>Open orders will have no godown stock until you add stock again.</p>}
        <Field label="Reason" value={reason} maxLength={500} onChange={e => setReason(e.target.value)} help="At least 10 letters. It is saved permanently." />
        <Field label="Your password" type="password" autoComplete="off" value={password} onChange={e => setPassword(e.target.value)} help="The password you sign in with" />
        <label style={{ display: "flex", gap: 8 }}><input type="checkbox" checked={understood} disabled={run.isPending} onChange={e => setUnderstood(e.target.checked)} />I understand these records will be gone</label>
        {run.isError && <Banner tone="danger">{errorText(run.error)}</Banner>}
      </div>}
    </Modal>
  );
}
