import { useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { InvoiceDetail, InvoiceShare, PAYMENT_METHODS } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ConfirmDialog, ErrorState, errorText, Field, Modal, PageHeader, SelectField, SkeletonRows, useToast } from "../../components/ui.tsx";
import { fetchPdf, fileName, INV, InvoiceBadge, live, printPdfBlob, rs, saveBlob, useInvoicesRefresh } from "./shared.tsx";
import { FitSheet, InvoiceSheet } from "./InvoiceSheet.tsx";
import { newKey } from "../orders/shared.tsx";
import { useOrderFlow } from "../orders/PreparationPanel.tsx";
import { CollectionDialog } from "../payments/shared.tsx";
import { validUpiRef } from "../payments/types.ts";
import { PAYMENTS_PAUSED } from "../../lib/features.ts";
import { PdfPreviewDialog } from "./PdfPreviewDialog.tsx";

const METHOD_LABEL: Record<string, string> = { RETURN_CREDIT: "Return credit", CASH: "Cash", UPI: "UPI", BANK_TRANSFER: "Bank transfer", OTHER: "Other" };

export function InvoiceDetailPage() {
  const [preview, setPreview] = useState<Blob | null>(null);
  const { id = "" } = useParams(), nav = useNavigate(), can = useCan(), toast = useToast(), refresh = useInvoicesRefresh();
  const flow = useOrderFlow(), manage = can("invoice:manage"), cancelAny = can("invoice:cancel"), shareOk = can("invoice:share");
  const [dlg, setDlg] = useState<"cancel" | "pay" | "collect" | "share" | null>(null), [busy, setBusy] = useState<"pdf" | "download" | "print" | null>(null);
  const q = useQuery({ queryKey: [INV, "detail", id], queryFn: () => api(`/invoices/${id}`, {}, InvoiceDetail), ...live });
  const post = (path: string, body?: unknown) => api(`/invoices/${id}/${path}`, { method: "POST", ...(body ? { body: JSON.stringify(body) } : {}) }, InvoiceDetail);
  const issue = useMutation({ mutationFn: () => post("issue"), onSuccess: d => { refresh(); toast.success(`Invoice ${d.invoiceNumber} issued.`); }, onError: e => { refresh(); toast.error(errorText(e)); } });
  const cancel = useMutation({ mutationFn: (reason?: string) => post("cancel", { reason }), onSuccess: () => { setDlg(null); refresh(); toast.success("Invoice cancelled."); }, onError: e => { setDlg(null); refresh(); toast.error(errorText(e)); } });
  const reissue = useMutation({ mutationFn: () => api(`/invoices/${id}/reissue`, { method: "POST", headers: { "Idempotency-Key": newKey() } }, InvoiceDetail), onSuccess: d => { refresh(); toast.success("A new draft was created from the cancelled invoice."); nav(`/invoices/${d.id}/edit`); }, onError: e => toast.error(errorText(e)) });
  if (q.isLoading) return <SkeletonRows onRetry={() => q.refetch()} />;
  if (q.isError || !q.data) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const inv = q.data, st = inv.displayStatus, draft = inv.status === "DRAFT", cancelled = st === "CANCELLED", live_ = !draft && !cancelled;
  const blockers = inv.blockers ?? [];
  const canCancel = manage && (draft || (live_ && cancelAny));

  const print = async () => {
    setBusy("print");
    try { await printPdfBlob(await fetchPdf(id, false)); } catch (e) { toast.error(errorText(e)); } finally { setBusy(null); }
  };
  const pdf = async (mode: "view" | "download") => {
    setBusy(mode === "view" ? "pdf" : "download");
    try {
      const blob = await fetchPdf(id, mode === "download");
      if (mode === "download") saveBlob(blob, fileName(inv.invoiceNumber));
      else setPreview(blob);
    } catch (e) { toast.error(errorText(e)); } finally { setBusy(null); }
  };

  return (
    <>
      {preview && <PdfPreviewDialog blob={preview} name={fileName(inv.invoiceNumber)} onClose={() => setPreview(null)} />}
      <PageHeader title={inv.invoiceNumber ?? "Draft invoice"} crumbs={[{ to: "/invoices", label: "Invoices" }, { label: inv.invoiceNumber ?? "Draft" }]}
        subtitle={<>{inv.shopName} · {inv.sourceType === "ORDER" ? `Order ${inv.orderNumber ?? ""}` : "Manual invoice"} · {formatDateTime(inv.createdAt)}</>}
        actions={<span className="x-inv-actions">
          {manage && draft && inv.orderId && flow && <Button variant="secondary" icon="file" onClick={() => nav(`/orders/${inv.orderId}`)}>Open order preparation</Button>}
          {manage && draft && <Button variant="secondary" icon="edit" onClick={() => nav(`/invoices/${id}/edit`)}>Edit draft</Button>}
          {manage && draft && <Button icon="check" loading={issue.isPending} disabled={!inv.canIssue} onClick={() => issue.mutate()}>Issue invoice</Button>}
          {manage && live_ && st !== "PAID" && !(Number(inv.pendingOnInvoice ?? 0) > 0) && <Button icon="rupee" onClick={() => setDlg("pay")}>Record payment</Button>}
          {!PAYMENTS_PAUSED && can("payment:collect") && live_ && st !== "PAID" && !inv.moneyWaiting && !(Number(inv.pendingOnInvoice ?? 0) > 0) && <Button icon="rupee" onClick={() => setDlg("collect")}>Record collection</Button>}
          <Button variant="secondary" icon="printer" loading={busy === "print"} onClick={print}>Print</Button>
          <Button variant="secondary" icon="download" loading={busy === "download"} onClick={() => pdf("download")}>Download PDF</Button>
          <Button variant="secondary" icon="eye" loading={busy === "pdf"} onClick={() => pdf("view")}>{draft ? "Preview PDF" : "Open PDF"}</Button>
          {shareOk && live_ && <Button variant="secondary" icon="share" onClick={() => setDlg("share")}>Share</Button>}
          {manage && cancelled && <Button variant="secondary" icon="undo" loading={reissue.isPending} onClick={() => reissue.mutate()}>Re-issue as new draft</Button>}
          {canCancel && <Button variant="danger-outline" onClick={() => setDlg("cancel")}>{draft ? "Discard draft" : "Cancel invoice"}</Button>}
        </span>} />
      <div className="x-inv-stack-page">
        <Card className="no-print">
          <div className="x-inv-meta"><InvoiceBadge status={st} />
            <span>Current invoice <b>{rs(inv.grandTotal)}</b></span>{inv.previousOutstanding != null && <span>Previous outstanding <b>{rs(inv.previousOutstanding)}</b></span>}<span>Total payable <b>{rs(inv.totalPayable ?? inv.amountPayable)}</b></span>
            {live_ && <span>Paid <b>{rs(inv.paidTotal)}</b></span>}{live_ && inv.outstanding != null && <span>This invoice still due <b>{rs(inv.outstanding)}</b></span>}{live_ && inv.remainingBalance != null && <span>Remaining balance <b>{rs(inv.remainingBalance)}</b></span>}
            {inv.orderId && <Link to={`/orders/${inv.orderId}`}>Order {inv.orderNumber}</Link>}</div>
          {draft && !inv.canIssue && blockers.length > 0 && manage && <div className="x-card-pad"><Banner tone="warn"><b>This draft cannot be issued yet.</b><ul className="x-inv-blockers">{blockers.map(b => <li key={b}>{b}</li>)}</ul></Banner></div>}
          {draft && <div className="x-card-pad"><Banner tone="info">This is a draft preview. It has no invoice number and is not a tax invoice until it is issued. Issuing freezes it and does not change stock.</Banner></div>}
          {cancelled && <div className="x-card-pad"><Banner tone="danger">Cancelled{inv.cancelledAt ? ` on ${formatDateTime(inv.cancelledAt)}` : ""}{inv.cancelReason ? `: ${inv.cancelReason}` : ""}.{inv.replacedById && <> Replaced by <Link to={`/invoices/${inv.replacedById}`}>a newer invoice</Link>.</>}</Banner></div>}
          {manage && Number(inv.pendingOnInvoice ?? 0) > 0 && <div className="x-card-pad"><Banner tone="info">{rs(inv.pendingOnInvoice)} collected by a salesman is waiting for verification and is not taken off the balance yet.{!PAYMENTS_PAUSED && <> <Link to="/payments">Review collections</Link></>}</Banner></div>}
          {inv.replacesInvoiceId && <div className="x-card-pad"><Banner tone="info">This replaces <Link to={`/invoices/${inv.replacesInvoiceId}`}>{inv.replacesNumber ?? "an earlier invoice"}</Link>.</Banner></div>}
          {manage && inv.notes && <div className="x-card-pad muted">Note: {inv.notes}</div>}
        </Card>
        <FitSheet><InvoiceSheet inv={inv} /></FitSheet>
        {inv.payments.length > 0 && (
          <Card className="no-print"><CardHead title="Payments" />
            <div className="x-table-wrap"><table className="x-table cards" aria-label="Payments"><thead><tr><th>Reference</th><th>Method</th><th>Received</th><th className="num">Amount</th></tr></thead><tbody>
              {inv.payments.map(p => <tr key={p.id}><td className="lead">{p.paymentReference}{p.reference && <div className="muted small">{p.reference}</div>}</td><td data-label="Method">{METHOD_LABEL[p.method] ?? p.method}</td><td data-label="Received">{formatDateTime(p.receivedAt)}</td><td className="num strong" data-label="Amount">{rs(p.amount)}</td></tr>)}
            </tbody></table></div></Card>)}
      </div>
      {dlg === "cancel" && <ConfirmDialog title={draft ? "Discard this draft?" : "Cancel this invoice?"} confirmLabel={draft ? "Discard draft" : "Cancel invoice"} danger busy={cancel.isPending} onClose={() => setDlg(null)}
        onConfirm={r => cancel.mutate(r)} reason={draft ? undefined : { label: "Reason for cancelling", min: 5 }}>
        {draft ? "The draft is cancelled and never receives an invoice number." : "The invoice stays on record as cancelled, its number is not reused, and nothing changes in stock. You can re-issue it as a new draft. An invoice with payments cannot be cancelled."}</ConfirmDialog>}
      {dlg === "collect" && <CollectionDialog invoiceId={id} outstanding={inv.outstanding} onClose={() => setDlg(null)} onDone={() => { setDlg(null); refresh(); }} />}
      {dlg === "pay" && <PaymentDialog id={id} outstanding={inv.outstanding} onClose={() => setDlg(null)} onDone={() => { setDlg(null); refresh(); }} />}
      {dlg === "share" && <ShareDialog id={id} number={inv.invoiceNumber ?? ""} manage={manage} onClose={() => setDlg(null)} />}
    </>
  );
}

