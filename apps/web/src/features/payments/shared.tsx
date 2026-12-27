import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { api } from "../../lib/api.ts";
import { Badge, Button, errorText, Field, Modal, SelectField, useToast } from "../../components/ui.tsx";
import { newKey } from "../orders/shared.tsx";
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

/** A salesman records a cash or UPI collection on an invoice. It stays pending until the office verifies it, so it does not change what the customer owes. */
export function CollectionDialog({ invoiceId, outstanding, onClose, onDone }: { invoiceId: string; outstanding?: string | null; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [amount, setAmount] = useState(""), [method, setMethod] = useState<"CASH" | "UPI">("CASH"), [ref, setRef] = useState(""), [key] = useState(newKey);
  const amountOk = AMOUNT.test(amount.trim()) && Number(amount) > 0;
  const refBad = method === "UPI" && ref.trim() !== "" && !validUpiRef(ref);
  const [asking, setAsking] = useState(false);
  const save = useMutation({
    mutationFn: () => api(`/invoices/${invoiceId}/collections`, { method: "POST", headers: { "Idempotency-Key": key }, body: JSON.stringify({ amount: amount.trim(), method, reference: ref.trim() || undefined }) }, PaymentDetail),
    onSuccess: () => { toast.success("Collection recorded. Submit it for the office to verify."); onDone(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title="Record a collection" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Close</Button>{asking && <Button variant="secondary" onClick={() => setAsking(false)}>Change</Button>}<Button loading={save.isPending} disabled={!amountOk || refBad} onClick={() => asking ? save.mutate() : setAsking(true)}>{asking ? "Yes, save" : "Record collection"}</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        {asking && <p role="alert" style={{ margin: 0, fontWeight: 700 }}>Check before saving: ₹{amount.trim()} by {METHOD_LABEL[method]}. You can enter this only once.</p>}
        <p className="muted small" style={{ margin: 0 }}>This is pending until the office verifies it. The customer's balance changes only after verification.</p>
        <Field label="Amount collected" prefix="₹" inputMode="decimal" value={amount} onChange={e => setAmount(e.target.value)} error={amount && !amountOk ? "Enter an amount with at most 2 decimals" : undefined}
          help={outstanding ? `The customer owes ₹${outstanding}.` : undefined} />
        <SelectField label="Method" value={method} onChange={e => setMethod(e.target.value as "CASH" | "UPI")} options={(["CASH", "UPI"] as const).map(m => ({ value: m, label: METHOD_LABEL[m]! }))} />
        {method === "UPI" && <Field label="UPI transaction reference" value={ref} onChange={e => setRef(e.target.value)} maxLength={40} error={refBad ? "6-40 letters or digits (. _ @ / - allowed)" : undefined}
          help="Needed before you can submit this collection." />}
      </div>
    </Modal>
  );
}
