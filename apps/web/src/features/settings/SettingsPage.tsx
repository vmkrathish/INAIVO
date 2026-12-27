import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { DataResetCard } from "./DataResetCard.tsx";
import { Badge, Banner, Button, Card, ErrorState, errorText, Field, PageHeader, SkeletonRows, useToast } from "../../components/ui.tsx";

const Item = z.object({
  key: z.string(), group: z.string(), label: z.string(), help: z.string(), kind: z.enum(["bool", "int", "num", "time", "days", "tz", "readonly"]),
  default: z.unknown(), proposed: z.boolean().optional(), min: z.number().nullish(), max: z.number().nullish(), applied: z.boolean(), value: z.unknown(), isDefault: z.boolean(),
});
export const SettingsData = z.object({ groups: z.array(z.string()), items: z.array(Item), canEdit: z.boolean() });
type Setting = z.infer<typeof Item>;
const DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const KEY = ["settings"];

/** Operational settings. The administrator edits; office staff read. Saving never rewrites a delivery, invoice, payment or stock record: it steers what happens next. */
export function SettingsPage() {
  const toast = useToast(), qc = useQueryClient();
  const q = useQuery({ queryKey: KEY, queryFn: () => api("/settings", {}, SettingsData) });
  const [draft, setDraft] = useState<Record<string, unknown>>({}), [reason, setReason] = useState("");
  useEffect(() => { if (q.data) setDraft({}); }, [q.data]);
  const save = useMutation({
    mutationFn: () => api("/settings", { method: "PUT", body: JSON.stringify({ values: draft, reason: reason.trim() || null }) }, SettingsData),
    onSuccess: d => { qc.setQueryData(KEY, d); setDraft({}); setReason(""); toast.success("Settings saved"); },
    onError: e => toast.error(errorText(e)),
  });
  const items = q.data?.items ?? [];
  const isAdmin = useAuth(s => s.user?.role) === "ADMIN";
  const editable = !!q.data?.canEdit;
  const val = (s: Setting) => (s.key in draft ? draft[s.key] : s.value);
  const set = (s: Setting, v: unknown) => setDraft(d => (JSON.stringify(v) === JSON.stringify(s.value) ? Object.fromEntries(Object.entries(d).filter(([k]) => k !== s.key)) : { ...d, [s.key]: v }));
  const changed = Object.keys(draft).length;
  useEffect(() => {                                                       // closing or refreshing the tab with unsaved changes asks first
    if (changed === 0) return;
    const h = (e: BeforeUnloadEvent) => { e.preventDefault(); e.returnValue = ""; };
    window.addEventListener("beforeunload", h);
    return () => window.removeEventListener("beforeunload", h);
  }, [changed]);
  const byGroup = useMemo(() => (q.data?.groups ?? []).map(g => ({ g, rows: items.filter(i => i.group === g) })), [q.data, items]);

  return (
    <>
      <PageHeader title="Settings" subtitle={editable ? "How deliveries, reminders and notifications behave. Changes apply from now on; past records are never rewritten." : "How deliveries, reminders and notifications behave."}
        actions={editable ? <Button loading={save.isPending} disabled={changed === 0} onClick={() => save.mutate()}>Save changes{changed ? ` (${changed})` : ""}</Button> : undefined} />
      {editable && changed > 0 && <Banner tone="warn">You have {changed} unsaved change{changed === 1 ? "" : "s"}. <Button variant="secondary" sm onClick={() => { setDraft({}); setReason(""); }}>Discard changes</Button></Banner>}
      {!editable && q.data && <Banner tone="info">You can see the settings but only the administrator can change them.</Banner>}
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <>
          {byGroup.map(({ g, rows }) => (
            <Card key={g}>
              <div className="x-card-pad">
                <h2 style={{ margin: "0 0 4px" }}>{g}</h2>
                <div style={{ display: "grid", gap: 16 }}>
                  {rows.map(s => <SettingRow key={s.key} s={s} v={val(s)} editable={editable} dirty={s.key in draft} onChange={v => set(s, v)} />)}
                </div>
              </div>
            </Card>))}
          {editable && changed > 0 && (
            <Card><div className="x-card-pad"><Field label="Reason for the change (optional, kept in the audit record)" value={reason} maxLength={300} onChange={e => setReason(e.target.value)} /></div></Card>)}
          {isAdmin && <DataResetCard />}
        </>
      )}
    </>
  );
}

