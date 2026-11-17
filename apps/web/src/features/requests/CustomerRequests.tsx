import { useEffect, useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { CustomerRequest, CustomerRequestDetail, CustomerRequestList, SaleCustomer } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { DEFAULT_TEMPORARY_PASSWORD } from "@inaivo/contracts";
import { formatDateTime, generatePassword } from "../../lib/format.ts";
import { Banner, Button, Card, EmptyState, ErrorState, errorText, Field, Modal, PageHeader, Pager, SearchBox, Segmented, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { useDebounced } from "../inventory/shared.tsx";
import { eventLabel, live, REQ, RequestBadge, useRequestsRefresh } from "./shared.tsx";

const LIMIT = 25;
type Filter = "ALL" | "PENDING" | "APPROVED" | "REJECTED";
const TYPE_LABEL = { NEW_CUSTOMER: "New customer", LOCATION_UPDATE: "Location update" } as const;
const Route = z.object({ id: z.string().uuid(), name: z.string() });
const summary = (r: CustomerRequest) => r.requestType === "NEW_CUSTOMER" ? `${r.shopName ?? ""}${r.city ? ` · ${r.city}` : ""}` : r.customerShopName ?? "Shop";

/** Salesman: raise a request and follow its status. Office / Administrator: the review queue. Nothing here changes a customer until a reviewer approves. */
export function CustomerRequestsPage() {
  const can = useCan(), reviewer = can("request:review"), maker = can("request:customer:create");
  const [status, setStatus] = useState<Filter>(reviewer ? "PENDING" : "ALL"), [search, setSearch] = useState(""), q = useDebounced(search), [offset, setOffset] = useState(0);
  const [form, setForm] = useState<"NEW_CUSTOMER" | "LOCATION_UPDATE" | null>(null), [open, setOpen] = useState<string | null>(null);
  useEffect(() => setOffset(0), [status, q]);
  const list = useQuery({
    queryKey: [REQ, "customer", status, q, offset],
    queryFn: () => api(`/customer-requests?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status !== "ALL" ? { status } : {}), ...(q ? { search: q } : {}) })}`, {}, CustomerRequestList), ...live,
  });
  return (
    <>
      <PageHeader title="Customer requests" subtitle={reviewer ? "Salesmen ask for new shops and corrected shop locations. Approving creates or updates the customer." : "Ask the office to add a new shop or correct a shop's location. You can follow each request here."}
        actions={maker ? <><Button icon="plus" onClick={() => setForm("NEW_CUSTOMER")}>New customer</Button><Button variant="secondary" icon="map" onClick={() => setForm("LOCATION_UPDATE")}>Update shop location</Button></> : undefined} />
      <Card>
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search shop, owner, phone or number" />
          <Segmented value={status} onChange={setStatus} options={[{ value: "PENDING", label: "Pending", count: list.data?.pending }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }, { value: "ALL", label: "All" }]} /></div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : (list.data?.items.length ?? 0) === 0 ? (
          <EmptyState icon="users" title={q || status !== "ALL" ? "No requests match" : "No customer requests yet"}>{q || status !== "ALL" ? "Try a different filter." : maker ? "Use the buttons above to ask for a new shop or a corrected location." : "Requests from salesmen appear here."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Customer requests"><thead><tr><th>Request</th><th>Type</th><th>Shop</th>{reviewer && <th>Salesman</th>}<th>Status</th></tr></thead><tbody>
            {list.data!.items.map(r => <tr key={r.id}><td className="lead"><button className="x-link" onClick={() => setOpen(r.id)}>{r.requestNumber}</button><div className="muted small">{formatDateTime(r.requestedAt)}</div></td><td data-label="Type">{TYPE_LABEL[r.requestType]}</td>
              <td data-label="Shop">{summary(r)}</td>{reviewer && <td data-label="Salesman">{r.requestedByName ?? "—"}</td>}<td data-label="Status"><RequestBadge status={r.status} />{!reviewer && r.status === "REJECTED" && r.reviewNote && <div className="muted small">{r.reviewNote}</div>}</td></tr>)}
          </tbody></table></div>)}
        {list.data && <Pager offset={offset} limit={LIMIT} total={list.data.total} onPage={setOffset} />}
      </Card>
      {form && <RequestForm type={form} onClose={() => setForm(null)} />}
      {open && <RequestDrawer id={open} reviewer={reviewer} onClose={() => setOpen(null)} />}
    </>
  );
}

function locate(set: (lat: string, lng: string) => void, fail: (m: string) => void) {
  if (!navigator.geolocation) return fail("This device cannot share its location. Type the coordinates instead.");
  navigator.geolocation.getCurrentPosition(p => set(p.coords.latitude.toFixed(6), p.coords.longitude.toFixed(6)), () => fail("Location was not shared. Allow it in the browser, or type the coordinates."), { enableHighAccuracy: true, timeout: 15_000 });
}

function RequestForm({ type, onClose }: { type: "NEW_CUSTOMER" | "LOCATION_UPDATE"; onClose: () => void }) {
  const toast = useToast(), refresh = useRequestsRefresh(), isNew = type === "NEW_CUSTOMER";
  const [v, setV] = useState({ customerId: "", shopName: "", ownerName: "", phone: "", address: "", city: "", postalCode: "", gstin: "", latitude: "", longitude: "", notes: "" }), [err, setErr] = useState("");
  const set = (k: keyof typeof v) => (e: { target: { value: string } }) => { setErr(""); setV(x => ({ ...x, [k]: e.target.value })); };
  const shops = useQuery({ queryKey: [REQ, "shops"], queryFn: () => api("/sales/customers", {}, z.array(SaleCustomer)), enabled: !isNew, staleTime: 60_000 });
  const send = useMutation({
    mutationFn: () => api("/customer-requests", { method: "POST", body: JSON.stringify(isNew
      ? { requestType: type, shopName: v.shopName.trim(), ownerName: v.ownerName.trim(), phone: v.phone.trim(), address: v.address.trim(), city: v.city.trim(), postalCode: v.postalCode.trim(), ...(v.gstin.trim() ? { gstin: v.gstin.trim().toUpperCase() } : {}), ...(v.latitude && v.longitude ? { latitude: v.latitude, longitude: v.longitude } : {}), notes: v.notes.trim() || undefined }
      : { requestType: type, customerId: v.customerId, latitude: v.latitude, longitude: v.longitude, notes: v.notes.trim() || undefined }) }, CustomerRequest),
    onSuccess: r => { refresh(); toast.success(`${r.requestNumber} sent for review`); onClose(); },
    onError: e => setErr(errorText(e)),
  });
  const submit = () => {
    if (isNew) { if (!v.shopName.trim() || !v.ownerName.trim() || !/^[0-9]{10}$/.test(v.phone.trim()) || !v.address.trim() || !v.city.trim() || !/^[0-9]{6}$/.test(v.postalCode.trim())) return setErr("Fill the shop, owner, 10-digit phone, address, city and 6-digit PIN."); }
    else if (!v.customerId || !v.latitude || !v.longitude) return setErr("Choose the shop and give its location.");
    send.mutate();
  };
  const gps = <Button sm variant="secondary" icon="map" onClick={() => locate((la, lo) => setV(x => ({ ...x, latitude: la, longitude: lo })), setErr)}>Use my current location</Button>;
  return (
    <Modal title={isNew ? "Request a new customer" : "Request a location update"} onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Close</Button><Button loading={send.isPending} onClick={submit}>Send for review</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">This only sends a request. The office checks it and the customer record changes only when they approve.</Banner>
        {isNew ? <>
          <Field label="Shop name" required value={v.shopName} onChange={set("shopName")} maxLength={200} /><Field label="Owner name" required value={v.ownerName} onChange={set("ownerName")} maxLength={150} />
          <Field label="Phone" required inputMode="numeric" value={v.phone} onChange={e => set("phone")({ target: { value: e.target.value.replace(/\D/g, "").slice(0, 10) } })} help="10 digits. Becomes the sign-in number if approved." />
          <TextareaField label="Address" value={v.address} onChange={set("address")} maxLength={500} /><div className="x-grid cols-2"><Field label="City" required value={v.city} onChange={set("city")} maxLength={100} /><Field label="PIN code" required inputMode="numeric" value={v.postalCode} onChange={e => set("postalCode")({ target: { value: e.target.value.replace(/\D/g, "").slice(0, 6) } })} /></div>
          <Field label="GSTIN (optional)" value={v.gstin} onChange={set("gstin")} maxLength={15} />
        </> : <SelectField label="Shop" required value={v.customerId} onChange={set("customerId")} placeholder={shops.isLoading ? "Loading shops" : "Choose a shop on your route"} options={(shops.data ?? []).map(s => ({ value: s.id, label: `${s.shopName} · ${s.city}` }))} />}
        <div className="x-grid cols-2"><Field label={isNew ? "Latitude (optional)" : "New latitude"} inputMode="decimal" value={v.latitude} onChange={set("latitude")} /><Field label={isNew ? "Longitude (optional)" : "New longitude"} inputMode="decimal" value={v.longitude} onChange={set("longitude")} /></div>
        <div>{gps}</div>
        <TextareaField label="Note for the office (optional)" value={v.notes} onChange={set("notes")} maxLength={500} />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

function RequestDrawer({ id, reviewer, onClose }: { id: string; reviewer: boolean; onClose: () => void }) {
  const toast = useToast(), refresh = useRequestsRefresh();
  const d = useQuery({ queryKey: [REQ, "customer", "detail", id], queryFn: () => api(`/customer-requests/${id}`, {}, CustomerRequestDetail), ...live });
  const routes = useQuery({ queryKey: ["routes"], queryFn: () => api("/lookups/routes", {}, z.array(Route)), enabled: reviewer });
  const [route, setRoute] = useState(""), [pw, setPw] = useState<string>(DEFAULT_TEMPORARY_PASSWORD), [reason, setReason] = useState(""), [note, setNote] = useState(""), [mode, setMode] = useState<"approve" | "reject" | null>(null), [err, setErr] = useState("");
  const r = d.data;
  useEffect(() => { if (r?.routeId && !route) setRoute(r.routeId); }, [r, route]);
  const done = (m: string) => { refresh(); toast.success(m); onClose(); };
  const approve = useMutation({
    mutationFn: () => api(`/customer-requests/${id}/approve`, { method: "POST", body: JSON.stringify({ ...(r?.requestType === "NEW_CUSTOMER" ? { temporaryPassword: pw, routeId: route || undefined } : {}), note: note.trim() || undefined }) }, CustomerRequest),
    onSuccess: x => done(`${x.requestNumber} approved`), onError: e => setErr(errorText(e)),
  });
  const reject = useMutation({
    mutationFn: () => api(`/customer-requests/${id}/reject`, { method: "POST", body: JSON.stringify({ reason: reason.trim() }) }, CustomerRequest),
    onSuccess: x => done(`${x.requestNumber} rejected`), onError: e => setErr(errorText(e)),
  });
  const rows: [string, string | null | undefined][] = r ? [["Type", TYPE_LABEL[r.requestType]], ["Requested by", r.requestedByName], ["Requested", formatDateTime(r.requestedAt)],
    ...(r.requestType === "NEW_CUSTOMER" ? [["Shop", r.shopName], ["Owner", r.ownerName], ["Phone", r.phone], ["Address", [r.address, r.city, r.postalCode].filter(Boolean).join(", ")], ["GSTIN", r.gstin]] as [string, string | null | undefined][]
      : [["Shop", r.customerShopName], ["Current location", r.currentLatitude && r.currentLongitude ? `${r.currentLatitude}, ${r.currentLongitude}` : "Not recorded"]] as [string, string | null | undefined][]),
    ["Requested location", r.latitude && r.longitude ? `${r.latitude}, ${r.longitude}` : null], ["Note", r.notes]] : [];
  return (
    <Modal title={r ? r.requestNumber : "Request"} onClose={onClose} wide footer={r && reviewer && r.status === "PENDING" ? (mode === null ? <><Button variant="secondary" onClick={onClose}>Close</Button><Button variant="danger-outline" onClick={() => { setErr(""); setMode("reject"); }}>Reject</Button><Button onClick={() => { setErr(""); setMode("approve"); }}>Approve</Button></>
      : mode === "approve" ? <><Button variant="secondary" onClick={() => setMode(null)}>Back</Button><Button loading={approve.isPending} onClick={() => { if (r.requestType === "NEW_CUSTOMER" && (!route || pw.length < 6)) return setErr("Choose a route and set a temporary password of at least 6 characters."); approve.mutate(); }}>Confirm approval</Button></>
      : <><Button variant="secondary" onClick={() => setMode(null)}>Back</Button><Button variant="danger" loading={reject.isPending} onClick={() => { if (reason.trim().length < 3) return setErr("Give the salesman a reason (at least 3 characters)."); reject.mutate(); }}>Confirm rejection</Button></>) : <Button variant="secondary" onClick={onClose}>Close</Button>}>
      {d.isLoading ? <SkeletonRows /> : d.isError || !r ? <ErrorState error={d.error} onRetry={() => d.refetch()} /> : (
        <div style={{ display: "grid", gap: 14 }}>
          <div><RequestBadge status={r.status} /></div>
          <dl className="x-agency-card-list" style={{ padding: 0 }}>{rows.filter(([, x]) => !!x).map(([k, x]) => <div key={k}><dt>{k}</dt><dd>{x}</dd></div>)}</dl>
          {r.status === "REJECTED" && <Banner tone="danger"><b>Rejected{r.reviewedByName ? ` by ${r.reviewedByName}` : ""}.</b> {r.reviewNote}</Banner>}
          {r.status === "APPROVED" && <Banner tone="success">Approved by {r.reviewedByName ?? "the office"}{r.reviewNote ? `: ${r.reviewNote}` : "."}</Banner>}
          {mode === "approve" && <div style={{ display: "grid", gap: 12 }}>
            {r.requestType === "NEW_CUSTOMER" && <>
              <SelectField label="Route" required value={route} onChange={e => setRoute(e.target.value)} placeholder="Choose a route" options={(routes.data ?? []).map(x => ({ value: x.id, label: x.name }))} />
              <Field label="Temporary password" required value={pw} onChange={e => setPw(e.target.value)} help="The standard temporary password is filled in. Share it with the shop owner; they must change it at first sign-in." /><div><Button sm variant="secondary" onClick={() => setPw(generatePassword())}>Generate one</Button></div></>}
            <TextareaField label="Note (optional)" value={note} onChange={e => setNote(e.target.value)} maxLength={300} /></div>}
          {mode === "reject" && <TextareaField label="Reason (shown to the salesman)" value={reason} onChange={e => setReason(e.target.value)} maxLength={300} help="The request and its details stay on record." />}
          {err && <small className="x-err" role="alert">{err}</small>}
          <div><div className="strong" style={{ marginBottom: 6 }}>History</div><ol className="x-timeline">{r.events.map(e => <li key={e.id}><b>{eventLabel(e.event)}</b><div className="muted small">{e.actorName ?? "Office"} · {formatDateTime(e.createdAt)}</div>{e.note && <div className="small">{e.note}</div>}</li>)}</ol></div>
        </div>)}
    </Modal>
  );
}
