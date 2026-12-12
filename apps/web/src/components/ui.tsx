import { createContext, forwardRef, useCallback, useContext, useEffect, useId, useRef, useState, type ButtonHTMLAttributes, type InputHTMLAttributes, type ReactNode, type SelectHTMLAttributes, type TextareaHTMLAttributes } from "react";
import { Link, type LinkProps } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { ImageViewer } from "./ImageViewer.tsx";
import { initials } from "../lib/format.ts";
import { DownloadUrlsResponse } from "@inaivo/contracts";
import { api, ApiError } from "../lib/api.ts";
import { PageLoader } from "./BrandLoader.tsx";
import { Icon } from "./Icon.tsx";

/* ---- buttons ---- */
type Variant = "primary" | "secondary" | "ghost" | "danger" | "danger-outline";
const cls = (v: Variant, sm?: boolean, block?: boolean) => `x-btn${v === "primary" ? "" : v === "danger-outline" ? " danger outline" : ` ${v}`}${sm ? " sm" : ""}${block ? " block" : ""}`;
interface BtnProps extends ButtonHTMLAttributes<HTMLButtonElement> { variant?: Variant; sm?: boolean; block?: boolean; loading?: boolean; icon?: string }
export function Button({ variant = "primary", sm, block, loading, icon, children, className = "", disabled, ...rest }: BtnProps) {
  return <button {...rest} disabled={disabled || loading} className={`${cls(variant, sm, block)} ${className}`}>{loading ? <span className="x-spin" /> : icon ? <Icon name={icon} /> : null}{children}</button>;
}
export function LinkButton({ variant = "primary", sm, block, icon, children, ...rest }: LinkProps & { variant?: Variant; sm?: boolean; block?: boolean; icon?: string }) {
  return <Link {...rest} className={cls(variant, sm, block)}>{icon ? <Icon name={icon} /> : null}{children}</Link>;
}

/* ---- layout bits ---- */
export function PageHeader({ title, subtitle, actions, crumbs }: { title: ReactNode; subtitle?: ReactNode; actions?: ReactNode; crumbs?: { to?: string; label: string }[] }) {
  return (
    <div className="x-page-head">
      <div>
        {crumbs && <div className="x-crumb">{crumbs.map((c, i) => <span key={i}>{i > 0 && " / "}{c.to ? <Link to={c.to}>{c.label}</Link> : c.label}</span>)}</div>}
        <h1>{title}</h1>{subtitle && <p>{subtitle}</p>}
      </div>
      {actions && <div className="x-actions">{actions}</div>}
    </div>
  );
}
export const Card = ({ children, className = "" }: { children: ReactNode; className?: string }) => <div className={`x-card ${className}`}>{children}</div>;
export function CardHead({ title, sub, action }: { title: ReactNode; sub?: ReactNode; action?: ReactNode }) {
  return <div className="x-card-head"><div><h2>{title}</h2>{sub && <div className="sub">{sub}</div>}</div>{action}</div>;
}
export function StatCard({ label, value, hint, icon, tone = "", to }: { label: string; value: ReactNode; hint?: ReactNode; icon: string; tone?: "" | "warn" | "info" | "danger" | "teal" | "violet" | "amber" | "rose" | "slate"; to?: string }) {
  const body = <><div className={`x-stat-icon ${tone}`}><Icon name={icon} /></div><div><div className="x-stat-label">{label}</div><div className="x-stat-value">{value}</div>{hint && <div className="x-stat-hint">{hint}</div>}</div></>;
  return to ? <Link to={to} className={`x-card x-stat t-${tone || "green"}`}>{body}</Link> : <div className={`x-card x-stat t-${tone || "green"}`}>{body}</div>;
}
export function Banner({ tone = "info", children }: { tone?: "info" | "warn" | "danger" | "success"; children: ReactNode }) {
  return <div className={`x-banner ${tone}`} role={tone === "danger" ? "alert" : undefined}><Icon name={tone === "success" ? "check" : "alert"} />{<div>{children}</div>}</div>;
}

