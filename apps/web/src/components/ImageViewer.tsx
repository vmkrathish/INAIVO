import { useCallback, useEffect, useRef, useState, type PointerEvent as RPointerEvent, type WheelEvent } from "react";
import { Icon } from "./Icon.tsx";

/** A centred picture preview card over a dimmed page (never a blank full-screen black view): centred, never stretched, zoom with the wheel / pinch / buttons / double tap, drag to move, close with Esc, Back, the X or a tap outside the picture. */
const MIN = 1, MAX = 6;
export function ImageViewer({ url, alt, onClose }: { url: string; alt: string; onClose: () => void }) {
  const [s, setS] = useState(1), [t, setT] = useState({ x: 0, y: 0 }), [failed, setFailed] = useState(false), [loaded, setLoaded] = useState(false);
  const pts = useRef(new Map<number, { x: number; y: number }>()), last = useRef<{ d: number } | null>(null), moved = useRef(false), drag = useRef<{ x: number; y: number } | null>(null);
  const zoomTo = useCallback((next: number) => { const v = Math.min(MAX, Math.max(MIN, next)); setS(v); if (v === 1) setT({ x: 0, y: 0 }); }, []);

  useEffect(() => {                                  // Back (browser / phone) closes the viewer instead of leaving the page
    history.pushState({ viewer: true }, "");
    const pop = () => onClose();
    const key = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); else if (e.key === "+" || e.key === "=") setS(v => Math.min(MAX, v + .5)); else if (e.key === "-") zoomTo(s - .5); };
    window.addEventListener("popstate", pop); window.addEventListener("keydown", key);
    const prev = document.body.style.overflow; document.body.style.overflow = "hidden";
    return () => { window.removeEventListener("popstate", pop); window.removeEventListener("keydown", key); document.body.style.overflow = prev; if (history.state?.viewer) history.back(); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const down = (e: RPointerEvent) => { (e.currentTarget as HTMLElement).setPointerCapture?.(e.pointerId); pts.current.set(e.pointerId, { x: e.clientX, y: e.clientY }); moved.current = false; drag.current = { x: e.clientX, y: e.clientY }; };
  const move = (e: RPointerEvent) => {
    if (!pts.current.has(e.pointerId)) return;
    pts.current.set(e.pointerId, { x: e.clientX, y: e.clientY });
    const p = [...pts.current.values()];
    if (p.length === 2) {                            // pinch
      const d = Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y); moved.current = true;
      if (last.current) zoomTo(s * (d / last.current.d)); last.current = { d };
    } else if (drag.current && s > 1) {              // drag to move a zoomed picture
      const dx = e.clientX - drag.current.x, dy = e.clientY - drag.current.y;
      if (Math.abs(dx) + Math.abs(dy) > 2) moved.current = true;
      setT(v => ({ x: v.x + dx, y: v.y + dy })); drag.current = { x: e.clientX, y: e.clientY };
    }
  };
  const up = (e: RPointerEvent) => { pts.current.delete(e.pointerId); if (pts.current.size < 2) last.current = null; drag.current = null; };
  const wheel = (e: WheelEvent) => zoomTo(s * (e.deltaY < 0 ? 1.15 : 1 / 1.15));

  return (
    <div className="x-viewer" role="dialog" aria-modal="true" aria-label={`Picture: ${alt}`} onClick={e => { if (e.target === e.currentTarget) onClose(); }}>
      <div className="x-viewer-card">
        <div className="x-viewer-head"><span className="x-viewer-title">{alt}</span>
          <button className="x-viewer-close" aria-label="Close picture" onClick={onClose}><Icon name="x" size={20} /></button></div>
        <div className="x-viewer-stage" onWheel={failed ? undefined : wheel}>
          {failed ? (
            <div className="x-viewer-error" role="alert"><strong>This picture could not be shown.</strong><span>It may have been removed, or the link has expired. Close this and open it again.</span></div>
          ) : (<>
            {!loaded && <div className="x-viewer-loading" aria-label="Loading picture"><span className="muted">Loading picture…</span></div>}
            <img src={url} alt={alt} draggable={false} className="x-viewer-img" data-zoom={s} onLoad={() => setLoaded(true)} onError={() => setFailed(true)}
              style={{ transform: `translate(${t.x}px, ${t.y}px) scale(${s})`, cursor: s > 1 ? "grab" : "zoom-in", touchAction: "none", opacity: loaded ? 1 : 0 }}
              onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}
              onClick={e => e.stopPropagation()} onDoubleClick={() => zoomTo(s > 1 ? 1 : 2.5)} />
          </>)}
        </div>
        {!failed && <div className="x-viewer-bar" role="group" aria-label="Zoom">
          <button aria-label="Zoom out" disabled={s <= MIN} onClick={() => zoomTo(s - .5)}><Icon name="minus" size={20} /></button>
          <button aria-label="Reset zoom" onClick={() => zoomTo(1)}>{Math.round(s * 100)}%</button>
          <button aria-label="Zoom in" disabled={s >= MAX} onClick={() => zoomTo(s + .5)}><Icon name="plus" size={20} /></button>
        </div>}
      </div>
    </div>
  );
}
