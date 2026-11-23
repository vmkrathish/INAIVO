import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { api, apiVoid } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, EmptyState, errorText, ErrorState, Modal, PageHeader, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";

export const ResetRequest = z.object({
  id: z.string(), status: z.enum(["PENDING", "APPROVED", "REJECTED", "COMPLETED"]), requestedAt: z.string(), reviewedAt: z.string().nullable().optional(), completedAt: z.string().nullable().optional(),
  adminNotes: z.string().nullable().optional(), requestedPhone: z.string().nullable().optional(), requestedEmail: z.string().nullable().optional(),
  userId: z.string(), fullName: z.string(), role: z.string(), phone: z.string(), email: z.string().nullable().optional(), reviewedByName: z.string().nullable().optional(),
  codeActive: z.boolean(), codeExpiresAt: z.string().nullable().optional(),
});
export type ResetRequest = z.infer<typeof ResetRequest>;
const Approved = z.object({ requestId: z.string(), code: z.string(), expiresAt: z.string(), validMinutes: z.number() });
export const ResetCount = z.object({ pending: z.number() });

const TONE = { PENDING: "warn", APPROVED: "info", REJECTED: "danger", COMPLETED: "success" } as const;
const ROLE: Record<string, string> = { ADMIN: "Admin", OFFICE_STAFF: "Office staff", SALESMAN: "Salesman", CUSTOMER: "Customer" };
const FILTERS = [["PENDING", "Pending"], ["APPROVED", "Approved"], ["REJECTED", "Rejected"], ["COMPLETED", "Completed"]] as const;