/* ---- badges ---- */
const STATUS_TONE: Record<string, [string, string]> = {
  APPROVED: ["success", "Approved"], PENDING: ["warn", "Pending approval"], REJECTED: ["danger", "Rejected"], INACTIVE: ["", "Inactive"],
  ACTIVE: ["success", "Active"], SUSPENDED: ["danger", "Suspended"],
};
export const Badge = ({ tone = "", children }: { tone?: "" | "success" | "warn" | "danger" | "info"; children: ReactNode }) => <span className={`x-badge ${tone}`}>{children}</span>;
export function StatusBadge({ status }: { status: string }) { const [tone, label] = STATUS_TONE[status] ?? ["", status]; return <Badge tone={tone as "success"}>{label}</Badge>; }
export const DemoTag = () => <span className="x-tag" title="Demonstration record, not real business data">Demo</span>;

/* ---- states ---- */
export const Skeleton = ({ h = 16, w = "100%", r }: { h?: number; w?: number | string; r?: number }) => <div className="x-skel" style={{ height: h, width: w, borderRadius: r }} />;
export function SkeletonRows({ rows: _rows = 5, onRetry }: { rows?: number; onRetry?: () => void }) { return <PageLoader compact label="Loading" onRetry={onRetry} />; }
export function EmptyState({ icon = "package", title, children, action }: { icon?: string; title: string; children?: ReactNode; action?: ReactNode }) {
  return <div className="x-empty"><div className="icon"><Icon name={icon} /></div><h3>{title}</h3>{children && <p>{children}</p>}{action}</div>;
}
export function ErrorState({ error, onRetry }: { error: unknown; onRetry?: () => void }) {
  const msg = error instanceof ApiError ? error.message : error instanceof Error ? error.message : "Something went wrong.";
  const offline = error instanceof ApiError && error.isNetwork;
  return <div className="x-empty" role="alert"><div className="icon" style={{ background: "var(--danger-50)", color: "var(--danger)" }}><Icon name={offline ? "refresh" : "alert"} /></div><h3>{offline ? "Unable to connect" : "We could not load this"}</h3><p>{msg}</p>{onRetry && <Button variant="secondary" icon="refresh" onClick={onRetry}>Try again</Button>}</div>;
}

/* ---- forms ---- */
/** Password input with a show/hide control. The value is never logged or stored by this component. */
export const PasswordField = forwardRef<HTMLInputElement, Omit<FieldProps, "type" | "prefix">>(function PasswordField({ label, help, error, id, ...rest }, ref) {
  const auto = useId(); const inputId = id ?? rest.name ?? auto; const [shown, setShown] = useState(false);
  return (
    <div className={`x-field${error ? " x-field--error" : ""}`}>
      <label htmlFor={inputId}>{label}</label>
      <div className="x-pw">
        <input className="x-input" id={inputId} ref={ref} type={shown ? "text" : "password"} aria-invalid={error ? true : undefined} autoCapitalize="none" spellCheck={false} {...rest} />
        <button type="button" className="x-pw-toggle" onClick={() => setShown(s => !s)} aria-label={shown ? "Hide password" : "Show password"} aria-pressed={shown} title={shown ? "Hide password" : "Show password"}><Icon name={shown ? "eyeOff" : "eye"} /></button>
      </div>
      {error ? <small className="x-err">{error}</small> : help ? <small className="x-help">{help}</small> : null}
    </div>
  );
});

