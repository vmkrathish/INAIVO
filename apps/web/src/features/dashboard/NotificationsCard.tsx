import { Link } from "react-router-dom";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { AppNotifications } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Button, Card, CardHead, EmptyState } from "../../components/ui.tsx";

/** Approval notices for the signed-in person: new requests for an administrator, decisions for the requester. Polled like the rest of the dashboard. */
export function NotificationsCard() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["notifications"], queryFn: () => api("/notifications", {}, AppNotifications), refetchInterval: 30_000, refetchOnWindowFocus: true, retry: false });
  const refresh = () => qc.invalidateQueries({ queryKey: ["notifications"] });
  const readAll = useMutation({ mutationFn: () => apiVoid("/notifications/read-all", { method: "POST" }), onSuccess: refresh });
  const readOne = useMutation({ mutationFn: (id: string) => apiVoid(`/notifications/${id}/read`, { method: "POST" }), onSuccess: refresh });
  const items = q.data?.items ?? [], unread = q.data?.unread ?? 0;
  if (q.isError || (q.data && items.length === 0)) return null;
  return (
    <Card>
      <CardHead title={`Notifications${unread ? ` (${unread} new)` : ""}`} sub="Product and price approval updates" action={unread > 0 ? <Button sm variant="secondary" loading={readAll.isPending} onClick={() => readAll.mutate()}>Mark all read</Button> : undefined} />
      <div className="x-card-pad" data-testid="notifications">
        {!q.data ? null : items.length === 0 ? <EmptyState icon="check" title="No notifications">Nothing new.</EmptyState> : items.slice(0, 6).map(n => (
          <div key={n.id} style={{ padding: "8px 0", borderBottom: "1px solid var(--line, #e6e8e0)", opacity: n.readAt ? 0.65 : 1 }}>
            <div style={{ display: "flex", gap: 8, justifyContent: "space-between", alignItems: "baseline" }}>
              <b>{n.referenceId ? <Link className="name" to={n.kind.endsWith("_REQUESTED") ? "/approvals" : `/products/${n.referenceId}`} onClick={() => !n.readAt && readOne.mutate(n.id)}>{n.title}</Link> : n.title}</b>
              {!n.readAt && <button type="button" className="x-link-btn small" onClick={() => readOne.mutate(n.id)}>Mark read</button>}
            </div>
            {n.body && <div className="small">{n.body}</div>}
            <div className="muted small">{formatDateTime(n.createdAt)}</div>
          </div>))}
      </div>
    </Card>
  );
}
