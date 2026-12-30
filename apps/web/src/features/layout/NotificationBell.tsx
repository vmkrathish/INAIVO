import { useEffect, useRef, useState } from "react";
import { useLocation, useNavigate } from "react-router-dom";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { AppNotifications } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";

const PAGES: Record<string, string> = { order: "orders", invoice: "invoices", route_dispatch: "dispatches", product: "products", payment: "payments", delivery: "deliveries" };
export const notificationPath = (n: { kind: string; referenceType: string | null; referenceId: string | null }) =>
  n.kind.endsWith("_REQUESTED") ? "/approvals" : (n.referenceType ?? "").toLowerCase() === "return" ? "/returns" : (n.referenceType ?? "").toLowerCase() === "stock" ? "/inventory/stock" : n.referenceId && PAGES[(n.referenceType ?? "").toLowerCase()] ? `/${PAGES[n.referenceType!.toLowerCase()]}/${n.referenceId}` : null;

/** The chime for a new notification. A browser may refuse sound until the person has touched the page; that is not an error. */
export function playChime() {
  try { void new Audio("/sounds/inaivo-chime.wav").play()?.catch(() => undefined); } catch { /* no sound */ }
}

/** The bell in the top bar: unread count, the newest 30, and mark as read. It swings and chimes when something new arrives. */
export function NotificationBell() {
  const qc = useQueryClient(), nav = useNavigate(), loc = useLocation(), box = useRef<HTMLDivElement>(null);
  const [open, setOpen] = useState(false), [ring, setRing] = useState(0);
  const q = useQuery({ queryKey: ["notifications"], queryFn: () => api("/notifications", {}, AppNotifications), refetchInterval: 30_000, refetchOnWindowFocus: true, retry: false });
  const refresh = () => qc.invalidateQueries({ queryKey: ["notifications"] });
  const readAll = useMutation({ mutationFn: () => apiVoid("/notifications/read-all", { method: "POST" }), onSuccess: refresh });
  const readOne = useMutation({ mutationFn: (id: string) => apiVoid(`/notifications/${id}/read`, { method: "POST" }), onSuccess: refresh });
  const [failed, setFailed] = useState(false);
  const remove = useMutation({ mutationFn: (id: string) => apiVoid(`/notifications/${id}`, { method: "DELETE" }), onSuccess: () => { setFailed(false); return refresh(); }, onError: () => setFailed(true) });
  const items = q.data?.items ?? [], unread = q.data?.unread ?? 0;
  const seen = useRef<number | null>(null);   // null until the first answer, so opening the app is silent
  useEffect(() => {
    if (!q.data) return;
    if (seen.current !== null && q.data.unread > seen.current) { setRing(r => r + 1); playChime(); }
    seen.current = q.data.unread;
  }, [q.data]);
  useEffect(() => { setOpen(false); }, [loc.pathname]);
  useEffect(() => {
    if (!open) return;
    const out = (e: MouseEvent) => { if (box.current && !box.current.contains(e.target as Node)) setOpen(false); };
    const key = (e: KeyboardEvent) => { if (e.key === "Escape") setOpen(false); };
    document.addEventListener("mousedown", out); document.addEventListener("keydown", key);
    return () => { document.removeEventListener("mousedown", out); document.removeEventListener("keydown", key); };
  }, [open]);
  return (
    <div className="x-bell" ref={box}>
      <button type="button" className="x-bell-btn" aria-label={unread ? `Notifications, ${unread} new` : "Notifications"} aria-haspopup="dialog" aria-expanded={open} onClick={() => { if (!open) void refresh(); setOpen(o => !o); }}>
        <svg key={ring} className={ring ? "ring" : undefined} width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9" /><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" /></svg>
        {unread > 0 && <span className="x-bell-count">{unread > 99 ? "99+" : unread}</span>}
      </button>
      {open && (
        <div className="x-bell-panel" role="dialog" aria-label="Notifications" data-testid="notifications">
          <div className="x-bell-head"><b>Notifications{unread ? ` (${unread} new)` : ""}</b>{unread > 0 && <button type="button" className="x-link-btn small" disabled={readAll.isPending} onClick={() => readAll.mutate()}>Mark all read</button>}</div>
          {failed && <div className="x-bell-error small" role="alert">Could not delete. Check your connection and try again.</div>}
          <div className="x-bell-list">
            {items.length === 0 && <div className="x-bell-empty muted">{q.data ? "You're all caught up. No notifications." : q.isError ? "Could not load notifications. Check your connection." : "Loading…"}</div>}
            {items.map(n => {
              const path = notificationPath(n);
              return (
                <div key={n.id} className={`x-bell-item${n.readAt ? "" : " new"}`}>
                  <span className="x-bell-dot" aria-hidden="true" />
                  <div className="x-bell-body">
                    <button type="button" className="x-bell-text" onClick={() => { if (!n.readAt) readOne.mutate(n.id); if (path) { setOpen(false); nav(path); } }}>
                      <b>{n.title}</b>{n.body && <span className="small">{n.body}</span>}<span className="muted small">{formatDateTime(n.createdAt)}</span>
                    </button>
                    {!n.readAt && <button type="button" className="x-link-btn small" onClick={() => readOne.mutate(n.id)}>Mark read</button>}
                  </div>
                  <button type="button" className="x-bell-del" aria-label={`Delete notification: ${n.title}`} title="Delete" disabled={remove.isPending} onClick={() => remove.mutate(n.id)}>
                    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M3 6h18M8 6V4h8v2M19 6l-1 14H6L5 6M10 11v6M14 11v6" /></svg>
                  </button>
                </div>);
            })}
          </div>
        </div>
      )}
    </div>
  );
}