interface FieldProps extends InputHTMLAttributes<HTMLInputElement> { label: string; help?: string; error?: string; prefix?: string }
export const Field = forwardRef<HTMLInputElement, FieldProps>(function Field({ label, help, error, id, prefix, required, ...rest }, ref) {
  const auto = useId(); const inputId = id ?? rest.name ?? auto;
  const input = <input className="x-input" id={inputId} ref={ref} aria-invalid={error ? true : undefined} aria-describedby={error ? `${inputId}-err` : undefined} required={required} {...rest} />;
  return (
    <div className={`x-field${error ? " x-field--error" : ""}`}>
      <label htmlFor={inputId}>{label}{required && <span className="req">*</span>}</label>
      {prefix ? <div className="x-input-group"><span className="affix">{prefix}</span>{input}</div> : input}
      {error ? <small className="x-err" id={`${inputId}-err`} role="alert">{error}</small> : help ? <small className="x-help">{help}</small> : null}
    </div>
  );
});
interface SelectProps extends SelectHTMLAttributes<HTMLSelectElement> { label: string; error?: string; help?: string; options: { value: string; label: string }[]; placeholder?: string }
export const SelectField = forwardRef<HTMLSelectElement, SelectProps>(function SelectField({ label, error, help, options, placeholder, id, required, ...rest }, ref) {
  const auto = useId(); const sid = id ?? rest.name ?? auto;
  return (
    <div className="x-field">
      <label htmlFor={sid}>{label}{required && <span className="req">*</span>}</label>
      <select className="x-select" id={sid} ref={ref} aria-invalid={error ? true : undefined} {...rest}>{placeholder !== undefined && <option value="">{placeholder}</option>}{options.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}</select>
      {error ? <small className="x-err">{error}</small> : help ? <small className="x-help">{help}</small> : null}
    </div>
  );
});
interface AreaProps extends TextareaHTMLAttributes<HTMLTextAreaElement> { label: string; error?: string; help?: string }
export const TextareaField = forwardRef<HTMLTextAreaElement, AreaProps>(function TextareaField({ label, error, help, id, ...rest }, ref) {
  const auto = useId(); const tid = id ?? rest.name ?? auto;
  return <div className="x-field"><label htmlFor={tid}>{label}</label><textarea className="x-textarea" id={tid} ref={ref} {...rest} />{error ? <small className="x-err">{error}</small> : help ? <small className="x-help">{help}</small> : null}</div>;
});
export function Segmented<T extends string>({ value, onChange, options, className = "" }: { value: T; onChange: (v: T) => void; options: { value: T; label: string; count?: number }[]; className?: string }) {
  return <div className={`x-seg ${className}`.trim()} role="group">{options.map(o => <button key={o.value} type="button" data-v={o.value} aria-pressed={value === o.value} onClick={() => onChange(o.value)}>{o.label}{o.count !== undefined && <span className="n">{o.count}</span>}</button>)}</div>;
}
export function Tabs<T extends string>({ value, onChange, tabs }: { value: T; onChange: (v: T) => void; tabs: { value: T; label: string }[] }) {
  return <div className="x-tabs" role="tablist">{tabs.map(t => <button key={t.value} role="tab" aria-selected={value === t.value} onClick={() => onChange(t.value)}>{t.label}</button>)}</div>;
}
export function SearchBox({ value, onChange, placeholder }: { value: string; onChange: (v: string) => void; placeholder: string }) {
  return <div className="x-search"><Icon name="search" /><input className="x-input" type="search" value={value} onChange={e => onChange(e.target.value)} placeholder={placeholder} aria-label={placeholder} /></div>;
}

