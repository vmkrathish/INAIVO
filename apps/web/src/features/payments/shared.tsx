import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { api } from "../../lib/api.ts";
import { Badge, Button, errorText, Field, Modal, SelectField, useToast } from "../../components/ui.tsx";
import { newKey } from "../orders/shared.tsx";
import { usePaymentRules } from "./money.tsx";
import { METHOD_LABEL, PaymentDetail, STATE_LABEL, STATE_TONE, validUpiRef } from "./types.ts";

/** The money state is always spelled out: Pending, Confirmed, Rejected or Reversed, never colour alone. */
export function PayState({ stage, status }: { stage?: string; status: string }) {
  const k = status === "PENDING" ? (stage ?? "PENDING") : status;
  return <Badge tone={STATE_TONE[k] ?? ""}>{STATE_LABEL[k] ?? k}</Badge>;
}

export const PAY = "payments";
export function usePaymentsRefresh() {
  const qc = useQueryClient();
  return () => { void qc.invalidateQueries({ queryKey: [PAY] }); void qc.invalidateQueries({ queryKey: ["invoices"] }); };
}

const AMOUNT = /^\d+(\.\d{1,2})?$/;

/** A salesman records a cash or UPI collection on an invoice; it is sent to the office in the same step. */
export function CollectionDialog({ invoiceId, outstanding, onClose, onDone }: { invoiceId: string; outstanding?: string | null; onClose: () => void; onDone: () => void }) {
  const toast = useToast(), rules = usePaymentRules();
  const [amount, setAmount] = useState(outstanding ?? ""), [method, setMethod] = useState<"CASH" | "UPI">("CASH"), [ref, setRef] = useState(""), [key] = useState(newKey);
  const amountOk = AMOUNT.test(amount.trim()) && Number(amount) > 0;
  const needRef = method === "UPI" && rules.upiReference;
  const [asking, setAsking] = useState(false);
  const save = useMutation({
    mutationFn: async () => {
      const made = await api(`/invoices/${invoiceId}/collections`, { method: "POST", headers: { "Idempotency-Key": key }, body: JSON.stringify({ amount: amount.trim(), method, reference: needRef ? ref.trim() : undefined }) }, PaymentDetail);
      await api(`/payments/${made.id}/submit`, { method: "POST" }, PaymentDetail);
    },
    onSuccess: () => { toast.success(rules.officeVerifies ? "Money recorded and sent to the office to verify." : "Money recorded."); onDone(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title="Record a collection" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Close</Button>{asking && <Button variant="secondary" onClick={() => setAsking(false)}>Change</Button>}<Button loading={save.isPending} disabled={!amountOk || (needRef && !validUpiRef(ref))} onClick={() => asking ? save.mutate() : setAsking(true)}>{asking ? "Yes, save" : "Record collection"}</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        {asking && <p role="alert" style={{ margin: 0, fontWeight: 700 }}>Check before saving: ₹{amount.trim()} by {METHOD_LABEL[method]}. You can enter this only once.</p>}
        <p className="muted small" style={{ margin: 0 }}>{rules.officeVerifies ? "This stays pending and does not change the balance until the office verifies it." : "This reduces the balance at once."}</p>
        <Field label="Amount collected" prefix="₹" inputMode="decimal" value={amount} onChange={e => { setAmount(e.target.value); setAsking(false); }} error={amount && !amountOk ? "Enter an amount with at most 2 decimals" : undefined}
          help={outstanding ? `The customer owes ₹${outstanding}.` : undefined} />
        <SelectField label="Method" value={method} onChange={e => { setMethod(e.target.value as "CASH" | "UPI"); setAsking(false); }} options={(["CASH", "UPI"] as const).map(m => ({ value: m, label: METHOD_LABEL[m]! }))} />
        {needRef && <Field label="UPI transaction ID" value={ref} onChange={e => setRef(e.target.value)} maxLength={40} error={ref && !validUpiRef(ref) ? "6-40 letters or digits (. _ @ / - allowed)" : undefined} help="6 to 40 letters or digits" />}
      </div>
    </Modal>
  );
}
