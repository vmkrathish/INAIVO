import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { describe } from "../../lib/qty.ts";
import { Button, Card, EmptyState, ErrorState, errorText, PageHeader, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { live, ORD } from "./shared.tsx";

const text = z.string().nullable();
const Assigned = z.object({
  id: z.string(), returnNumber: z.string(), status: z.string(), reason: text, shopName: z.string(), city: text, orderNumber: text, reviewNote: text,
  inspectionResult: text, inspectionNote: text, inspectedAt: text,
  items: z.array(z.object({ id: z.string(), productName: z.string(), quantityPieces: z.number(), casePieces: z.number().nullable().optional() })),
});
type Assigned = z.infer<typeof Assigned>;

/** A salesman's returns: only the ones assigned to him, with no prices. */
export function AssignedReturns() {
  const q = useQuery({ queryKey: [ORD, "returns-assigned"], queryFn: () => api("/returns/assigned", {}, z.array(Assigned)), ...live });
  return (
    <>
      <PageHeader title="Returns to check" subtitle="Returns given to you. See the goods and reply." />
      {q.isLoading ? <SkeletonRows /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (q.data ?? []).length === 0
        ? <EmptyState icon="undo" title="No returns are assigned to you">Nothing to check.</EmptyState>
        : <div style={{ display: "grid", gap: 12 }}>{(q.data ?? []).map(r => <One key={r.id} r={r} />)}</div>}
    </>
  );
}

function One({ r }: { r: Assigned }) {
  const toast = useToast(), client = useQueryClient(), open = r.status === "APPROVED";
  const [result, setResult] = useState(r.inspectionResult ?? ""), [note, setNote] = useState(r.inspectionNote ?? ""), [err, setErr] = useState("");
  const save = useMutation({
    mutationFn: () => api(`/returns/assigned/${r.id}/reply`, { method: "POST", body: JSON.stringify({ result, note: note.trim() }) }, z.unknown()),
    onSuccess: () => { client.invalidateQueries({ queryKey: [ORD] }); toast.success("Reply sent to the office."); }, onError: e => setErr(errorText(e)),
  });
  const send = () => {
    setErr("");
    if (!result) return setErr("Choose Good or Bad.");
    if (note.trim().length < 3) return setErr("Write what you found.");
    save.mutate();
  };
  return (
    <Card>
      <div style={{ display: "grid", gap: 8 }}>
        <div><b>{r.shopName}</b> <span className="muted small">{r.returnNumber} · Order {r.orderNumber ?? "-"}{r.city ? ` · ${r.city}` : ""}</span></div>
        <div>Reason: {r.reason}</div>
        {r.reviewNote && <div>Office note: {r.reviewNote}</div>}
        {r.items.map(i => <div key={i.id}>{i.productName} · <b>{describe(i.quantityPieces, i.casePieces)}</b></div>)}
        {open ? <>
          <SelectField label="What did you find?" value={result} onChange={e => setResult(e.target.value)} placeholder="Choose" options={[{ value: "GOOD", label: "Goods are good" }, { value: "BAD", label: "Goods are bad" }]} />
          <TextareaField label="What you saw" value={note} maxLength={500} onChange={e => setNote(e.target.value)} />
          {err && <small className="x-err" role="alert">{err}</small>}
          <Button loading={save.isPending} onClick={send}>{r.inspectedAt ? "Send again" : "Send reply"}</Button>
        </> : <div className="muted">The office has closed this return.</div>}
      </div>
    </Card>
  );
}
