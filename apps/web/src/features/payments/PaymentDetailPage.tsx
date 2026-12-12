import { useState } from "react";
import { Link, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ConfirmDialog, ErrorState, errorText, Field, Modal, PageHeader, SkeletonRows, useToast } from "../../components/ui.tsx";
import { rs } from "../invoices/shared.tsx";
import { PAY, PayState, usePaymentsRefresh } from "./shared.tsx";
import { EVENT_LABEL, METHOD_LABEL, PaymentDetail, validUpiRef } from "./types.ts";

type Dlg = "cancel" | "verify" | "reject" | "flag" | "request" | "reverse" | "decline" | "reference" | null;

export function PaymentDetailPage() {
  const { id = "" } = useParams(), can = useCan(), toast = useToast(), refresh = usePaymentsRefresh(), me = useAuth(s => s.user)!;
  const [dlg, setDlg] = useState<Dlg>(null);
  const q = useQuery({ queryKey: [PAY, "detail", id], queryFn: () => api(`/payments/${id}`, {}, PaymentDetail), refetchInterval: 30_000 });
  const run = useMutation({
    mutationFn: ({ path, method = "POST", body }: { path: string; method?: string; body?: unknown }) => api(`/payments/${path}`, { method, body: body === undefined ? undefined : JSON.stringify(body) }, PaymentDetail),
    onSuccess: (_d, v) => { toast.success(DONE[v.path.split("/").pop()!] ?? "Done."); setDlg(null); refresh(); }, onError: e => toast.error(errorText(e)),
  });
  if (q.isLoading) return <SkeletonRows />;
  if (q.isError || !q.data) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const p = q.data, pending = p.status === "PENDING", confirmed = p.status === "CONFIRMED";
  const mine = p.collectorId === me.id, submitted = !!p.submittedAt;
  const collector = can("payment:collect") && mine && pending && !submitted;
  const verifier = can("payment:verify") && pending && submitted && !mine;
  const requester = can("payment:reversal:request") && confirmed && !can("payment:reverse") && !p.openReversalId;
  const admin = can("payment:reverse") && confirmed;
  const staff = can("payment:verify"), act = (path: string, body?: unknown, method?: string) => run.mutate({ path: `${id}/${path}`, body, method });
  return (
    <>
      <PageHeader title={<>{p.paymentReference} <PayState stage={p.stage} status={p.status} /></>} subtitle={`${p.shopName} · ${rs(p.amount)} · ${METHOD_LABEL[p.method] ?? p.method}`}
        crumbs={[{ to: "/payments", label: "Payments" }, { label: p.paymentReference }]}
        actions={<>
          {collector && <Button icon="check" loading={run.isPending} onClick={() => act("submit")}>Submit for verification</Button>}
          {collector && <Button variant="danger-outline" onClick={() => setDlg("cancel")}>Withdraw collection</Button>}
          {collector && p.method === "UPI" && <Button variant="secondary" icon="edit" onClick={() => setDlg("reference")}>{p.reference ? "Edit reference" : "Add reference"}</Button>}
          {verifier && <Button icon="check" onClick={() => setDlg("verify")}>Verify</Button>}
          {verifier && <Button variant="secondary" onClick={() => setDlg("flag")}>Send back</Button>}
          {verifier && <Button variant="danger-outline" onClick={() => setDlg("reject")}>Reject</Button>}
          {requester && <Button variant="secondary" icon="undo" onClick={() => setDlg("request")}>Request reversal</Button>}
          {admin && <Button variant="danger" icon="undo" onClick={() => setDlg("reverse")}>Reverse payment</Button>}
        </>} />
      {pending && !submitted && !p.flagReason && <Banner tone="info">Not submitted yet. This collection does not change the customer's balance until the office verifies it.</Banner>}
      {pending && submitted && <Banner tone="info">Waiting for the office to verify. The customer's balance has not changed.</Banner>}
      {pending && p.flagReason && <Banner tone="warn"><b>Sent back by the office:</b> {p.flagReason}</Banner>}
      {p.status === "CANCELLED" && <Banner tone="info"><b>Cancelled before it was submitted.</b> The record is kept for audit; it never changed any balance.</Banner>}
      {p.status === "REJECTED" && <Banner tone="danger"><b>Rejected{p.rejectedByName ? ` by ${p.rejectedByName}` : ""}:</b> {p.reviewNote}</Banner>}
      {p.status === "REVERSED" && <Banner tone="danger"><b>Reversed{p.reversedByName ? ` by ${p.reversedByName}` : ""} on {formatDateTime(p.reversedAt)}.</b> The record is kept; it no longer counts toward any balance.</Banner>}
      {confirmed && p.openReversalId && <Banner tone="warn"><b>Reversal requested:</b> {p.openReversalReason}{admin && <div style={{ marginTop: 8 }}><Button variant="danger-outline" sm onClick={() => setDlg("decline")}>Decline request</Button></div>}</Banner>}
      <div className="x-grid-2" style={{ display: "grid", gap: 16, gridTemplateColumns: "repeat(auto-fit, minmax(300px, 1fr))" }}>
        <Card><CardHead title="Payment" /><dl className="x-dl" style={{ margin: 0, padding: 16, display: "grid", gap: 8 }}>
          <Row k="Amount" v={rs(p.amount)} /><Row k="Method" v={METHOD_LABEL[p.method] ?? p.method} /><Row k="Reference" v={p.reference ?? "—"} /><Row k="Invoice" v={p.invoiceId ? <Link to={`/invoices/${p.invoiceId}`}>{p.invoiceNumber}</Link> : "—"} />
          <Row k="Recorded" v={formatDateTime(p.receivedAt)} />{staff && <Row k="Collected by" v={p.collectorName ?? "—"} />}{staff && p.verifiedAt && <Row k="Verified" v={`${p.verifierName ?? ""} · ${formatDateTime(p.verifiedAt)}`} />}
        </dl></Card>
        <Card><CardHead title="Applied to invoices" sub={p.status === "CONFIRMED" ? undefined : p.status === "REVERSED" ? "Kept for history; no longer counted." : "Nothing is applied until it is verified."} />
          {p.allocations.length === 0 ? <div className="x-card-pad muted">None.</div> : <div className="x-table-wrap"><table className="x-table" aria-label="Allocations"><thead><tr><th>Invoice</th><th className="num">Amount</th></tr></thead><tbody>
            {p.allocations.map(a => <tr key={a.invoiceId}><td><Link to={`/invoices/${a.invoiceId}`}>{a.invoiceNumber}</Link></td><td className="num">{rs(a.amount)}</td></tr>)}</tbody></table></div>}
        </Card>
      </div>
      {p.events && <Card><CardHead title="History" /><ol className="x-timeline" style={{ margin: 0, padding: "8px 16px 16px", listStyle: "none", display: "grid", gap: 10 }}>
        {p.events.map((e, i) => <li key={i}><b>{EVENT_LABEL[e.event] ?? e.event}</b> <span className="muted small">· {e.actorName ?? "System"} · {formatDateTime(e.createdAt)}</span>{e.note && <div className="muted">{e.note}</div>}</li>)}</ol></Card>}
      {dlg === "cancel" && <ConfirmDialog title="Withdraw this collection?" confirmLabel="Withdraw collection" danger busy={run.isPending} onClose={() => setDlg(null)} onConfirm={() => act("cancel")}>
        {rs(p.amount)} for {p.shopName} will be withdrawn and marked cancelled. It was never submitted and never changed the balance. The record stays in your history as cancelled.</ConfirmDialog>}
      {dlg === "verify" && <ConfirmDialog title="Verify this collection?" confirmLabel="Verify and apply" busy={run.isPending} onClose={() => setDlg(null)} onConfirm={() => act("verify")}>
        Confirm that {rs(p.amount)} {p.method === "UPI" ? `(UPI ${p.reference})` : "cash"} was received from {p.shopName}. It will be applied to their oldest unpaid invoices and reduce what they owe.</ConfirmDialog>}
      {dlg === "reject" && <ConfirmDialog title="Reject this collection?" confirmLabel="Reject" danger busy={run.isPending} onClose={() => setDlg(null)} onConfirm={r => act("reject", { reason: r })} reason={{ label: "Reason for rejecting", min: 3 }}>
        The collection is kept on record as rejected and never changes the customer's balance.</ConfirmDialog>}
      {dlg === "flag" && <ConfirmDialog title="Send back to the salesman?" confirmLabel="Send back" busy={run.isPending} onClose={() => setDlg(null)} onConfirm={r => act("flag", { reason: r })} reason={{ label: "What needs fixing", min: 3 }}>
        The salesman can correct the reference and submit it again.</ConfirmDialog>}
      {dlg === "request" && <ConfirmDialog title="Request a reversal?" confirmLabel="Send request" busy={run.isPending} onClose={() => setDlg(null)} onConfirm={r => act("reversal-request", { reason: r })} reason={{ label: "Reason for the reversal", min: 3 }}>
        Only the administrator can reverse a confirmed payment. Your request and reason go to them.</ConfirmDialog>}
      {dlg === "reverse" && <ConfirmDialog title="Reverse this payment?" confirmLabel="Reverse payment" danger busy={run.isPending} onClose={() => setDlg(null)} onConfirm={r => act("reverse", { reason: r })} reason={{ label: "Reason for the reversal", min: 3 }}>
        {rs(p.amount)} is taken out of every balance and the invoices become unpaid again. The payment and its history stay on record.</ConfirmDialog>}
      {dlg === "decline" && p.openReversalId && <ConfirmDialog title="Decline the reversal request?" confirmLabel="Decline" busy={run.isPending} onClose={() => setDlg(null)}
        onConfirm={r => run.mutate({ path: `reversals/${p.openReversalId}/decline`, body: { reason: r } })} reason={{ label: "Reason for declining", min: 3 }}>The payment stays confirmed.</ConfirmDialog>}
      {dlg === "reference" && <ReferenceDialog initial={p.reference ?? ""} busy={run.isPending} onClose={() => setDlg(null)} onSave={r => act("reference", { reference: r }, "PATCH")} />}
    </>
  );
}

const DONE: Record<string, string> = { submit: "Submitted for verification.", cancel: "Collection cancelled.", verify: "Verified. The balance has been updated.", reject: "Collection rejected.", flag: "Sent back to the salesman.", "reversal-request": "Reversal requested.",
  reverse: "Payment reversed.", decline: "Request declined.", reference: "Reference saved." };
const Row = ({ k, v }: { k: string; v: React.ReactNode }) => <div style={{ display: "flex", justifyContent: "space-between", gap: 12 }}><dt className="muted">{k}</dt><dd style={{ margin: 0, textAlign: "right" }}>{v}</dd></div>;

function ReferenceDialog({ initial, busy, onClose, onSave }: { initial: string; busy: boolean; onClose: () => void; onSave: (r: string) => void }) {
  const [ref, setRef] = useState(initial), ok = validUpiRef(ref);
  return (
    <Modal title="UPI transaction reference" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Close</Button><Button loading={busy} disabled={!ok} onClick={() => onSave(ref.trim())}>Save reference</Button></>}>
      <Field label="Transaction reference" value={ref} onChange={e => setRef(e.target.value)} maxLength={40} error={ref && !ok ? "6-40 letters or digits (. _ @ / - allowed)" : undefined} />
    </Modal>
  );
}