/* ---- modal / confirm / toast ---- */
export function Modal({ title, onClose, children, footer, wide }: { title: string; onClose: () => void; children: ReactNode; footer?: ReactNode; wide?: boolean }) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    document.addEventListener("keydown", key);
    const first = ref.current?.querySelector<HTMLElement>("input, select, textarea, button:not(.x-x)"); first?.focus();
    return () => document.removeEventListener("keydown", key);
  }, [onClose]);
  return (
    <div className="x-modal-bg" onMouseDown={e => { if (e.target === e.currentTarget) onClose(); }}>
      <div className={`x-modal${wide ? " wide" : ""}`} role="dialog" aria-modal="true" aria-label={title} ref={ref}>
        <div className="x-modal-head"><h2>{title}</h2><button className="x-x" onClick={onClose} aria-label="Close"><Icon name="x" /></button></div>
        <div className="x-modal-body">{children}</div>
        {footer && <div className="x-modal-foot">{footer}</div>}
      </div>
    </div>
  );
}
export function ConfirmDialog({ title, children, confirmLabel, danger, onConfirm, onClose, busy, reason }: { title: string; children: ReactNode; confirmLabel: string; danger?: boolean; onConfirm: (reason?: string) => void; onClose: () => void; busy?: boolean; reason?: { label: string; min: number } }) {
  const [text, setText] = useState("");
  const blocked = !!reason && text.trim().length < reason.min;
  return (
    <Modal title={title} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button variant={danger ? "danger" : "primary"} loading={busy} disabled={blocked} onClick={() => onConfirm(reason ? text.trim() : undefined)}>{confirmLabel}</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>{children}{reason && <TextareaField label={reason.label} value={text} onChange={e => setText(e.target.value)} help={`At least ${reason.min} characters.`} />}</div>
    </Modal>
  );
}
interface Toast { id: number; tone: "success" | "error"; text: string }
const ToastCtx = createContext<(tone: Toast["tone"], text: string) => void>(() => {});
export const useToast = () => { const push = useContext(ToastCtx); return { success: (t: string) => push("success", t), error: (t: string) => push("error", t) }; };
export function ToastProvider({ children }: { children: ReactNode }) {
  const [items, setItems] = useState<Toast[]>([]);
  const push = useCallback((tone: Toast["tone"], text: string) => {
    const id = Date.now() + Math.random();
    setItems(l => [...l, { id, tone, text }]);
    setTimeout(() => setItems(l => l.filter(t => t.id !== id)), tone === "error" ? 7000 : 4200);
  }, []);
  return <ToastCtx.Provider value={push}>{children}<div className="x-toasts" aria-live="polite">{items.map(t => <div key={t.id} className={`x-toast ${t.tone}`} role="status"><Icon name={t.tone === "success" ? "check" : "alert"} />{t.text}</div>)}</div></ToastCtx.Provider>;
}
export const errorText = (e: unknown) => (e instanceof ApiError ? e.message : e instanceof Error ? e.message : "Something went wrong.");