function SettingRow({ s, v, editable, dirty, onChange }: { s: Setting; v: unknown; editable: boolean; dirty: boolean; onChange: (v: unknown) => void }) {
  const id = "set-" + s.key;
  let control: React.ReactNode;
  if (s.kind === "bool") {
    control = <label style={{ display: "flex", gap: 8, alignItems: "center" }}><input id={id} type="checkbox" checked={v === true} disabled={!editable} onChange={e => onChange(e.target.checked)} /><span>{v === true ? "On" : "Off"}</span></label>;
  } else if (s.kind === "days") {
    const cur = (v as number[]) ?? [];
    control = <div role="group" aria-label={s.label} style={{ display: "flex", flexWrap: "wrap", gap: 8 }}>{DAYS.map((d, i) => (
      <label key={d} style={{ display: "flex", gap: 4, alignItems: "center" }}><input type="checkbox" aria-label={d} checked={cur.includes(i + 1)} disabled={!editable}
        onChange={e => onChange((e.target.checked ? [...cur, i + 1] : cur.filter(x => x !== i + 1)).sort())} />{d}</label>))}</div>;
  } else if (s.kind === "time") {
    const step = (by: number) => {   // 30-minute buttons, round the clock
      const m = /^(\d\d):(\d\d)$/.exec(String(v || s.default || "00:00")), at = m ? Number(m[1]) * 60 + Number(m[2]) : 0, t = (at + by + 1440) % 1440;
      onChange(`${String(Math.floor(t / 60)).padStart(2, "0")}:${String(t % 60).padStart(2, "0")}`);
    };
    control = <div style={{ display: "flex", gap: 8, alignItems: "center" }}><input id={id} className="x-input" type="time" value={String(v ?? "")} disabled={!editable} onChange={e => onChange(e.target.value)} style={{ maxWidth: 160 }} />
      {editable && <><Button variant="secondary" sm aria-label="30 minutes earlier" onClick={() => step(-30)}>▼</Button><Button variant="secondary" sm aria-label="30 minutes later" onClick={() => step(30)}>▲</Button></>}</div>;
  } else if (s.kind === "readonly") {
    control = <div id={id} aria-label={s.label} style={{ fontWeight: 500 }}>{String(v ?? "")}</div>;
  } else if (s.kind === "tz") {
    control = <input id={id} className="x-input" list="tz-list" value={String(v ?? "")} disabled={!editable} onChange={e => onChange(e.target.value)} style={{ maxWidth: 260 }} />;
  } else if (s.key === "inventory.low_stock_cases" && s.min != null && s.max != null) {   // a short fixed range: a selector (whole cases only)
    const lo = s.min, hi = s.max;
    control = <select id={id} className="x-input" data-testid="low-stock-select" value={v === undefined || v === null ? "" : String(v)} disabled={!editable} onChange={e => onChange(Number(e.target.value))} style={{ maxWidth: 200 }}>
      {Array.from({ length: hi - lo + 1 }, (_, i) => lo + i).map(n => <option key={n} value={n}>{n} cases</option>)}</select>;
  } else {
    control = <input id={id} className="x-input" type="number" inputMode="decimal" min={s.min ?? undefined} max={s.max ?? undefined} value={v === undefined || v === null ? "" : String(v)} disabled={!editable}
      onChange={e => onChange(e.target.value === "" ? null : Number(e.target.value))} style={{ maxWidth: 160 }} />;
  }
  return (
    <div style={{ display: "grid", gap: 4, borderLeft: dirty ? "3px solid #1f5a2c" : "3px solid transparent", paddingLeft: 10 }}>
      <div style={{ display: "flex", alignItems: "center", flexWrap: "wrap" }}>
      <label htmlFor={s.kind === "readonly" ? undefined : id} style={{ fontWeight: 600 }}>{s.label}{!s.applied && <span style={{ marginLeft: 8 }}><Badge tone="">Not applied yet</Badge></span>}{s.proposed && <span style={{ marginLeft: 8 }}><Badge tone="warn">Proposed - not confirmed</Badge></span>}</label>
        {s.isDefault && s.kind !== "readonly" && <span style={{ marginLeft: 8 }} data-testid={`default-${s.key}`}><Badge tone="">Default - never saved</Badge></span>}
      </div>
      {control}
      <span className="muted small">{s.help}{s.min != null && s.max != null ? ` (${s.min}–${s.max})` : ""}</span>
      {s.kind === "tz" && <datalist id="tz-list"><option value="Asia/Kolkata" /></datalist>}
    </div>
  );
}
