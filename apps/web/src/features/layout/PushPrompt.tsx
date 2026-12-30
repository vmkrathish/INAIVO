import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { useQueryClient } from "@tanstack/react-query";
import { useToast } from "../../components/ui.tsx";
import { pushSupported, registerDevice } from "../../lib/web-push.ts";

const LATER_KEY = "inaivo-push-later";
const WEEK = 7 * 24 * 3600 * 1000;
const postponed = () => { try { return Date.now() - Number(localStorage.getItem(LATER_KEY) ?? 0) < WEEK; } catch { return false; } };

/** Asks once to turn on browser notifications, keeps an allowed browser registered, and reacts to the service worker (refresh the list, open the tapped page). */
export function PushPrompt({ userId }: { userId: string }) {
  const [ask, setAsk] = useState(() => pushSupported() && Notification.permission === "default" && !postponed());
  const [busy, setBusy] = useState(false);
  const toast = useToast(), nav = useNavigate(), qc = useQueryClient();

  useEffect(() => {
    if (pushSupported() && Notification.permission === "granted") registerDevice().catch(() => { /* tried again at the next sign-in or reload */ });
  }, [userId]);

  useEffect(() => {
    if (!pushSupported()) return;
    const onMessage = (e: MessageEvent) => {
      if (e.data?.type === "inaivo-push") qc.invalidateQueries({ queryKey: ["notifications"] });
      if (e.data?.type === "inaivo-open" && typeof e.data.path === "string" && e.data.path.startsWith("/") && !e.data.path.startsWith("//")) nav(e.data.path);
    };
    const worker = navigator.serviceWorker;
    worker.addEventListener("message", onMessage);
    return () => worker.removeEventListener("message", onMessage);
  }, [nav, qc]);

  const allow = async () => {
    setBusy(true);
    try {
      const answer = await Notification.requestPermission();   // must come straight from the click
      if (answer === "granted") { await registerDevice(); toast.success("Notifications are on for this browser."); }
      setAsk(answer === "default");
    } catch {
      toast.error("Could not turn on notifications. Please try again.");
    } finally { setBusy(false); }
  };
  const later = () => { try { localStorage.setItem(LATER_KEY, String(Date.now())); } catch { /* private window */ } setAsk(false); };

  if (!ask) return null;
  return (
    <div className="x-banner info" role="region" aria-label="Notifications" style={{ alignItems: "center", flexWrap: "wrap" }}>
      <div style={{ flex: 1, minWidth: 200 }}><b>Turn on notifications</b> to get an alert here for new orders, approvals and payments.</div>
      <button className="x-btn sm" onClick={allow} disabled={busy}>{busy ? "Turning on…" : "Allow notifications"}</button>
      <button className="x-btn ghost sm" onClick={later} disabled={busy}>Not now</button>
    </div>
  );
}
