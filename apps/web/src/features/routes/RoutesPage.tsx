import { useEffect, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { RouteCustomer, RouteDetail, RouteRow, UserPage, Vehicle } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { Icon } from "../../components/Icon.tsx";
import { Badge, Banner, Button, Card, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";

const RT = "routes";

/** Delivery routes: who runs them, with which vehicle, and the ordered stops. Admin manages; office staff view; a salesman sees only his own route. */
export function RoutesPage() {
  const can = useCan(), manage = can("route:manage"), role = useAuth(s => s.user?.role);
  const [edit, setEdit] = useState<RouteRow | "new" | null>(null), [open, setOpen] = useState<string | null>(null);
  const q = useQuery({ queryKey: [RT, "list"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 5_000, refetchOnWindowFocus: true });
  const rows = q.data ?? [];
  return (
    <>
      <PageHeader title={role === "SALESMAN" ? "My Route" : "Routes"} subtitle={role === "SALESMAN" ? "The route you are assigned to and its stops, in order." : "Delivery routes with their vehicle, salesman and ordered stops."}
        actions={manage ? <Button icon="plus" onClick={() => setEdit("new")}>New route</Button> : undefined} />
      <Card>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? (
          <EmptyState icon="map" title={role === "SALESMAN" ? "No route assigned yet" : "No routes yet"} action={manage ? <Button icon="plus" onClick={() => setEdit("new")}>Create the first route</Button> : undefined}>
            {role === "SALESMAN" ? "The agency will assign you a route." : "Create a route, then add its stops and assign a vehicle and a salesman."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards x-table--rich" aria-label="Routes"><thead><tr><th>Code</th><th>Route</th><th>Vehicle</th>{role !== "SALESMAN" && <th>Salesman</th>}<th className="num">Stops</th>{role !== "SALESMAN" && <th className="num">Customers</th>}<th>Status</th><th /></tr></thead><tbody>
            {rows.map(r => (
              <tr key={r.id}>
                <td data-label="Code">{r.code ? <span className="x-code">{r.code}</span> : "—"}</td>
                <td className="lead"><button className="name x-linkbtn" onClick={() => setOpen(r.id)}>{r.name}</button>{r.description && <div className="muted small">{r.description}</div>}</td>
                <td data-label="Vehicle">{r.vehicleName ? <span className="x-person"><Icon name="truck" />{r.vehicleName}</span> : <span className="muted">—</span>}</td>
                {role !== "SALESMAN" && <td data-label="Salesman">{r.salesmanNames.length ? r.salesmanNames.map(n => <span key={n} className="x-person"><Icon name="user" />{n}</span>) : <span className="muted">—</span>}</td>}
                <td className="num" data-label="Stops">{r.stopCount}</td>
                {role !== "SALESMAN" && <td className="num" data-label="Customers">{r.customerCount}</td>}
                <td data-label="Status"><Badge tone={r.active ? "success" : ""}>{r.active ? "Active" : "Inactive"}</Badge></td>
                <td className="num"><span className="x-row-actions"><Button sm variant="secondary" icon="eye" onClick={() => setOpen(r.id)}>View</Button>{manage && <Button sm variant="secondary" icon="edit" onClick={() => setEdit(r)}>Edit</Button>}</span></td>
              </tr>))}
          </tbody></table></div>)}
      </Card>
      {edit && <RouteForm route={edit === "new" ? null : edit} onClose={() => setEdit(null)} />}
      {open && <RouteView id={open} manage={manage} role={role} onClose={() => setOpen(null)} />}
    </>
  );
}

function useRefreshRoutes() { const qc = useQueryClient(); return () => qc.invalidateQueries({ queryKey: [RT] }); }

function RouteForm({ route, onClose }: { route: RouteRow | null; onClose: () => void }) {
  const toast = useToast(), refresh = useRefreshRoutes();
  const [name, setName] = useState(route?.name ?? ""), [code, setCode] = useState(route?.code ?? ""), [desc, setDesc] = useState(route?.description ?? ""), [vehicle, setVehicle] = useState(route?.vehicleId ?? ""), [resp, setResp] = useState(route?.responsibleUserId ?? ""), [active, setActive] = useState(route?.active ?? true), [err, setErr] = useState("");
  const vehicles = useQuery({ queryKey: [RT, "vehicles"], queryFn: () => api("/inventory/vehicles", {}, z.array(Vehicle)), staleTime: 30_000 });
  const staff = useQuery({ queryKey: [RT, "staff"], queryFn: async () => [...(await api("/users?role=OFFICE_STAFF&status=ACTIVE&limit=200", {}, UserPage)).items, ...(await api("/users?role=SALESMAN&status=ACTIVE&limit=200", {}, UserPage)).items], staleTime: 30_000 });
  const codeOk = /^[A-Za-z0-9][A-Za-z0-9_-]{1,29}$/.test(code.trim()), ok = name.trim().length >= 2 && codeOk;
  const save = useMutation({
    mutationFn: () => {
      const body = { name: name.trim(), code: code.trim(), description: desc.trim() || null, vehicleId: vehicle || null, responsibleUserId: resp || null };
      return route ? api(`/routes/${route.id}`, { method: "PATCH", body: JSON.stringify({ ...body, active }) }, RouteDetail) : api("/routes", { method: "POST", body: JSON.stringify(body) }, RouteDetail);
    },
    onSuccess: () => { refresh(); toast.success(route ? "Route saved" : "Route created"); onClose(); }, onError: e => setErr(errorText(e)),
  });
  return (
    <Modal title={route ? `Edit ${route.name}` : "New route"} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={!ok || save.isPending} onClick={() => { setErr(""); save.mutate(); }}>Save</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Field label="Route name" required value={name} maxLength={150} onChange={e => setName(e.target.value)} />
        <Field label="Route code" required value={code} maxLength={30} onChange={e => setCode(e.target.value.toUpperCase())} help="Letters, numbers, dash or underscore. For example R004 or NORTH-1." error={code && !codeOk ? "Use 2 to 30 letters, numbers, dash or underscore" : undefined} />
        <TextareaField label="Description (optional)" value={desc} maxLength={500} onChange={e => setDesc(e.target.value)} />
        <SelectField label="Vehicle" value={vehicle} onChange={e => setVehicle(e.target.value)} placeholder="No vehicle" options={(vehicles.data ?? []).filter(v => v.active).map(v => ({ value: v.id, label: `${v.vehicleName} (${v.registrationNumber})` }))} />
        <SelectField label="Responsible staff member" value={resp} onChange={e => setResp(e.target.value)} placeholder="Nobody" options={(staff.data ?? []).map(u => ({ value: u.id, label: u.fullName }))} />
        {route && <label style={{ display: "flex", gap: 8, alignItems: "center" }}><input type="checkbox" checked={active} onChange={e => setActive(e.target.checked)} /> Active (inactive routes cannot be newly assigned)</label>}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

interface StopDraft { id?: string; name: string; area: string; notes: string; customerId: string }

function RouteView({ id, manage, role, onClose }: { id: string; manage: boolean; role?: string; onClose: () => void }) {
  const toast = useToast(), refresh = useRefreshRoutes(), staff = role !== "SALESMAN";
  const q = useQuery({ queryKey: [RT, "detail", id], queryFn: () => api(`/routes/${id}`, {}, RouteDetail) });
  const customers = useQuery({ queryKey: [RT, "customers", id], enabled: staff, queryFn: () => api(`/routes/${id}/customers`, {}, z.array(RouteCustomer)) });
  const men = useQuery({ queryKey: [RT, "salesmen"], enabled: manage, queryFn: () => api("/users?role=SALESMAN&status=ACTIVE&limit=200", {}, UserPage), staleTime: 30_000 });
  const [stops, setStops] = useState<StopDraft[]>([]), [dirty, setDirty] = useState(false), [pick, setPick] = useState(""), [err, setErr] = useState("");
  const d = q.data;
  useEffect(() => { if (d && !dirty) setStops(d.stops.map(s => ({ id: s.id, name: s.name, area: s.area ?? "", notes: s.notes ?? "", customerId: s.customerId ?? "" }))); }, [d, dirty]);
  const set = (i: number, patch: Partial<StopDraft>) => { setDirty(true); setStops(s => s.map((x, k) => (k === i ? { ...x, ...patch } : x))); };
  const move = (i: number, by: number) => { const j = i + by; if (j < 0 || j >= stops.length) return; setDirty(true); setStops(s => { const n = [...s]; [n[i], n[j]] = [n[j], n[i]]; return n; }); };
  const saveStops = useMutation({
    mutationFn: () => api(`/routes/${id}/stops`, { method: "PUT", body: JSON.stringify({ stops: stops.map(s => ({ id: s.id, name: s.name.trim(), area: s.area.trim() || null, notes: s.notes.trim() || null, customerId: s.customerId || null })) }) }, RouteDetail),
    onSuccess: () => { setDirty(false); refresh(); toast.success("Stops saved"); }, onError: e => setErr(errorText(e)),
  });
  const assign = useMutation({
    mutationFn: (salesmanId: string) => api(`/routes/${id}/salesman`, { method: "PUT", body: JSON.stringify({ salesmanId }) }, RouteDetail),
    onSuccess: () => { setPick(""); refresh(); toast.success("Salesman assigned"); }, onError: e => setErr(errorText(e)),
  });
  const unassign = useMutation({
    mutationFn: (salesmanId: string) => apiVoid(`/routes/${id}/salesman/${salesmanId}`, { method: "DELETE" }),
    onSuccess: () => { refresh(); toast.success("Salesman removed from this route"); }, onError: e => setErr(errorText(e)),
  });
  const stopsValid = stops.every(s => s.name.trim().length > 0);
  return (
    <Modal title={d ? `${d.name}${d.code ? ` · ${d.code}` : ""}` : "Route"} onClose={onClose} wide footer={<Button onClick={onClose}>Close</Button>}>
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError || !d ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <div style={{ display: "grid", gap: 16 }}>
          <div className="muted">{d.description ?? "No description"} · Vehicle: <b>{d.vehicleName ?? "none"}</b>{staff && <> · Responsible: <b>{d.responsibleName ?? "nobody"}</b></>} · <Badge tone={d.active ? "success" : ""}>{d.active ? "Active" : "Inactive"}</Badge></div>
          {staff && (
            <section aria-label="Salesmen">
              <h4 style={{ margin: "0 0 6px" }}>Salesman</h4>
              {d.salesmen.length === 0 ? <span className="muted small">No salesman assigned.</span> : d.salesmen.map(m => (
                <div key={m.id} style={{ display: "flex", gap: 8, alignItems: "center" }}><span>{m.fullName}{m.phone ? ` · ${m.phone}` : ""}</span>{manage && <Button sm variant="ghost" loading={unassign.isPending} onClick={() => unassign.mutate(m.id)}>Remove</Button>}</div>))}
              {manage && d.active && (
                <div style={{ display: "flex", gap: 8, alignItems: "end", marginTop: 8, flexWrap: "wrap" }}>
                  <SelectField label="Assign a salesman" value={pick} onChange={e => setPick(e.target.value)} placeholder="Choose a salesman" options={(men.data?.items ?? []).filter(u => !d.salesmen.some(m => m.id === u.id)).map(u => ({ value: u.id, label: u.fullName }))} />
                  <Button disabled={!pick} loading={assign.isPending} onClick={() => assign.mutate(pick)}>Assign</Button>
                </div>)}
              {manage && <small className="muted">A salesman works one route at a time: assigning him here replaces his previous route (the history is kept).</small>}
            </section>)}
          <section aria-label="Stops">
            <h4 style={{ margin: "0 0 6px" }}>Stops (in delivery order)</h4>
            {stops.length === 0 && <span className="muted small">No stops yet.</span>}
            <div style={{ display: "grid", gap: 8 }}>
              {stops.map((s, i) => manage ? (
                <div key={s.id ?? `n${i}`} style={{ display: "grid", gap: 6, padding: 10, border: "1px solid var(--line)", borderRadius: 10 }}>
                  <div style={{ display: "grid", gap: 8, gridTemplateColumns: "repeat(auto-fit,minmax(150px,1fr))" }}>
                    <Field label={`Stop ${i + 1} name`} value={s.name} maxLength={150} onChange={e => set(i, { name: e.target.value })} />
                    <Field label="Area" value={s.area} maxLength={150} onChange={e => set(i, { area: e.target.value })} />
                    <SelectField label="Customer (optional)" value={s.customerId} onChange={e => { const c = (customers.data ?? []).find(x => x.id === e.target.value); set(i, { customerId: e.target.value, ...(c && !s.name.trim() ? { name: c.shopName } : {}) }); }} placeholder="Not a specific shop" options={(customers.data ?? []).map(c => ({ value: c.id, label: `${c.shopName} · ${c.city}` }))} />
                  </div>
                  <div style={{ display: "flex", gap: 6 }}><Button sm variant="ghost" disabled={i === 0} aria-label={`Move stop ${i + 1} up`} onClick={() => move(i, -1)}>Move up</Button><Button sm variant="ghost" disabled={i === stops.length - 1} aria-label={`Move stop ${i + 1} down`} onClick={() => move(i, 1)}>Move down</Button><Button sm variant="ghost" onClick={() => { setDirty(true); setStops(x => x.filter((_, k) => k !== i)); }}>Remove</Button></div>
                </div>
              ) : (
                <div key={s.id ?? i} style={{ padding: 10, border: "1px solid var(--line)", borderRadius: 10 }}><b>{i + 1}. {s.name}</b>{s.area && <span className="muted"> · {s.area}</span>}{d.stops[i]?.address && <div className="muted small">{d.stops[i]?.address}</div>}{s.notes && <div className="muted small">{s.notes}</div>}</div>))}
            </div>
            {manage && <div style={{ display: "flex", gap: 8, marginTop: 8 }}><Button sm variant="secondary" icon="plus" onClick={() => { setDirty(true); setStops(s => [...s, { name: "", area: "", notes: "", customerId: "" }]); }}>Add stop</Button><Button sm disabled={!dirty || !stopsValid || saveStops.isPending} loading={saveStops.isPending} onClick={() => { setErr(""); saveStops.mutate(); }}>Save stops</Button></div>}
          </section>
          {staff && (
            <section aria-label="Customers">
              <h4 style={{ margin: "0 0 6px" }}>Customers on this route</h4>
              {customers.isLoading ? <SkeletonRows /> : (customers.data ?? []).length === 0 ? <span className="muted small">No customers are assigned to this route. Set a customer’s route when creating or editing the customer.</span> :
                <ul style={{ margin: 0, paddingLeft: 18 }}>{(customers.data ?? []).map(c => <li key={c.id}><b>{c.shopName}</b> · {c.address}, {c.city} {c.postalCode}{c.latitude == null && <span className="muted small"> (location not on map)</span>}</li>)}</ul>}
            </section>)}
          {!manage && staff && <Banner tone="info">Only an administrator can change routes. You can view them here.</Banner>}
          {err && <small className="x-err" role="alert">{err}</small>}
        </div>)}
    </Modal>
  );
}