/** Admin only. Approving issues a one-time code that is shown here ONCE; it is never a password and approving changes nothing by itself. */
export function PasswordResetRequestsPage() {
  const qc = useQueryClient(), toast = useToast();
  const [filter, setFilter] = useState<string>("PENDING");
  const [dialog, setDialog] = useState<{ kind: "approve" | "reject"; r: ResetRequest } | null>(null), [notes, setNotes] = useState("");
  const [issued, setIssued] = useState<{ name: string; code: string; validMinutes: number } | null>(null);
  const q = useQuery({ queryKey: ["password-resets", filter], queryFn: () => api(`/password-reset-requests?status=${filter}`, {}, z.array(ResetRequest)), refetchInterval: 30_000 });
  const refresh = () => { qc.invalidateQueries({ queryKey: ["password-resets"] }); qc.invalidateQueries({ queryKey: ["password-reset-count"] }); };
  const approve = useMutation({
    mutationFn: ({ r, adminNotes }: { r: ResetRequest; adminNotes: string }) => api(`/password-reset-requests/${r.id}/approve`, { method: "POST", body: JSON.stringify({ adminNotes: adminNotes || null }) }, Approved),
    onSuccess: (d, v) => { setDialog(null); setNotes(""); setIssued({ name: v.r.fullName, code: d.code, validMinutes: d.validMinutes }); refresh(); },
    onError: e => toast.error(errorText(e)),
  });
  const reject = useMutation({
    mutationFn: ({ r, adminNotes }: { r: ResetRequest; adminNotes: string }) => apiVoid(`/password-reset-requests/${r.id}/reject`, { method: "POST", body: JSON.stringify({ adminNotes: adminNotes || null }) }),
    onSuccess: (_d, v) => { setDialog(null); setNotes(""); refresh(); toast.success(`Request from ${v.r.fullName} rejected`); },
    onError: e => toast.error(errorText(e)),
  });
  const rows = q.data ?? [];
  const close = () => { setDialog(null); setNotes(""); };
  return (
    <>
      <PageHeader title="Password Reset Requests" subtitle="People who could not sign in. Confirm who they are (for example, call them back on the registered number) before you approve. Approving does not change their password." />
      <div className="x-stack">
        <div role="tablist" aria-label="Request status" style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
          {FILTERS.map(([v, label]) => <Button key={v} sm variant={filter === v ? "primary" : "secondary"} onClick={() => setFilter(v)}>{label}</Button>)}
        </div>
        {q.isLoading ? <Card><SkeletonRows onRetry={() => q.refetch()} /></Card> : q.isError ? <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card> : rows.length === 0 ? (
          <Card><EmptyState icon="check" title={filter === "PENDING" ? "No pending requests" : "Nothing here"}>{filter === "PENDING" ? "You are all caught up." : "No requests with this status."}</EmptyState></Card>
        ) : (
          <Card><CardHead title={`${FILTERS.find(f => f[0] === filter)?.[1]} requests`} sub={`${rows.length}`} />
            <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Person</th><th>Requested with</th><th>Requested</th><th>Status</th><th /></tr></thead><tbody>
              {rows.map(r => (
                <tr key={r.id}>
                  <td className="lead"><span className="name">{r.fullName}</span><div className="muted small">{ROLE[r.role] ?? r.role} · {r.phone}{r.email ? ` · ${r.email}` : ""}</div></td>
                  <td data-label="Requested with">{r.requestedPhone ?? ""}{r.requestedPhone && r.requestedEmail ? " / " : ""}{r.requestedEmail ?? ""}</td>
                  <td data-label="Requested">{formatDateTime(r.requestedAt)}</td>
                  <td data-label="Status"><Badge tone={TONE[r.status]}>{r.status.charAt(0) + r.status.slice(1).toLowerCase()}</Badge>
                    {r.status === "APPROVED" && <div className="muted small">{r.codeActive ? `Code valid until ${formatDateTime(r.codeExpiresAt)}` : "Code expired: approve again for a new one"}</div>}
                    {r.reviewedByName && r.status !== "PENDING" && <div className="muted small">by {r.reviewedByName}</div>}
                    {r.adminNotes && <div className="muted small">Note: {r.adminNotes}</div>}
                  </td>
                  <td data-label="" className="num">
                    {(r.status === "PENDING" || r.status === "APPROVED") && (
                      <span style={{ display: "inline-flex", gap: 8 }}>
                        <Button sm variant="danger-outline" onClick={() => { setNotes(""); setDialog({ kind: "reject", r }); }}>Reject</Button>
                        <Button sm onClick={() => { setNotes(""); setDialog({ kind: "approve", r }); }}>{r.status === "APPROVED" ? "Issue new code" : "Approve"}</Button>
                      </span>
                    )}
                  </td>
                </tr>
              ))}
            </tbody></table></div>
          </Card>
        )}
      </div>
      {dialog && (
        <Modal title={dialog.kind === "approve" ? "Approve password reset" : "Reject password reset"} onClose={close}
          footer={<><Button variant="secondary" onClick={close}>Cancel</Button>
            {dialog.kind === "approve"
              ? <Button loading={approve.isPending} onClick={() => approve.mutate({ r: dialog.r, adminNotes: notes.trim() })}>Approve and issue code</Button>
              : <Button variant="danger" loading={reject.isPending} onClick={() => reject.mutate({ r: dialog.r, adminNotes: notes.trim() })}>Reject request</Button>}</>}>
          <div style={{ display: "grid", gap: 14 }}>
            <p style={{ margin: 0 }}>{dialog.kind === "approve"
              ? <>Approve the request from <b>{dialog.r.fullName}</b> ({ROLE[dialog.r.role] ?? dialog.r.role}, {dialog.r.phone})? A one-time code valid for 30 minutes will be shown once. Give it to this person only after you have confirmed who they are. Their password is not changed until they use the code.</>
              : <>Reject the request from <b>{dialog.r.fullName}</b> ({dialog.r.phone})? Any code already issued stops working. They can submit a new request.</>}</p>
            <TextareaField label="Admin notes (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} help="For example how you verified the person. Do not write a password here." />
          </div>
        </Modal>
      )}
      {issued && (
        <Modal title="Reset code" onClose={() => setIssued(null)} footer={<Button onClick={() => setIssued(null)}>Done</Button>}>
          <div style={{ display: "grid", gap: 14 }}>
            <Banner tone="warn"><b>This code is shown only once.</b> It cannot be shown again; if it is lost, issue a new one.</Banner>
            <p style={{ margin: 0 }}>Give this code to <b>{issued.name}</b>. It works once and expires in {issued.validMinutes} minutes. They enter it at <b>Request Password Reset → I have a reset code</b> and choose their own new password.</p>
            <div aria-label="One-time reset code" style={{ fontSize: 32, fontWeight: 700, letterSpacing: 4, textAlign: "center", fontFamily: "monospace", padding: 16, border: "1px dashed currentColor", borderRadius: 8 }}>{issued.code}</div>
          </div>
        </Modal>
      )}
    </>
  );
}
