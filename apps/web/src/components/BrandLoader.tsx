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
export function PageLoader({ label = "Loading", compact = false, slowAfterMs = 12000 }: { label?: string; compact?: boolean; slowAfterMs?: number }) {
  const [visible, setVisible] = useState(false), [slow, setSlow] = useState(false);
  useEffect(() => { const a = setTimeout(() => setVisible(true), 120), b = setTimeout(() => setSlow(true), slowAfterMs); return () => { clearTimeout(a); clearTimeout(b); }; }, [slowAfterMs]);
  return (
    <div className={`x-pageloader${compact ? " compact" : ""}`} style={{ opacity: visible ? 1 : 0 }}>
      <BrandLoader size={compact ? 52 : 72} label={slow ? "Still working. This is taking longer than usual." : `${label}…`} />
    </div>
  );
}

/** Full-screen start-up screen: dark forest, logo, name and tagline stacked as one lockup, with the ring beneath. */
export function Splash({ message = "Loading your workspace" }: { message?: string }) {
  return (
    <div className="x-splash">
      <div className="x-splash-lockup">
        <BrandLoader size={92} tone="dark" />
        <div className="x-splash-name">INAIVO</div>
        <div className="x-splash-tag">Trade Smarter. Grow Together.</div>
      </div>
      <div className="x-splash-msg">{message}…</div>
    </div>
  );
}
