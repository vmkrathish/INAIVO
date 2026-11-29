import { useEffect, useState } from "react";

/** The INAIVO logo with a thin ring that travels around it. One component for splash, page and inline loading, so every wait looks the same.
 *  The ring uses a CSS transform animation (compositor only, never blocks the UI thread) and stops under prefers-reduced-motion. */
export function BrandLoader({ size = 72, label, wordmark = false, tone = "light" }: { size?: number; label?: string; wordmark?: boolean; tone?: "light" | "dark" }) {
  return (
    <div className={`x-loader x-loader--${tone}`} role="status" aria-live="polite" aria-label={label ?? "Loading"}>
      <div className="x-loader-mark" style={{ width: size, height: size }}>
        <svg className="x-loader-ring" viewBox="0 0 100 100" aria-hidden="true"><circle className="track" cx="50" cy="50" r="46" /><circle className="arc" cx="50" cy="50" r="46" pathLength="100" /></svg>
        <img src="/brand/inaivo-logo-128.png" alt="" width={size * 0.64} height={size * 0.64} draggable={false} />
      </div>
      {wordmark && <div className="x-loader-word">INAIVO</div>}
      {label && <div className="x-loader-label">{label}</div>}
    </div>
  );
}

/** Page-level wait. Appears after a short delay so quick loads do not flash, and never stays on screen forever: after `slowAfterMs` it says it is taking long. */
export function PageLoader({ label = "Loading", compact = false, slowAfterMs = 6000, onRetry }: { label?: string; compact?: boolean; slowAfterMs?: number; onRetry?: () => void }) {
  const [visible, setVisible] = useState(false), [slow, setSlow] = useState(false), [stuck, setStuck] = useState(false);
  useEffect(() => { const a = setTimeout(() => setVisible(true), 120), b = setTimeout(() => setSlow(true), slowAfterMs), c = setTimeout(() => setStuck(true), slowAfterMs * 3); return () => { clearTimeout(a); clearTimeout(b); clearTimeout(c); }; }, [slowAfterMs]);
  return (
    <div className={`x-pageloader${compact ? " compact" : ""}`} style={{ opacity: visible ? 1 : 0 }}>
      <BrandLoader size={compact ? 52 : 72} label={stuck ? "Still waiting for the server. It may be waking up after being idle." : slow ? "This is taking longer than usual. The server may be waking up…" : `${label}…`} />
      {stuck && onRetry && <button type="button" className="x-btn" style={{ marginTop: 14 }} onClick={onRetry}>Try again</button>}
    </div>
  );
}

/** Full-screen opening / start-up screen. Same sequence as the Flutter app: logo, wordmark, a three-node route line with a lime dot travelling along it,
 *  then "Powering Every Move." The dot keeps travelling while a session check is pending. CSS only (no library); static under prefers-reduced-motion. */
export function Splash({ message = "Loading your workspace" }: { message?: string }) {
  return (
    <div className="x-splash x-op" role="status" aria-live="polite">
      <div className="x-splash-lockup">
        <img className="x-op-logo" src="/brand/inaivo-logo-128.png" alt="INAIVO" width={84} height={84} draggable={false} />
        <div className="x-splash-name x-op-word">INAIVO</div>
        <svg className="x-op-route" viewBox="0 0 168 14" width={168} height={14} aria-hidden="true">
          <line className="x-op-line" x1="3.5" y1="7" x2="164.5" y2="7" pathLength="100" />
          <circle className="x-op-node n1" cx="3.5" cy="7" r="3.5" /><circle className="x-op-node n2" cx="84" cy="7" r="3.5" /><circle className="x-op-node n3" cx="164.5" cy="7" r="3.5" />
          <g className="x-op-dot"><circle className="halo" cx="3.5" cy="7" r="8" /><circle cx="3.5" cy="7" r="4.5" /></g>
        </svg>
        <div className="x-op-tag">Powering Every Move.</div>
      </div>
      <div className="x-splash-msg x-op-msg">{message}…</div>
    </div>
  );
}