/* ---- images: private Storage objects are shown through short-lived signed URLs ---- */
/* Every picture asked for in the same moment is fetched with ONE request, and a link is remembered (also across reloads) until shortly before it expires. */
type Link = { url: string; until: number };
const LINK_KEY = "inaivo.picture-links", SAFETY_MS = 5 * 60_000;
const links = new Map<string, Link>();
try { for (const [k, v] of Object.entries(JSON.parse(localStorage.getItem(LINK_KEY) ?? "{}") as Record<string, Link>)) if (v.until - SAFETY_MS > Date.now()) links.set(k, v); } catch { /* storage unavailable: links are just fetched again */ }
let saveTimer: ReturnType<typeof setTimeout> | undefined;
function remember(id: string, l: Link | null) {
  if (l) links.set(id, l); else links.delete(id);
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => { try { localStorage.setItem(LINK_KEY, JSON.stringify(Object.fromEntries(links))); } catch { /* ignore */ } }, 300);
}
export const pictureLink = (id: string) => { const l = links.get(id); return l && l.until - SAFETY_MS > Date.now() ? l.url : undefined; };
export const forgetPictureLinks = (ids?: string[]) => { for (const id of ids ?? [...links.keys()]) remember(id, null); };
type Waiter = { resolve: (u: string) => void; reject: (e: Error) => void };
let queue = new Map<string, Waiter[]>(); let flushing: ReturnType<typeof setTimeout> | undefined;
function fetchLink(id: string): Promise<string> {
  return new Promise((resolve, reject) => {
    (queue.get(id) ?? queue.set(id, []).get(id)!).push({ resolve, reject });
    flushing ??= setTimeout(flush, 15);
  });
}
async function flush() {
  const batch = queue; queue = new Map(); flushing = undefined;
  const ids = [...batch.keys()];
  for (let i = 0; i < ids.length; i += 100) {
    const part = ids.slice(i, i + 100);
    try {
      const r = await api(`/files/download-urls?ids=${part.join(",")}`, {}, DownloadUrlsResponse);
      for (const it of r.items) { remember(it.fileId, { url: it.url, until: Date.now() + it.expiresInSeconds * 1000 }); batch.get(it.fileId)?.forEach(w => w.resolve(it.url)); }
      for (const id of r.missing) batch.get(id)?.forEach(w => w.reject(new Error("Picture unavailable")));
    } catch (e) { for (const id of part) batch.get(id)?.forEach(w => w.reject(e as Error)); }
  }
}
export function useSignedUrl(fileId: string | null | undefined) {
  const cached = fileId ? pictureLink(fileId) : undefined;
  return useQuery({
    queryKey: ["signed-url", fileId], enabled: !!fileId, retry: false, staleTime: 45 * 60_000,
    initialData: cached ? { url: cached } : undefined, initialDataUpdatedAt: cached ? Date.now() : undefined,
    queryFn: async () => ({ url: pictureLink(fileId!) ?? (await fetchLink(fileId!)) }),
  });
}
export function SignedImage({ fileId, alt, fallback }: { fileId: string | null | undefined; alt: string; fallback: ReactNode }) {
  const q = useSignedUrl(fileId);
  const [bad, setBad] = useState(false); const retried = useRef("");
  useEffect(() => setBad(false), [fileId, q.data?.url]);
  if (!fileId || q.isError || bad || !q.data) return <>{fallback}</>;
  return <img src={q.data.url} alt={alt} decoding="async" loading="lazy"
    onError={() => { const was = q.data.url; if (retried.current === was) return setBad(true); retried.current = was; forgetPictureLinks([fileId]); q.refetch().then(r => { if (!r.data?.url || r.data.url === was) setBad(true); }, () => setBad(true)); }} />;   // an expired link is replaced once before giving up
}
/** Wraps a picture so that tapping it opens the full-screen viewer. With no picture (or no link yet) it renders the children untouched, so there is never an empty viewer. */
export function Viewable({ fileId, label, children }: { fileId?: string | null; label: string; children: ReactNode }) {
  const q = useSignedUrl(fileId), [open, setOpen] = useState(false);
  if (!fileId) return <>{children}</>;
  const renew = async () => { forgetPictureLinks([fileId]); return (await q.refetch()).data?.url; };   // an expired link is replaced once, then the picture is reported as unavailable
  return <>
    <button type="button" className="x-thumb-btn" aria-label={`View picture of ${label}`} onClick={e => { e.preventDefault(); e.stopPropagation(); setOpen(true); }}>{children}</button>
    {open && <ImageViewer url={q.data?.url ?? null} loading={q.isFetching && !q.isError} alt={label} onClose={() => setOpen(false)} onRetry={renew} />}
  </>;
}
export function Thumb({ fileId, name, size = "", viewable = true }: { fileId?: string | null; name: string; size?: "" | "lg"; viewable?: boolean }) {
  const box = <div className={`x-thumb ${size}`}><SignedImage fileId={fileId} alt={name} fallback={<Icon name="image" />} /></div>;
  return viewable ? <Viewable fileId={fileId} label={name}>{box}</Viewable> : box;
}
/** A person's round profile photo. One component for the Users list, the user's detail page and anywhere else, so they always show the SAME stored picture (avatarFileId) through the same
 *  signed-link mechanism. Initials are shown only when there is no picture or it cannot be loaded; a picture that loads can be clicked to open the page-level preview. */