function PaymentDialog({ id, outstanding, onClose, onDone }: { id: string; outstanding: string | null; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [amount, setAmount] = useState(outstanding ?? ""), [method, setMethod] = useState<string>("CASH"), [ref, setRef] = useState(""), [key] = useState(newKey);
  const amountOk = /^\d+(\.\d{1,2})?$/.test(amount.trim()) && Number(amount) > 0, valid = amountOk && (method !== "UPI" || validUpiRef(ref));
  const pay = useMutation({
    mutationFn: () => api(`/invoices/${id}/payments`, { method: "POST", headers: { "Idempotency-Key": key }, body: JSON.stringify({ amount: amount.trim(), method, reference: ref.trim() || undefined }) }, InvoiceDetail),
    onSuccess: () => { toast.success("Payment recorded."); onDone(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title="Record payment" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Close</Button><Button loading={pay.isPending} disabled={!valid} onClick={() => pay.mutate()}>Record payment</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        <Field label="Amount received" prefix="₹" inputMode="decimal" value={amount} onChange={e => setAmount(e.target.value)} error={amount && !amountOk ? "Enter an amount with at most 2 decimals" : undefined} help={outstanding ? `This invoice still due: ${rs(outstanding)}. Anything more settles the shop\u2019s older unpaid invoices, oldest first.` : undefined} />
        <SelectField label="Method" value={method} onChange={e => setMethod(e.target.value)} options={PAYMENT_METHODS.map(m => ({ value: m, label: METHOD_LABEL[m]! }))} />
        <Field label="Reference" value={ref} onChange={e => setRef(e.target.value)} help={method === "UPI" ? "Required for UPI: 6-40 letters or digits (. _ @ / - allowed)." : "Optional: cheque number, bank reference, and so on."} error={method === "UPI" && ref && !validUpiRef(ref) ? "Not a valid UPI reference" : undefined} maxLength={150} />
      </div>
    </Modal>
  );
}

function ShareDialog({ id, number, manage, onClose }: { id: string; number: string; manage: boolean; onClose: () => void }) {
  const toast = useToast();
  const [hours, setHours] = useState("72"), [link, setLink] = useState<InvoiceShare | null>(null);
  const make = useMutation({ mutationFn: () => api(`/invoices/${id}/share`, { method: "POST", body: JSON.stringify({ hours: Number(hours) }) }, InvoiceShare), onSuccess: setLink, onError: e => toast.error(errorText(e)) });
  const revoke = useMutation({ mutationFn: () => apiVoid(`/invoices/${id}/share`, { method: "DELETE" }), onSuccess: () => { setLink(null); toast.success("All share links for this invoice were revoked."); }, onError: e => toast.error(errorText(e)) });
  const copy = async () => { try { await navigator.clipboard.writeText(link!.url); toast.success("Link copied."); } catch { toast.error("Copy failed. Select the link and copy it by hand."); } };
  const native = typeof navigator !== "undefined" && typeof navigator.share === "function";
  const sys = async () => { try { await navigator.share({ title: `Invoice ${number}`, text: link!.message, url: link!.url }); } catch { /* cancelled */ } };
  return (
    <Modal title="Share invoice" onClose={onClose} footer={<Button variant="secondary" onClick={onClose}>Close</Button>}>
      <div style={{ display: "grid", gap: 14 }}>
        <p className="muted small" style={{ margin: 0 }}>Anyone with the link can open this one invoice as a PDF until it expires. The link cannot be guessed, shows nothing else, and you can revoke it at any time.</p>
        {!link ? (<>
          <SelectField label="Link stays valid for" value={hours} onChange={e => setHours(e.target.value)} options={[{ value: "24", label: "1 day" }, { value: "72", label: "3 days" }, { value: "168", label: "7 days" }, { value: "720", label: "30 days" }]} />
          <Button icon="share" loading={make.isPending} onClick={() => make.mutate()}>Create secure link</Button>
        </>) : (<>
          <Field label="Secure link" readOnly value={link.url} onFocus={e => e.currentTarget.select()} help={`Expires ${formatDateTime(link.expiresAt)}`} />
          <div className="x-inv-actions">
            <Button variant="secondary" icon="copy" onClick={copy}>Copy link</Button>
            <a className="x-btn secondary" href={link.whatsappUrl} target="_blank" rel="noopener noreferrer">Send on WhatsApp</a>
            {native && <Button variant="secondary" icon="share" onClick={sys}>Share…</Button>}
          </div>
          {manage && <Button variant="danger-outline" loading={revoke.isPending} onClick={() => revoke.mutate()}>Revoke all links</Button>}
        </>)}
      </div>
    </Modal>
  );
}
