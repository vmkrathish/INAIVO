import { useEffect, useRef, useState } from "react";

const THRESHOLD = 72, MAX_PULL = 120;

/** True when the touch began somewhere a downward drag must not refresh the page: a picture viewer, a form field, or inside a list that is itself scrolled. */
function blocked(target: EventTarget | null): boolean {
  let el = target instanceof Element ? target : null;
  if (!el) return true;
  if (el.closest(".x-viewer, [data-no-pull], input, textarea, select, [contenteditable='true'], iframe")) return true;
  for (; el && el !== document.body; el = el.parentElement) {
    const o = getComputedStyle(el).overflowY;
    if ((o === "auto" || o === "scroll") && el.scrollHeight > el.clientHeight && el.scrollTop > 0) return true;
  }
  return false;
}

/**
 * Touch pull-to-refresh for phones and tablets using the web app: drag down from the very top of the page and let go past the threshold.
 * `refresh` must really re-read the data on screen; a second pull while one is running is ignored. Mouse and keyboard users have each page's Refresh button.
 */
export function usePullToRefresh(refresh: () => Promise<unknown>) {
  const [pull, setPull] = useState(0), [busy, setBusy] = useState(false);
  const start = useRef<{ y: number; x: number } | null>(null), pullRef = useRef(0), busyRef = useRef(false), fn = useRef(refresh);
  fn.current = refresh;
  useEffect(() => {
    const top = () => (document.scrollingElement?.scrollTop ?? window.scrollY) <= 0;
    const set = (v: number) => { pullRef.current = v; setPull(v); };
    const down = (e: TouchEvent) => { start.current = e.touches.length === 1 && !busyRef.current && top() && !blocked(e.target) ? { y: e.touches[0].clientY, x: e.touches[0].clientX } : null; };
    const move = (e: TouchEvent) => {
      const s = start.current; if (!s) return;
      if (e.touches.length !== 1) { start.current = null; set(0); return; }      // a second finger means pinch-zoom, never refresh
      const dy = e.touches[0].clientY - s.y, dx = Math.abs(e.touches[0].clientX - s.x);
      if (dy <= 0 || dx > dy) { if (pullRef.current) set(0); return; }
      if (!top()) { start.current = null; set(0); return; }
      set(Math.min(MAX_PULL, dy * 0.5));
    };
    const end = async () => {
      const reached = pullRef.current >= THRESHOLD / 2 && start.current !== null; start.current = null;
      if (!reached || busyRef.current) { set(0); return; }
      busyRef.current = true; setBusy(true); set(THRESHOLD / 2);
      try { await fn.current(); } catch { /* the page keeps what it had; the indicator just closes */ }
      finally { busyRef.current = false; setBusy(false); set(0); }
    };
    document.addEventListener("touchstart", down, { passive: true }); document.addEventListener("touchmove", move, { passive: true });
    document.addEventListener("touchend", end); document.addEventListener("touchcancel", end);
    return () => { document.removeEventListener("touchstart", down); document.removeEventListener("touchmove", move); document.removeEventListener("touchend", end); document.removeEventListener("touchcancel", end); };
  }, []);
  return { pull, busy, ready: pull >= THRESHOLD / 2 };
}