export function Avatar({ fileId, name, size = 34, preview = true, className = "" }: { fileId?: string | null; name: string; size?: number; preview?: boolean; className?: string }) {
  const q = useSignedUrl(fileId), [bad, setBad] = useState(false), [open, setOpen] = useState(false), retried = useRef("");
  useEffect(() => setBad(false), [fileId, q.data?.url]);
  const url = !fileId || q.isError || bad ? null : q.data?.url ?? null;
  const renew = async () => { forgetPictureLinks([fileId!]); return (await q.refetch()).data?.url; };
  const face = url
    ? <img src={url} alt={`Photo of ${name}`} decoding="async" onError={() => { if (retried.current === url) return setBad(true); retried.current = url; forgetPictureLinks([fileId!]); q.refetch().then(r => { if (!r.data?.url || r.data.url === url) setBad(true); }, () => setBad(true)); }} />   // an expired link is replaced once; if no different link comes back there is nothing more to try
    : <span aria-hidden="true">{initials(name)}</span>;
  const style = { width: size, height: size, fontSize: Math.max(11, Math.round(size * .38)) };
  const cls = ["x-avatar", className].filter(Boolean).join(" ");
  // the circle element stays the same while the picture loads; only its content changes
  return <span className={cls} data-testid="user-avatar" data-photo={url ? "yes" : "no"} style={style}>
    {url && preview ? <button type="button" className="x-avatar-btn" aria-label={`View photo of ${name}`} onClick={e => { e.preventDefault(); e.stopPropagation(); setOpen(true); }}>{face}</button> : face}
    {open && url && <ImageViewer url={q.data?.url ?? null} loading={q.isFetching && !q.isError} alt={name} onClose={() => setOpen(false)} onRetry={renew} />}
  </span>;
}
/* ---- charts (inline SVG / CSS: no chart library, no invented data) ---- */
export function Bars({ rows, unit = "" }: { rows: { label: string; value: number }[]; unit?: string }) {
  const max = Math.max(1, ...rows.map(r => r.value));
  return <div className="x-bars">{rows.map(r => <div className="x-bar-row" key={r.label}><span className="label" title={r.label}>{r.label}</span><div className="x-bar"><i style={{ width: `${Math.max(2, (r.value / max) * 100)}%` }} /></div><span className="num">{r.value.toLocaleString("en-IN")}{unit}</span></div>)}</div>;
}
export function Donut({ parts }: { parts: { label: string; value: number; color: string }[] }) {
  const total = parts.reduce((s, p) => s + p.value, 0);
  let acc = 0; const R = 42, C = 2 * Math.PI * R;
  return (
    <div className="x-donut-wrap">
      <svg width="128" height="128" viewBox="0 0 120 120" role="img" aria-label={parts.map(p => `${p.label} ${p.value}`).join(", ")}>
        <circle cx="60" cy="60" r={R} fill="none" stroke="#eeece2" strokeWidth="16" />
        {total > 0 && parts.filter(p => p.value > 0).map(p => { const len = (p.value / total) * C; const el = <circle key={p.label} cx="60" cy="60" r={R} fill="none" stroke={p.color} strokeWidth="16" strokeDasharray={`${len} ${C - len}`} strokeDashoffset={-acc} transform="rotate(-90 60 60)" />; acc += len; return el; })}
        <text x="60" y="58" textAnchor="middle" fontSize="20" fontWeight="600" fill="#17231c">{total}</text><text x="60" y="74" textAnchor="middle" fontSize="9.5" fill="#6a776e">products</text>
      </svg>
      <div className="x-legend">{parts.map(p => <div key={p.label}><span className="dot" style={{ background: p.color }} />{p.label} <b className="num" style={{ marginLeft: 6 }}>{p.value}</b></div>)}</div>
    </div>
  );
}
export function Pager({ offset, limit, total, onPage }: { offset: number; limit: number; total: number; onPage: (offset: number) => void }) {
  if (total <= limit) return <div className="x-pager"><span>{total} {total === 1 ? "result" : "results"}</span></div>;
  return <div className="x-pager"><span>{offset + 1}–{Math.min(offset + limit, total)} of {total}</span><span style={{ display: "flex", gap: 8 }}><Button sm variant="secondary" disabled={offset === 0} onClick={() => onPage(Math.max(0, offset - limit))}>Previous</Button><Button sm variant="secondary" disabled={offset + limit >= total} onClick={() => onPage(offset + limit)}>Next</Button></span></div>;
}
export { PageLoader, BrandLoader, Splash } from "./BrandLoader.tsx";
