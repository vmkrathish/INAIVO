import { mixedText, describe } from "../../lib/qty.ts";
import { useState } from "react";
import { Link } from "react-router-dom";
import { useMutation, useQueries, useQuery } from "@tanstack/react-query";
import { Load, LoadList, ProductStock, StockList, UserPage, Vehicle } from "@inaivo/contracts";
import { z } from "zod";
import { api, apiVoid } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Icon } from "../../components/Icon.tsx";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, Pager, Segmented, SelectField, SkeletonRows, StatusBadge, TextareaField, useToast } from "../../components/ui.tsx";
import { Availability, emptyLine, INV, Line, LinesEditor, linesInvalid, linesToItems, live, pieces, Qty, StockBadge, useApprovedProducts, useInventoryRefresh } from "./shared.tsx";

const LIMIT = 25;

export function VehiclesPage() {
  const can = useCan(), manage = can("vehicle:manage"), write = can("inventory:write");
  const [tab, setTab] = useState<"vehicles" | "loads">("vehicles");
  const [adding, setAdding] = useState(false), [assign, setAssign] = useState<Vehicle | null>(null), [stock, setStock] = useState<Vehicle | null>(null), [loading, setLoading] = useState<{ v: Vehicle; direction: "LOAD" | "UNLOAD" } | null>(null);
  const vq = useQuery({ queryKey: [INV, "vehicles"], queryFn: () => api("/inventory/vehicles", {}, z.array(Vehicle)), ...live });
  const pendingLoads = useQuery({ queryKey: [INV, "loads", "count"], queryFn: () => api("/inventory/loads?status=PENDING&limit=1", {}, LoadList), ...live });
  const waiting = pendingLoads.data?.total ?? 0;
  return (
    <>
      <PageHeader title="Vehicles & Loading" subtitle="Each vehicle is a mobile godown. Stock moves between the godown and a vehicle only through an approved loading or unloading."
        actions={<span style={{ display: "inline-flex", gap: 8, flexWrap: "wrap" }}>{manage && <Button icon="plus" onClick={() => setAdding(true)}>Add vehicle</Button>}</span>} />
      <div style={{ marginBottom: 14 }}><Segmented value={tab} onChange={setTab} options={[{ value: "vehicles", label: "Vehicles" }, { value: "loads", label: "Loading requests", count: waiting }]} /></div>
      {tab === "vehicles" ? (
        <Card>
          {vq.isLoading ? <SkeletonRows onRetry={() => vq.refetch()} /> : vq.isError ? <ErrorState error={vq.error} onRetry={() => vq.refetch()} /> : (vq.data ?? []).length === 0 ? (
            <EmptyState icon="truck" title="No vehicles yet" action={manage ? <Button icon="plus" onClick={() => setAdding(true)}>Add the first vehicle</Button> : undefined}>Add a vehicle, assign a salesman, then load stock onto it.</EmptyState>
          ) : (
            <div className="x-table-wrap"><table className="x-table cards x-table--rich" aria-label="Vehicles"><thead><tr><th>Vehicle</th><th>Registration</th><th>Salesman</th><th className="num">Products</th><th className="num">On board</th><th>Status</th><th /></tr></thead><tbody>
              {vq.data!.map(v => (
                <tr key={v.id}>
                  <td className="lead"><div className="x-veh"><span className="x-veh-ic" aria-hidden="true"><Icon name="truck" /></span><span className="name">{v.vehicleName}</span></div></td><td data-label="Registration"><span className="x-plate">{v.registrationNumber}</span></td>
                  <td data-label="Salesman">{v.salesmen?.length ? <span style={{ display: "inline-flex", gap: 8, flexWrap: "wrap" }}>{v.salesmen.map(s => <span key={s.id} className="x-person"><Icon name="user" />{s.name}</span>)}</span> : v.salesmanName ? <span className="x-person"><Icon name="user" />{v.salesmanName}</span> : <Badge tone="warn">Not assigned</Badge>}</td>
                  <td className="num" data-label="Products">{v.productCount}</td><td className="num strong" data-label="On board">{mixedText(v.cases, v.loosePieces, v.totalPieces)}</td>
                  <td data-label="Status">{v.active ? <Badge tone="success">Active</Badge> : <Badge>Inactive</Badge>}</td>
                  <td className="num"><span style={{ display: "inline-flex", gap: 6, flexWrap: "wrap", justifyContent: "flex-end" }}>
                    <Button sm variant="secondary" onClick={() => setStock(v)}>Stock</Button>
                    {v.salesmen && <Link className="x-btn secondary sm" to={`/vehicles/${v.id}/history`}>History</Link>}
                    {write && v.active && v.salesmanId && <Button sm variant="secondary" onClick={() => setLoading({ v, direction: "LOAD" })}>Load</Button>}
                    {write && v.active && v.salesmanId && v.totalPieces > 0 && <Button sm variant="secondary" onClick={() => setLoading({ v, direction: "UNLOAD" })}>Unload</Button>}
                    {manage && <Button sm variant="secondary" icon="user" onClick={() => setAssign(v)}>{v.salesmen ? "Assign salesmen" : v.salesmanId ? "Change salesman" : "Assign salesman"}</Button>}
                  </span></td>
                </tr>))}
            </tbody></table></div>)}
        </Card>
      ) : <LoadsTab />}
      {adding && <AddVehicle onClose={() => setAdding(false)} />}
      {assign && (assign.salesmen ? <AssignSalesmen vehicle={assign} onClose={() => setAssign(null)} /> : <AssignSalesman vehicle={assign} onClose={() => setAssign(null)} />)}
      {stock && <VehicleStock vehicle={stock} onClose={() => setStock(null)} />}
      {loading && <NewLoad vehicle={loading.v} direction={loading.direction} onClose={() => setLoading(null)} />}
    </>
  );
}

