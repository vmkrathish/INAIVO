import { useEffect, useMemo, useState } from "react";
import { Icon } from "../../components/Icon.tsx";
import { printPdfBlob, saveBlob } from "./shared.tsx";

const STEPS = [50, 75, 100, 125, 150, 200, 300];

/**
 * The invoice's server-rendered A4 PDF shown in the page with zoom out / zoom in / fit-to-page, plus Print and Download of the very same file.
 * The browser's own PDF engine draws the pages, so the A4 proportions and print-quality text stay exact at every zoom (nothing is re-laid out in HTML).
 * Browsers that cannot show a PDF inside a page (most phones) get "Open in a tab", where the phone's own viewer supports pinch-zoom.
 */
export function PdfPreviewDialog({ blob, name, onClose }: { blob: Blob; name: string; onClose: () => void }) {
  const url = useMemo(() => URL.createObjectURL(blob), [blob]);
  const [zoom, setZoom] = useState<number | "fit">("fit"), [busy, setBusy] = useState(false);
  useEffect(() => () => URL.revokeObjectURL(url), [url]);
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    document.addEventListener("keydown", key); const prev = document.body.style.overflow; document.body.style.overflow = "hidden";
    return () => { document.removeEventListener("keydown", key); document.body.style.overflow = prev; };
  }, [onClose]);
  const idx = zoom === "fit" ? STEPS.indexOf(100) : STEPS.indexOf(zoom);
  const out = () => setZoom(STEPS[Math.max(0, idx - 1)]), inn = () => setZoom(STEPS[Math.min(STEPS.length - 1, idx + 1)]);
  const canInline = typeof navigator !== "undefined" && (navigator as Navigator & { pdfViewerEnabled?: boolean }).pdfViewerEnabled !== false;
  const src = `${url}#toolbar=0&navpanes=0&zoom=${zoom === "fit" ? "page-fit" : zoom}`;
  return (
    <div className="x-pdfview" role="dialog" aria-modal="true" aria-label={`Invoice PDF ${name}`} onClick={e => { if (e.target === e.currentTarget) onClose(); }}>
      <div className="x-pdfview-card">
        <div className="x-pdfview-head">
          <span className="x-viewer-title">{name}</span>
          <div className="x-pdfview-tools" role="group" aria-label="Zoom">
            <button aria-label="Zoom out" disabled={zoom !== "fit" && idx <= 0} onClick={out}><Icon name="minus" size={18} /></button>
            <span aria-live="polite" className="x-pdfview-pct">{zoom === "fit" ? "Fit" : `${zoom}%`}</span>
            <button aria-label="Zoom in" disabled={zoom !== "fit" && idx >= STEPS.length - 1} onClick={inn}><Icon name="plus" size={18} /></button>
            <button aria-label="Fit to page" onClick={() => setZoom("fit")}>Fit</button>
          </div>
          <button aria-label="Print" disabled={busy} onClick={async () => { setBusy(true); try { await printPdfBlob(blob); } finally { setBusy(false); } }}>Print</button>
          <button aria-label="Download" onClick={() => saveBlob(blob, name)}>Download</button>
          <button className="x-viewer-close" aria-label="Close PDF" onClick={onClose}><Icon name="x" size={20} /></button>
        </div>
        <div className="x-pdfview-body">
          {canInline
            ? <iframe key={String(zoom)} title={`Invoice PDF ${name}`} src={src} className="x-pdfview-frame" />
            : <div className="x-viewer-error"><strong>Your browser cannot show the PDF inside the page.</strong><a href={url} target="_blank" rel="noopener noreferrer">Open in a tab (pinch to zoom)</a></div>}
        </div>
      </div>
    </div>
  );
}
