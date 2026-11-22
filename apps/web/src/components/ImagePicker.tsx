import { useEffect, useRef, useState, type ReactNode } from "react";
import { Button, Thumb } from "./ui.tsx";
import { ImageViewer } from "./ImageViewer.tsx";

const TYPES = ["image/png", "image/jpeg", "image/webp"];
/** Pick, validate and preview an image. The file itself is uploaded by the caller (apiUpload) when the form is saved. */
export function ImagePicker({ file, onFile, currentFileId, name, maxMb, label = "Choose image", hint }: { file: File | null; onFile: (f: File | null) => void; currentFileId?: string | null; name: string; maxMb: number; label?: string; hint?: ReactNode }) {
  const input = useRef<HTMLInputElement>(null);
  const [preview, setPreview] = useState<string | null>(null), [error, setError] = useState<string | null>(null), [drag, setDrag] = useState(false), [zoom, setZoom] = useState(false);
  useEffect(() => { if (!file) { setPreview(null); return; } const u = URL.createObjectURL(file); setPreview(u); return () => URL.revokeObjectURL(u); }, [file]);
  const take = (f: File | undefined) => {
    if (!f) return;
    if (!TYPES.includes(f.type)) return setError("Use a PNG, JPEG or WebP image.");
    if (f.size > maxMb * 1024 * 1024) return setError(`The image must be ${maxMb} MB or smaller.`);
    setError(null); onFile(f);
  };
  return (
    <div className={`x-upload${drag ? " drag" : ""}`} onDragOver={e => { e.preventDefault(); setDrag(true); }} onDragLeave={() => setDrag(false)} onDrop={e => { e.preventDefault(); setDrag(false); take(e.dataTransfer.files[0]); }}>
      {preview ? <><button type="button" className="x-thumb-btn" aria-label={`View the new picture of ${name}`} onClick={() => setZoom(true)}><div className="x-thumb lg"><img src={preview} alt={`New image for ${name}`} /></div></button>{zoom && <ImageViewer url={preview} alt={`New image for ${name}`} onClose={() => setZoom(false)} />}</> : <Thumb fileId={currentFileId} name={name} size="lg" />}
      <div style={{ display: "grid", gap: 8, flex: 1, minWidth: 180 }}>
        <div className="strong">{file ? file.name : currentFileId ? "Current image" : "No image yet"}</div>
        <div className="muted small">{hint ?? `PNG, JPEG or WebP, up to ${maxMb} MB. Drag a file here or choose one.`}</div>
        <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
          <Button type="button" variant="secondary" sm icon="upload" onClick={() => input.current?.click()}>{currentFileId || file ? "Replace image" : label}</Button>
          {file && <Button type="button" variant="ghost" sm onClick={() => { onFile(null); setError(null); }}>Remove selection</Button>}
        </div>
        {error && <div className="x-err" role="alert">{error}</div>}
        <input ref={input} type="file" accept={TYPES.join(",")} hidden onChange={e => { take(e.target.files?.[0]); e.target.value = ""; }} />
      </div>
    </div>
  );
}