function AddVehicle({ onClose }: { onClose: () => void }) {
  const [reg, setReg] = useState(""), [name, setName] = useState(""), [err, setErr] = useState(""), toast = useToast(), refresh = useInventoryRefresh();
  const save = useMutation({
    mutationFn: () => api("/inventory/vehicles", { method: "POST", body: JSON.stringify({ registrationNumber: reg, vehicleName: name }) }, Vehicle),
    onSuccess: v => { refresh(); toast.success(`${v.vehicleName} added`); onClose(); }, onError: e => setErr(errorText(e)),
  });
  const ok = reg.trim().length >= 3 && name.trim().length >= 1;
  return (
    <Modal title="Add vehicle" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={!ok} onClick={() => { setErr(""); save.mutate(); }}>Add vehicle</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Field label="Vehicle name" required value={name} maxLength={80} onChange={e => setName(e.target.value)} placeholder="For example, Tempo 1" />
        <Field label="Registration number" required value={reg} maxLength={30} onChange={e => setReg(e.target.value)} placeholder="TN 30 AB 1234" />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

function AssignSalesmen({ vehicle, onClose }: { vehicle: Vehicle; onClose: () => void }) {
  const toast = useToast(), refresh = useInventoryRefresh(), [err, setErr] = useState("");
  const before = (vehicle.salesmen ?? []).map(s => s.id), [picked, setPicked] = useState<string[]>(before);
  const men = useQuery({ queryKey: [INV, "salesmen"], queryFn: () => api("/users?role=SALESMAN&status=ACTIVE&limit=200", {}, UserPage), staleTime: 30_000 });
  const save = useMutation({
    mutationFn: () => api(`/inventory/vehicles/${vehicle.id}/salesmen`, { method: "PUT", body: JSON.stringify({ salesmanIds: picked }) }, Vehicle),
    onSuccess: () => { refresh(); toast.success("Assignment saved"); onClose(); }, onError: e => setErr(errorText(e)),
  });
  const same = picked.length === before.length && before.every(id => picked.includes(id));
  return (
    <Modal title={`Salesmen for ${vehicle.vehicleName}`} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={same} onClick={() => { setErr(""); save.mutate(); }}>Save assignment</Button></>}>
      <div style={{ display: "grid", gap: 10 }}>
        <p className="muted small">{picked.length} selected. A salesman can work on more than one vehicle.</p>
        {men.isLoading ? <SkeletonRows /> : (men.data?.items ?? []).map(u => (
          <label key={u.id} style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="checkbox" checked={picked.includes(u.id)} onChange={e => setPicked(p => e.target.checked ? [...p, u.id] : p.filter(x => x !== u.id))} />{u.fullName} · {u.phone}
          </label>))}
        {men.isError && <small className="x-err">The salesmen list could not be loaded.</small>}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

function AssignSalesman({ vehicle, onClose }: { vehicle: Vehicle; onClose: () => void }) {
  const toast = useToast(), refresh = useInventoryRefresh(), [pick, setPick] = useState(vehicle.salesmanId ?? ""), [err, setErr] = useState("");
  const men = useQuery({ queryKey: [INV, "salesmen"], queryFn: () => api("/users?role=SALESMAN&status=ACTIVE&limit=200", {}, UserPage), staleTime: 30_000 });
  const save = useMutation({
    mutationFn: () => api(`/inventory/vehicles/${vehicle.id}/salesman`, { method: "PUT", body: JSON.stringify({ salesmanId: pick }) }, Vehicle),
    onSuccess: () => { refresh(); toast.success("Salesman assigned"); onClose(); }, onError: e => setErr(errorText(e)),
  });
  const clear = useMutation({
    mutationFn: () => apiVoid(`/inventory/vehicles/${vehicle.id}/salesman`, { method: "DELETE" }),
    onSuccess: () => { refresh(); toast.success("Salesman removed from the vehicle"); onClose(); }, onError: e => setErr(errorText(e)),
  });
  return (
    <Modal title={`Salesman for ${vehicle.vehicleName}`} onClose={onClose} footer={<>{vehicle.salesmanId && <Button variant="danger-outline" loading={clear.isPending} onClick={() => clear.mutate()}>Remove salesman</Button>}<Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={!pick || pick === vehicle.salesmanId} onClick={() => { setErr(""); save.mutate(); }}>Assign</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <SelectField label="Salesman" value={pick} onChange={e => setPick(e.target.value)} placeholder={men.isLoading ? "Loading…" : "Choose a salesman"} options={(men.data?.items ?? []).map(u => ({ value: u.id, label: `${u.fullName} · ${u.phone}` }))} />
        {men.isError && <small className="x-err">The salesmen list could not be loaded.</small>}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

function VehicleStock({ vehicle, onClose }: { vehicle: Vehicle; onClose: () => void }) {
  const q = useQuery({ queryKey: [INV, "vehicle-stock", vehicle.id], queryFn: () => api(`/inventory/vehicles/${vehicle.id}/stock`, {}, StockList), ...live });
  return (
    <Modal title={`${vehicle.vehicleName} · ${vehicle.registrationNumber}`} onClose={onClose} wide footer={<Button onClick={onClose}>Close</Button>}>
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (q.data?.items ?? []).length === 0 ? <EmptyState icon="truck" title="Nothing on board">Load stock onto this vehicle to see it here.</EmptyState> : (
        <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th className="num">Stock</th><th className="num">Total</th><th>Status</th></tr></thead><tbody>
          {q.data!.items.map(r => <tr key={r.productId}><td className="lead">{r.productName}<div className="muted small">{r.productCode}</div></td><td className="num" data-label="Stock"><Qty cases={r.cases} loose={r.loosePieces} perCase={r.piecesPerCase} /></td><td className="num strong" data-label="Total">{describe(r.totalPieces, r.piecesPerCase)}</td><td data-label="Status"><StockBadge status={r.status} /></td></tr>)}
        </tbody></table></div>)}
    </Modal>
  );
}

function NewLoad({ vehicle, direction, onClose }: { vehicle: Vehicle; direction: "LOAD" | "UNLOAD"; onClose: () => void }) {
  const me = useAuth(s => s.user)!, toast = useToast(), refresh = useInventoryRefresh(), products = useApprovedProducts();
  const [lines, setLines] = useState<Line[]>([emptyLine()]), [notes, setNotes] = useState(""), [err, setErr] = useState("");
  const admin = me.role === "ADMIN", load = direction === "LOAD";
  const save = useMutation({
    mutationFn: (body: unknown) => api("/inventory/loads", { method: "POST", body: JSON.stringify(body) }, Load),
    onSuccess: r => { refresh(); toast.success(r.status === "APPROVED" ? `${r.loadNumber} done. Stock moved.` : `${r.loadNumber} sent for administrator approval.`); onClose(); },
    onError: e => { refresh(); setErr(errorText(e)); },
  });
  const ids = [...new Set(lines.map(l => l.productId).filter(Boolean))];
  const stock = useQueries({ queries: ids.map(id => ({ queryKey: [INV, "stock", "product", id], queryFn: () => api(`/inventory/stock/${id}`, {}, ProductStock), ...live })) });
  const avail: Availability = pid => {
    const i = ids.indexOf(pid), d = i >= 0 ? stock[i]?.data : undefined;
    if (!d) return stock[i]?.isError ? 0 : undefined;
    const row = load ? d.godown[0] : d.vehicles.find(r => r.locationId === vehicle.locationId || r.location === vehicle.vehicleName);
    return row ? Math.max(0, (load ? row.availablePieces : row.totalPieces) - row.pendingOutPieces) : 0;
  };
  const invalid = linesInvalid(lines, products.data ?? [], avail, products.isLoading);
  const submit = () => {
    setErr("");
    if (save.isPending || invalid) return;
    const built = linesToItems(lines, products.data ?? []);
    if ("error" in built) return setErr(built.error);
    save.mutate({ vehicleId: vehicle.id, direction, notes: notes.trim() || null, items: built.items });
  };
  return (
    <Modal title={`${load ? "Load onto" : "Unload from"} ${vehicle.vehicleName}`} onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={invalid} onClick={submit}>{admin ? (load ? "Load vehicle" : "Unload vehicle") : "Submit for approval"}</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        <Banner tone="info">{load ? "Stock leaves the godown and goes onto this vehicle" : "Stock leaves this vehicle and returns to the godown"}{admin ? " as soon as you confirm." : " once an administrator approves."} {vehicle.salesmanName && <>Salesman: <b>{vehicle.salesmanName}</b>.</>}</Banner>
        <LinesEditor lines={lines} onChange={setLines} available={avail} availableLabel={load ? "Available in godown" : "On this vehicle"} where={load ? "in the godown" : "on this vehicle"} />
        <TextareaField label="Notes (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

function LoadsTab() {
  const can = useCan(), toast = useToast(), refresh = useInventoryRefresh();
  const [status, setStatus] = useState<"PENDING" | "APPROVED" | "REJECTED" | "ALL">("PENDING"), [offset, setOffset] = useState(0), [open, setOpen] = useState<string | null>(null);
  const q = useQuery({ queryKey: [INV, "loads", status, offset], queryFn: () => api(`/inventory/loads?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status !== "ALL" ? { status } : {}) })}`, {}, LoadList), ...live });
  const rows = q.data?.items ?? [];
  return (
    <Card>
      <CardHead title="Loading requests" action={<Segmented value={status} onChange={s => { setStatus(s); setOffset(0); }} options={[{ value: "PENDING", label: "Waiting" }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }, { value: "ALL", label: "All" }]} />} />
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="truck" title="No loading requests here">{status === "PENDING" ? "Nothing is waiting for approval." : "Nothing to show."}</EmptyState> : (
        <div className="x-table-wrap"><table className="x-table cards" aria-label="Loading requests"><thead><tr><th>Reference</th><th>When</th><th>Type</th><th>Vehicle</th><th>Salesman</th><th className="num">Quantity</th><th>Requested by</th><th>Status</th></tr></thead><tbody>
          {rows.map(r => <tr key={r.id}><td className="lead"><button className="name x-linkbtn" onClick={() => setOpen(r.id)}>{r.loadNumber ?? "—"}</button></td><td data-label="When">{formatDateTime(r.loadDate)}</td><td data-label="Type">{r.direction === "LOAD" ? "Load" : "Unload"}</td>
            <td data-label="Vehicle">{r.vehicleName}<div className="muted small">{r.registrationNumber}</div></td><td data-label="Salesman">{r.salesmanName}</td><td className="num strong" data-label="Quantity">{mixedText(r.cases, r.loosePieces, r.totalPieces)}</td><td data-label="Requested by">{r.createdByName}</td><td data-label="Status"><StatusBadge status={r.status} /></td></tr>)}
        </tbody></table></div>)}
      {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      {open && <LoadDetail id={open} onClose={() => setOpen(null)} canApprove={can("inventory:approve")} onDone={m => { refresh(); toast.success(m); }} />}
    </Card>
  );
}

function LoadDetail({ id, onClose, canApprove, onDone }: { id: string; onClose: () => void; canApprove: boolean; onDone: (m: string) => void }) {
  const toast = useToast(), [reject, setReject] = useState(false), refresh = useInventoryRefresh();
  const q = useQuery({ queryKey: [INV, "load", id], queryFn: () => api(`/inventory/loads/${id}`, {}, Load), ...live });
  const decide = useMutation({
    mutationFn: (v: { approve: boolean; note?: string }) => api(`/inventory/loads/${id}/decision`, { method: "POST", body: JSON.stringify(v) }, Load),
    onSuccess: (r, v) => { setReject(false); onDone(v.approve ? `${r.loadNumber} approved. Stock moved.` : `${r.loadNumber} rejected.`); },
    onError: e => { refresh(); toast.error(errorText(e)); },
  });
  const d = q.data;
  return (
    <Modal title={d ? `${d.direction === "LOAD" ? "Loading" : "Unloading"} ${d.loadNumber}` : "Loading"} onClose={onClose} wide footer={d?.status === "PENDING" && canApprove ? <><Button variant="danger-outline" onClick={() => setReject(true)}>Reject</Button><Button loading={decide.isPending} onClick={() => decide.mutate({ approve: true })}>Approve and move stock</Button></> : <Button onClick={onClose}>Close</Button>}>
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : d && (
        <div style={{ display: "grid", gap: 12 }}>
          <div style={{ display: "flex", gap: 12, flexWrap: "wrap", alignItems: "center" }}><StatusBadge status={d.status} /><span>{d.vehicleName} · {d.registrationNumber}</span><span className="muted">Salesman: {d.salesmanName}</span></div>
          <div className="muted small">Requested by {d.createdByName} · {formatDateTime(d.loadDate)}{d.approvedByName && ` · decided by ${d.approvedByName}`}</div>
          {d.rejectionReason && <Banner tone="danger">{d.rejectionReason}</Banner>}{d.notes && <p className="muted" style={{ margin: 0 }}>{d.notes}</p>}
          <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th className="num">Quantity</th><th className="num">Total</th></tr></thead><tbody>
            {d.items.map(i => <tr key={i.productId}><td className="lead">{i.productName}<div className="muted small">{i.productCode}</div></td><td className="num" data-label="Quantity"><Qty cases={i.cases} loose={i.loosePieces} perCase={i.piecesPerCase} /></td><td className="num strong" data-label="Total">{describe(i.totalPieces, i.piecesPerCase)}</td></tr>)}
          </tbody></table></div>
        </div>)}
      {reject && <ConfirmDialog title="Reject this request?" confirmLabel="Reject" danger busy={decide.isPending} reason={{ label: "Reason", min: 3 }} onClose={() => setReject(false)} onConfirm={n => decide.mutate({ approve: false, note: n })}><span>No stock will move.</span></ConfirmDialog>}
    </Modal>
  );
}
