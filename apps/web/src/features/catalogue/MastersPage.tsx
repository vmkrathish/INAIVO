import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { MasterOut } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { Badge, Button, Card, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, SearchBox, SelectField, SkeletonRows, TextareaField, useToast, Banner } from "../../components/ui.tsx";

type M = z.infer<typeof MasterOut>;
const KIND = {
  categories: { title: "Categories", one: "category", icon: "tag", text: "Group products so they are easy to find and filter." },
  brands: { title: "Brands", one: "brand", icon: "award", text: "The brand names on your products. A brand decides the Category and Manufacturer of every product that uses it." },
  manufacturers: { title: "Manufacturers", one: "manufacturer", icon: "factory", text: "The companies that make the products you distribute." },
} as const;

export function MastersPage({ kind }: { kind: keyof typeof KIND }) {
  const k = KIND[kind], can = useCan(), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["masters", kind], queryFn: () => api(`/masters/${kind}`, {}, z.array(MasterOut)), enabled: can("product:write") });
  const makers = useQuery({ queryKey: ["masters", "manufacturers"], queryFn: () => api("/masters/manufacturers", {}, z.array(MasterOut)), enabled: kind === "brands" && can("product:write") });
  const cats = useQuery({ queryKey: ["masters", "categories"], queryFn: () => api("/masters/categories", {}, z.array(MasterOut)), enabled: kind === "brands" && can("product:write") });
  const [edit, setEdit] = useState<M | "new" | null>(null), [search, setSearch] = useState("");
  const [name, setName] = useState(""), [desc, setDesc] = useState(""), [maker, setMaker] = useState(""), [cat, setCat] = useState(""), [active, setActive] = useState(true);
  const open = (m: M | "new") => { setEdit(m); setName(m === "new" ? "" : m.name); setDesc(m === "new" ? "" : m.description ?? ""); setMaker(m === "new" ? "" : m.manufacturerId ?? ""); setCat(m === "new" ? "" : m.categoryId ?? ""); setActive(m === "new" ? true : m.active); };
  const save = useMutation({
    mutationFn: () => { const body = JSON.stringify({ name, description: desc || null, manufacturerId: maker || null, ...(kind === "brands" ? { categoryId: cat || null } : {}), active }); return edit === "new" ? api(`/masters/${kind}`, { method: "POST", body }, MasterOut) : api(`/masters/${kind}/${(edit as M).id}`, { method: "PUT", body }, MasterOut); },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["masters"] }); toast.success(edit === "new" ? `${k.one[0].toUpperCase()}${k.one.slice(1)} added.` : "Saved."); setEdit(null); },
  });
  const rows = (q.data ?? []).filter(r => !search || r.name.toLowerCase().includes(search.toLowerCase()));
  return (
    <>
      <PageHeader title={k.title} subtitle={k.text} actions={can("master:write") && <Button icon="plus" onClick={() => open("new")}>Add {k.one}</Button>} />
      <Card>
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder={`Search ${k.title.toLowerCase()}`} /></div>
        {q.isLoading ? <SkeletonRows rows={4} onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon={k.icon} title={search ? "Nothing matches" : `No ${k.title.toLowerCase()} yet`} action={!search && can("master:write") ? <Button icon="plus" onClick={() => open("new")}>Add {k.one}</Button> : undefined}>{search ? "Try a different search." : k.text}</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Name</th>{kind === "brands" && <th>Category</th>}{kind === "brands" && <th>Manufacturer</th>}{kind === "categories" && <th>Description</th>}<th className="num">Products</th><th>Status</th><th /></tr></thead><tbody>
            {rows.map(r => <tr key={r.id}><td className="lead name">{r.name}</td>{kind === "brands" && <td data-label="Category">{r.category ?? <Badge tone="warn">Not set</Badge>}</td>}{kind === "brands" && <td data-label="Manufacturer">{r.manufacturer ?? <Badge tone="warn">Not set</Badge>}</td>}{kind === "categories" && <td data-label="Description" className="muted">{r.description ?? "—"}</td>}
              <td className="num" data-label="Products">{r.productCount}</td><td data-label="Status">{r.active ? <Badge tone="success">Active</Badge> : <Badge>Inactive</Badge>}</td><td data-label="">{can("master:write") && <Button sm variant="secondary" onClick={() => open(r)}>Edit</Button>}</td></tr>)}
          </tbody></table></div>)}
      </Card>
      {edit && <Modal title={edit === "new" ? `Add ${k.one}` : `Edit ${k.one}`} onClose={() => setEdit(null)} footer={<><Button variant="secondary" onClick={() => setEdit(null)}>Cancel</Button><Button loading={save.isPending} disabled={!name.trim() || (kind === "brands" && (!cat || !maker))} onClick={() => save.mutate()}>Save</Button></>}>
        <div style={{ display: "grid", gap: 14 }}>
          <Field label="Name" required value={name} onChange={e => setName(e.target.value)} />
          {kind === "categories" && <TextareaField label="Description" value={desc} onChange={e => setDesc(e.target.value)} />}
          {kind === "brands" && <SelectField label="Category" required placeholder="Select a category" value={cat} onChange={e => setCat(e.target.value)} options={(cats.data ?? []).filter(c => c.active || c.id === cat).map(c => ({ value: c.id, label: c.name }))} />}
          {kind === "brands" && <SelectField label="Manufacturer" required placeholder="Select a manufacturer" value={maker} onChange={e => setMaker(e.target.value)} options={(makers.data ?? []).filter(m => m.active || m.id === maker).map(m => ({ value: m.id, label: m.name }))} />}
          {kind === "brands" && <Banner tone="info">Every product of this brand takes this Category and Manufacturer automatically{edit !== "new" && edit && edit.productCount > 0 ? `. Saving a change updates the ${edit.productCount} product${edit.productCount === 1 ? "" : "s"} using it (prices, stock and images are untouched)` : ""}.</Banner>}
          <label className="x-check"><input type="checkbox" checked={active} onChange={e => setActive(e.target.checked)} /><span>Active <span className="muted small">(inactive ones cannot be chosen for new products)</span></span></label>
          {save.error && <Banner tone="danger">{errorText(save.error)}</Banner>}
        </div>
      </Modal>}
    </>
  );
}
