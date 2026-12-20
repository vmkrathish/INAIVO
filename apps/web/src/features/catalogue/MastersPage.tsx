import { useState, type CSSProperties } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { MasterOut } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { Badge, Button, Card, ConfirmDialog, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, SearchBox, Segmented, SelectField, SkeletonRows, TextareaField, useToast, Banner } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { brandTint, categoryTint } from "../../lib/tag-colors.ts";

type M = z.infer<typeof MasterOut>;
const KIND = {
  categories: { title: "Categories", one: "category", icon: "tag", text: "Group products so they are easy to find and filter." },
  brands: { title: "Brands", one: "brand", icon: "award", text: "The brand names on your products. A brand decides the Manufacturer of its products and is the default Category suggested for a new product." },
  manufacturers: { title: "Manufacturers", one: "manufacturer", icon: "factory", text: "The companies that make the products you distribute." },
} as const;

export function MastersPage({ kind }: { kind: keyof typeof KIND }) {
  const k = KIND[kind], can = useCan(), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["masters", kind], queryFn: () => api(`/masters/${kind}`, {}, z.array(MasterOut)), enabled: can("product:write") });
  const makers = useQuery({ queryKey: ["masters", "manufacturers"], queryFn: () => api("/masters/manufacturers", {}, z.array(MasterOut)), enabled: kind === "brands" && can("product:write") });
  const cats = useQuery({ queryKey: ["masters", "categories"], queryFn: () => api("/masters/categories", {}, z.array(MasterOut)), enabled: kind === "brands" && can("product:write") });
  const [edit, setEdit] = useState<M | "new" | null>(null), [search, setSearch] = useState(""), [state, setState] = useState<"ALL" | "ACTIVE" | "INACTIVE">("ALL");
  const [name, setName] = useState(""), [desc, setDesc] = useState(""), [maker, setMaker] = useState(""), [cat, setCat] = useState(""), [active, setActive] = useState(true);
  const open = (m: M | "new") => { setEdit(m); setName(m === "new" ? "" : m.name); setDesc(m === "new" ? "" : m.description ?? ""); setMaker(m === "new" ? "" : m.manufacturerId ?? ""); setCat(m === "new" ? "" : m.categoryId ?? ""); setActive(m === "new" ? true : m.active); };
  const save = useMutation({
    mutationFn: () => { const body = JSON.stringify({ name, description: desc || null, manufacturerId: maker || null, ...(kind === "brands" ? { categoryId: cat || null } : {}), active }); return edit === "new" ? api(`/masters/${kind}`, { method: "POST", body }, MasterOut) : api(`/masters/${kind}/${(edit as M).id}`, { method: "PUT", body }, MasterOut); },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["masters"] }); toast.success(edit === "new" ? `${k.one[0].toUpperCase()}${k.one.slice(1)} added.` : "Saved."); setEdit(null); },
  });
  const [confirmOff, setConfirmOff] = useState<{ row: M; fromDialog: boolean } | null>(null);
  const toggle = useMutation({
    mutationFn: ({ row, next }: { row: M; next: boolean }) => api(`/masters/${kind}/${row.id}`, { method: "PUT", body: JSON.stringify({ name: row.name, description: row.description ?? null, manufacturerId: row.manufacturerId ?? null, ...(kind === "brands" ? { categoryId: row.categoryId ?? null } : {}), active: next }) }, MasterOut),
    onSuccess: (_d, v) => { qc.invalidateQueries({ queryKey: ["masters"] }); setConfirmOff(null); toast.success(v.next ? `${v.row.name} activated. It can be used for new assignments again.` : `${v.row.name} deactivated. It is no longer available for new assignments; existing products and records are unchanged.`); },
    onError: e => { setConfirmOff(null); toast.error(errorText(e)); },
  });
  const pendingId = toggle.isPending ? toggle.variables?.row.id : undefined;
  // a brand whose category or manufacturer is inactive can no longer be given to new products (the server enforces this too)
  const blockedBy = (r: M) => kind !== "brands" || !r.active ? [] : [...(r.categoryId && cats.data?.find(c => c.id === r.categoryId && !c.active) ? ["Category"] : []), ...(r.manufacturerId && makers.data?.find(m => m.id === r.manufacturerId && !m.active) ? ["Manufacturer"] : [])];
  const all = q.data ?? [], nActive = all.filter(r => r.active).length, maxCount = Math.max(1, ...all.map(r => r.productCount));
  const rows = all.filter(r => (!search || r.name.toLowerCase().includes(search.toLowerCase())) && (state === "ALL" || (state === "ACTIVE") === r.active));
  const tintOf = (r: M) => kind === "brands" ? brandTint(r.name) : kind === "categories" ? categoryTint(r.name) : null;
  return (
    <>
      <PageHeader title={k.title} subtitle={k.text} actions={can("master:write") && <Button icon="plus" onClick={() => open("new")}>Add {k.one}</Button>} />
      <Card>
        {q.data && <div className="x-msum" aria-label="Summary"><span><b>{all.length}</b> {all.length === 1 ? k.one : k.title.toLowerCase()}</span><span className="ok"><b>{nActive}</b> active</span><span><b>{all.length - nActive}</b> inactive</span></div>}
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder={`Search ${k.title.toLowerCase()}`} />
          <Segmented className="x-seg--solid" value={state} onChange={setState} options={[{ value: "ALL", label: "All" }, { value: "ACTIVE", label: "Active" }, { value: "INACTIVE", label: "Inactive" }]} /></div>
        {q.isLoading ? <SkeletonRows rows={4} onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon={k.icon} title={search ? "Nothing matches" : `No ${k.title.toLowerCase()} yet`} action={!search && can("master:write") ? <Button icon="plus" onClick={() => open("new")}>Add {k.one}</Button> : undefined}>{search ? "Try a different search." : k.text}</EmptyState> : (
          <ul className="x-mlist" aria-label={k.title}>
            {rows.map(r => { const t = tintOf(r); return (
              <li key={r.id} className={`x-mrow${r.active ? "" : " off"}`} data-testid="master-row" style={t ? ({ "--m-accent": t.accent, "--m-bg": t.bg, "--m-fg": t.fg } as CSSProperties) : undefined}>
                <span className="x-mrow-ic" aria-hidden="true"><Icon name={k.icon} /></span>
                <div className="x-mrow-main">
                  <div className="x-mrow-title"><span className="x-mrow-name">{r.name}</span>{r.active ? <Badge tone="success">Active</Badge> : <Badge>Inactive</Badge>}{blockedBy(r).map(b => <Badge key={b} tone="warn">{b} inactive</Badge>)}</div>
                  {!r.active && <p className="x-mrow-desc muted small">Not available for new assignments. Existing products keep it.</p>}
                  {blockedBy(r).length > 0 && <p className="x-mrow-desc muted small">New products cannot use this brand until its {blockedBy(r).join(" and ").toLowerCase()} is active again.</p>}
                  {kind === "brands" && <div className="x-mrow-meta"><span><Icon name="tag" />Category: <b>{r.category ?? <Badge tone="warn">Not set</Badge>}</b></span><span><Icon name="factory" />Manufacturer: <b>{r.manufacturer ?? <Badge tone="warn">Not set</Badge>}</b></span></div>}
                  {kind === "categories" && <p className="x-mrow-desc">{r.description || <span className="muted">No description</span>}</p>}
                </div>
                <div className="x-mrow-count" title={`${r.productCount} product${r.productCount === 1 ? "" : "s"}`}>
                  <span><b>{r.productCount}</b> {r.productCount === 1 ? "product" : "products"}</span>
                  <span className="x-mbar" aria-hidden="true"><i style={{ width: `${r.productCount ? Math.max(6, (r.productCount / maxCount) * 100) : 0}%` }} /></span>
                </div>
                {can("master:write") && <div className="x-row-actions"><Button sm variant="secondary" icon="edit" aria-label={`Edit ${r.name}`} onClick={() => open(r)}>Edit</Button>
                  {can("master:deactivate") && <Button sm variant="secondary" aria-label={`${r.active ? "Deactivate" : "Activate"} ${r.name}`} loading={pendingId === r.id} disabled={toggle.isPending} onClick={() => r.active ? setConfirmOff({ row: r, fromDialog: false }) : toggle.mutate({ row: r, next: true })}>{r.active ? "Deactivate" : "Activate"}</Button>}</div>}
              </li>); })}
          </ul>)}
      </Card>
      {edit && <Modal title={edit === "new" ? `Add ${k.one}` : `Edit ${k.one}`} onClose={() => setEdit(null)} footer={<><Button variant="secondary" onClick={() => setEdit(null)}>Cancel</Button><Button loading={save.isPending} disabled={!name.trim() || (kind === "brands" && (!cat || !maker))} onClick={() => edit !== "new" && edit.active && !active ? setConfirmOff({ row: edit, fromDialog: true }) : save.mutate()}>Save</Button></>}>
        <div style={{ display: "grid", gap: 14 }}>
          <Field label="Name" required value={name} onChange={e => setName(e.target.value)} />
          {kind === "categories" && <TextareaField label="Description" value={desc} onChange={e => setDesc(e.target.value)} />}
          {kind === "brands" && <SelectField label="Category" required placeholder="Select a category" value={cat} onChange={e => setCat(e.target.value)} options={(cats.data ?? []).filter(c => c.active || c.id === cat).map(c => ({ value: c.id, label: c.name }))} />}
          {kind === "brands" && <SelectField label="Manufacturer" required placeholder="Select a manufacturer" value={maker} onChange={e => setMaker(e.target.value)} options={(makers.data ?? []).filter(m => m.active || m.id === maker).map(m => ({ value: m.id, label: m.name }))} />}
          {kind === "brands" && <Banner tone="info">Every product of this brand takes this Manufacturer automatically; the Category is only the default suggested when a new product is added. A product keeps the category it has{edit !== "new" && edit && edit.productCount > 0 ? `. Saving a changed Manufacturer updates the ${edit.productCount} product${edit.productCount === 1 ? "" : "s"} using it (prices, stock and images are untouched)` : ""}.</Banner>}
          {can("master:deactivate") && <label className="x-check"><input type="checkbox" checked={active} onChange={e => setActive(e.target.checked)} /><span>Active <span className="muted small">(an inactive {k.one} cannot be chosen for new products; existing products keep it)</span></span></label>}
          {save.error && <Banner tone="danger">{errorText(save.error)}</Banner>}
        </div>
      </Modal>}
      {confirmOff && <ConfirmDialog title={`Deactivate this ${k.one}?`} confirmLabel="Deactivate" danger busy={toggle.isPending || save.isPending} onClose={() => setConfirmOff(null)} onConfirm={() => { if (confirmOff.fromDialog) { save.mutate(); setConfirmOff(null); } else toggle.mutate({ row: confirmOff.row, next: false }); }}>
        <p>Are you sure you want to deactivate <b>{confirmOff.row.name}</b>? It will no longer be available for new assignments. Existing products and historical records will remain unchanged. You can activate it again at any time.</p>
      </ConfirmDialog>}
    </>
  );
}
