import { lazy, Suspense, useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { CustomerRequest, CustomerRequestDetail, CustomerRequestList, DEFAULT_TEMPORARY_PASSWORD, RouteRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, ErrorState, errorText, Field, LinkButton, Modal, PageHeader, Pager, SearchBox, Segmented, SelectField, Skeleton, SkeletonRows, StatCard, TextareaField, useToast } from "../../components/ui.tsx";
import { useDebounced } from "../inventory/shared.tsx";
import { eventLabel, live, REQ, RequestBadge, useCustomerRequestDetails, useRequestsRefresh } from "./shared.tsx";

const ShopLocationMap = lazy(() => import("../../components/map/ShopLocationMap.tsx"));
const ShopLocationPicker = lazy(() => import("../../components/map/ShopLocationPicker.tsx"));
const LIMIT = 25;
type Filter = "ALL" | "PENDING" | "APPROVED" | "REJECTED" | "RETURNED";
const TYPE_LABEL = { NEW_CUSTOMER: "New customer", LOCATION_UPDATE: "Location update" } as const;
const Person = z.object({ id: z.string().uuid(), fullName: z.string() });
const summary = (r: CustomerRequest) => r.requestType === "NEW_CUSTOMER" ? r.shopName ?? "" : r.customerShopName ?? "Shop";
const hasPin = (r: { latitude?: string | null; longitude?: string | null }) => !!r.latitude && !!r.longitude;

/** Salesman and office staff raise requests and follow them; the office and the administrator decide. Nothing here changes a customer until one of them approves. */
export function CustomerRequestsPage() {
  const can = useCan(), reviewer = can("request:review"), maker = can("request:customer:create");
  const [status, setStatus] = useState<Filter>(can("request:review") ? "PENDING" : "ALL"), [search, setSearch] = useState(""), q = useDebounced(search), [offset, setOffset] = useState(0);
  const [route, setRoute] = useState(""), [by, setBy] = useState(""), [from, setFrom] = useState(""), [to, setTo] = useState(""), [loc, setLoc] = useState(false);
  useEffect(() => setOffset(0), [status, q, route, by, from, to]);
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000 });
  const people = useQuery({ queryKey: [REQ, "salesmen"], queryFn: () => api("/requests/salesmen", {}, z.array(Person)), enabled: reviewer, staleTime: 60_000 });
  const list = useQuery({
    queryKey: [REQ, "customer", status, q, offset, route, by, from, to],
    queryFn: () => api(`/customer-requests?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status !== "ALL" ? { status } : {}), ...(q ? { search: q } : {}), ...(route ? { routeId: route } : {}), ...(by ? { requestedBy: by } : {}), ...(from ? { dateFrom: from } : {}), ...(to ? { dateTo: to } : {}) })}`, {}, CustomerRequestList),
    placeholderData: prev => prev, ...live,
  });
  const filtered = !!(q || route || by || from || to || status !== "ALL");
  const d = list.data;
  return (
    <>
      <PageHeader title="Customer requests" subtitle={can("request:review") ? "Salesmen and office staff ask for new shops. Approving registers the customer." : "Register a new shop, or correct a shop's location. An administrator approves."}
        actions={maker ? <><LinkButton to="/customer-requests/new" icon="plus">New customer request</LinkButton><Button variant="secondary" icon="map" onClick={() => setLoc(true)}>Update shop location</Button></> : undefined} />
      <div className="x-grid cols-4" style={{ marginBottom: 12 }}>
        <StatCard label="Pending approval" value={d?.pending ?? "—"} icon="clock" tone="warn" />
        <StatCard label="Approved" value={d?.approved ?? "—"} icon="check" />
        <StatCard label="Returned" value={d?.returned ?? "—"} icon="refresh" tone="info" />
        <StatCard label="Rejected" value={d?.rejected ?? "—"} icon="x" tone="danger" />
      </div>
      <Card>
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search shop, owner, phone or number" />
          <Segmented value={status} onChange={setStatus} options={[{ value: "PENDING", label: "Pending" }, { value: "RETURNED", label: "Returned" }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }, { value: "ALL", label: "All" }]} /></div>
        <div className="x-toolbar" style={{ flexWrap: "wrap", gap: 8 }}>
          <SelectField label="Route" value={route} onChange={e => setRoute(e.target.value)} placeholder="All routes" options={(routes.data ?? []).filter(r => r.active !== false).map(r => ({ value: r.id, label: r.name }))} />
          {reviewer && <SelectField label="Requested by" value={by} onChange={e => setBy(e.target.value)} placeholder="Everyone" options={(people.data ?? []).map(p => ({ value: p.id, label: p.fullName }))} />}
          <Field label="From" type="date" value={from} onChange={e => setFrom(e.target.value)} /><Field label="To" type="date" value={to} onChange={e => setTo(e.target.value)} />
          {(route || by || from || to) && <Button variant="ghost" sm onClick={() => { setRoute(""); setBy(""); setFrom(""); setTo(""); }}>Clear filters</Button>}
        </div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : (d?.items.length ?? 0) === 0 ? (
          <EmptyState icon="users" title={filtered ? "No requests match" : "No customer requests yet"} action={maker && !filtered ? <LinkButton to="/customer-requests/new" icon="plus">New customer request</LinkButton> : undefined}>
            {filtered ? "Try a different filter." : maker ? "Raise one when you meet a shop that is not yet a customer." : "Requests appear here."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Customer requests"><thead><tr><th>Request</th><th>Shop</th><th>Route</th><th>Requested by</th><th>Location</th><th>Status</th></tr></thead><tbody>
            {d!.items.map(r => <tr key={r.id}>
              <td className="lead"><Link to={`/customer-requests/${r.id}`}>{r.requestNumber}</Link><div className="muted small">{formatDate(r.requestedAt)} · {TYPE_LABEL[r.requestType]}</div></td>
              <td data-label="Shop">{summary(r)}{r.requestType === "NEW_CUSTOMER" && <div className="muted small">{[r.ownerName, r.phone].filter(Boolean).join(" · ")}</div>}</td>
              <td data-label="Route">{r.routeName ?? "—"}</td><td data-label="Requested by">{r.requestedByName ?? "—"}</td>
              <td data-label="Location">{hasPin(r) ? <span title={`${r.latitude}, ${r.longitude}`}>Pinned</span> : <span className="muted">Not set</span>}</td>
              <td data-label="Status"><RequestBadge status={r.status} /></td></tr>)}
          </tbody></table></div>)}
        {d && <Pager offset={offset} limit={LIMIT} total={d.total} onPage={setOffset} />}
      </Card>
      {loc && <LocationForm onClose={() => setLoc(false)} />}
    </>
  );
}

const ShopHit = z.object({ id: z.string().uuid(), shopName: z.string() });
/** A new position for an existing customer. Salesmen choose among their own shops; office staff search every active customer. */
function LocationForm({ onClose }: { onClose: () => void }) {
  const toast = useToast(), refresh = useRequestsRefresh(), nav = useNavigate(), can = useCan(), staff = can("request:review");
  const [v, setV] = useState({ customerId: "", latitude: "", longitude: "", notes: "" }), [err, setErr] = useState(""), [find, setFind] = useState(""), fq = useDebounced(find);
  const shops = useQuery({ queryKey: [REQ, "loc-shops", staff, fq], staleTime: 30_000,
    queryFn: () => staff ? api(`/customers?${new URLSearchParams({ status: "ACTIVE", limit: "30", ...(fq ? { search: fq } : {}) })}`, {}, z.object({ items: z.array(z.object({ id: z.string().uuid(), shopName: z.string() })) })).then(r => r.items)
      : api("/sales/customers", {}, z.array(ShopHit)) });
  const send = useMutation({
    mutationFn: () => api("/customer-requests", { method: "POST", body: JSON.stringify({ requestType: "LOCATION_UPDATE", customerId: v.customerId, latitude: v.latitude, longitude: v.longitude, notes: v.notes.trim() || undefined }) }, CustomerRequest),
    onSuccess: r => { refresh(); toast.success(`${r.requestNumber} sent for approval`); onClose(); nav(`/customer-requests/${r.id}`); }, onError: e => setErr(errorText(e)),
  });
  return (
    <Modal title="Update a shop's location" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Close</Button><Button loading={send.isPending} onClick={() => { if (!v.customerId || !v.latitude || !v.longitude) return setErr("Choose the shop and pin its location."); send.mutate(); }}>Send for approval</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">This only sends a request. The shop's saved location changes when the office approves it.</Banner>
        {staff && <Field label="Find the shop" value={find} onChange={e => setFind(e.target.value)} placeholder="Shop name, owner or phone" />}
        <SelectField label="Shop" required value={v.customerId} onChange={e => { setErr(""); setV(x => ({ ...x, customerId: e.target.value })); }} placeholder={shops.isLoading ? "Loading shops…" : shops.isError ? "Could not load shops" : "Choose a shop"} options={(shops.data ?? []).map(s => ({ value: s.id, label: s.shopName }))} />
        {shops.isError && <Banner tone="warn">The shops could not be loaded. <Button sm variant="ghost" onClick={() => shops.refetch()}>Retry</Button></Banner>}
        <Suspense fallback={<Skeleton h={320} />}><ShopLocationPicker latitude={v.latitude} longitude={v.longitude} onChange={(la, lo) => { setErr(""); setV(x => ({ ...x, latitude: la, longitude: lo })); }} /></Suspense>
        <TextareaField label="Note (optional)" value={v.notes} onChange={e => setV(x => ({ ...x, notes: e.target.value }))} maxLength={500} />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

type Mode = "approve" | "reject" | "return" | null;
/** One request in full: the shop, where it is on the map, who did what, and (for a reviewer) the decision. */
export function CustomerRequestDetailPage() {
  const { id } = useParams(), toast = useToast(), refresh = useRequestsRefresh(), can = useCan(), more = useCustomerRequestDetails(), [mode, setMode] = useState<Mode>(null);
  const [route, setRoute] = useState(""), [pw, setPw] = useState<string>(DEFAULT_TEMPORARY_PASSWORD), [note, setNote] = useState(""), [err, setErr] = useState("");
  const d = useQuery({ queryKey: [REQ, "customer", "detail", id], queryFn: () => api(`/customer-requests/${id}`, {}, CustomerRequestDetail), ...live });
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000, enabled: can("request:review") });
  const r = d.data;
  useEffect(() => { if (r?.routeId && !route) setRoute(r.routeId); }, [r, route]);
  const done = (m: string) => { refresh(); toast.success(m); setMode(null); };
  const approve = useMutation({
    mutationFn: () => api(`/customer-requests/${id}/approve`, { method: "POST", body: JSON.stringify({ ...(r?.requestType === "NEW_CUSTOMER" ? { temporaryPassword: pw, routeId: route || undefined } : {}), note: note.trim() || undefined }) }, CustomerRequestDetail),
    onSuccess: x => done(`${x.requestNumber} approved`), onError: e => setErr(errorText(e)),
  });
  const decide = useMutation({
    mutationFn: ({ kind, reason }: { kind: "reject" | "return"; reason: string }) => api(`/customer-requests/${id}/${kind}`, { method: "POST", body: JSON.stringify({ reason }) }, CustomerRequestDetail),
    onSuccess: (x, v) => done(`${x.requestNumber} ${v.kind === "reject" ? "rejected" : "returned for correction"}`), onError: e => { setMode(null); toast.error(errorText(e)); },
  });
  if (d.isLoading) return <SkeletonRows />;
  if (d.isError || !r) return <Card><ErrorState error={d.error} onRetry={() => d.refetch()} /></Card>;
  const isNew = r.requestType === "NEW_CUSTOMER", lat = r.latitude ? Number(r.latitude) : null, lng = r.longitude ? Number(r.longitude) : null;
  const rows: [string, string | null | undefined][] = isNew
    ? [["Shop", r.shopName], ["Owner", r.ownerName], ["Phone", r.phone], ["Alternate phone", r.altPhone], ["Address", [r.address, r.city, r.district, r.state, r.postalCode].filter(Boolean).join(", ")], ["GSTIN", r.gstin], ["Route", r.routeName]]
    : [["Shop", r.customerShopName], ["Saved location", r.currentLatitude && r.currentLongitude ? `${r.currentLatitude}, ${r.currentLongitude}` : "Not recorded"]];
  return (
    <>
      <PageHeader title={<>{r.requestNumber} <RequestBadge status={r.status} /></>} crumbs={[{ to: "/customer-requests", label: "Customer requests" }, { label: r.requestNumber }]}
        subtitle={`${TYPE_LABEL[r.requestType]} · requested by ${r.requestedByName ?? "—"} on ${formatDateTime(r.requestedAt)}`}
        actions={<div className="x-actions">
          {r.editable && isNew && <LinkButton to={`/customer-requests/${r.id}/edit`} variant="secondary" icon="edit">{r.status === "RETURNED" ? "Correct and resend" : "Edit"}</LinkButton>}
          {r.decidable && <><Button icon="check" onClick={() => { setErr(""); setMode("approve"); }}>Approve</Button>{more && <Button variant="secondary" onClick={() => setMode("return")}>Return for correction</Button>}<Button variant="danger-outline" onClick={() => setMode("reject")}>Reject</Button></>}
        </div>} />
      {r.status === "RETURNED" && <Banner tone="warn"><b>Returned for correction{r.reviewedByName ? ` by ${r.reviewedByName}` : ""}.</b> {r.reviewNote}</Banner>}
      {r.status === "REJECTED" && <Banner tone="danger"><b>Rejected{r.reviewedByName ? ` by ${r.reviewedByName}` : ""}.</b> {r.reviewNote} No customer was created.</Banner>}
      {r.status === "APPROVED" && <Banner tone="success">Approved by {r.reviewedByName ?? "the office"}{r.reviewedAt ? ` on ${formatDateTime(r.reviewedAt)}` : ""}.{r.createdCustomerId ? " The customer is registered." : " The shop location was updated."}{r.reviewNote ? ` ${r.reviewNote}` : ""}</Banner>}
      {r.status === "PENDING" && !r.decidable && <Banner tone="info">Waiting for the office to review.</Banner>}
      <div className="x-grid main-side">
        <Card><CardHead title="Shop information" /><dl className="x-agency-card-list" style={{ padding: 16 }}>{rows.filter(([, x]) => !!x).map(([k, x]) => <div key={k}><dt>{k}</dt><dd>{x}</dd></div>)}{r.notes && <div><dt>Notes</dt><dd>{r.notes}</dd></div>}</dl></Card>
        <Card><CardHead title="Location" sub={lat != null && lng != null ? `${r.latitude}, ${r.longitude}` : "No location was submitted"} />
          <div style={{ padding: 16, display: "grid", gap: 8 }}>
            {lat != null && lng != null && Number.isFinite(lat) && Number.isFinite(lng)
              ? <><Suspense fallback={<Skeleton h={260} />}><ShopLocationMap latitude={lat} longitude={lng} label={summary(r)} /></Suspense><a className="x-link" target="_blank" rel="noreferrer" href={`https://www.openstreetmap.org/?mlat=${lat}&mlon=${lng}#map=18/${lat}/${lng}`}>Open in a full map</a></>
              : <span className="muted small">The location can be added by correcting the request.</span>}
          </div></Card>
      </div>
      <Card><CardHead title="History" /><ol className="x-timeline">{r.events.map(e => <li key={e.id}><b>{eventLabel(e.event)}</b><div className="muted small">{e.actorName ?? "Office"} · {formatDateTime(e.createdAt)}</div>{e.note && <div className="small">{e.note}</div>}</li>)}</ol></Card>
      {mode === "approve" && <Modal title={`Approve ${r.requestNumber}`} onClose={() => setMode(null)} wide footer={<><Button variant="secondary" onClick={() => setMode(null)}>Back</Button>
        <Button loading={approve.isPending} onClick={() => { if (isNew && (!route || pw.length < 6)) return setErr("Choose a route and a temporary password of at least 6 characters."); approve.mutate(); }}>{isNew ? "Approve and register customer" : "Approve and update location"}</Button></>}>
        <div style={{ display: "grid", gap: 12 }}>
          {isNew && <><Banner tone="info">Approving creates exactly one customer from these details. It is checked again for a duplicate phone number or shop.</Banner>
            <SelectField label="Route" required value={route} onChange={e => setRoute(e.target.value)} placeholder={routes.isLoading ? "Loading routes…" : "Choose a route"} options={(routes.data ?? []).filter(x => x.active !== false).map(x => ({ value: x.id, label: x.name }))} />
            <Field label="Temporary password" required value={pw} onChange={e => setPw(e.target.value)} help="Share it with the shop owner; they must change it at first sign-in." /></>}
          <TextareaField label="Note (optional)" value={note} onChange={e => setNote(e.target.value)} maxLength={300} />
          {err && <small className="x-err" role="alert">{err}</small>}
        </div></Modal>}
      {(mode === "reject" || mode === "return") && <ConfirmDialog title={mode === "reject" ? "Reject request" : "Return for correction"} confirmLabel={mode === "reject" ? "Reject" : "Return"} danger={mode === "reject"} busy={decide.isPending}
        onClose={() => setMode(null)} reason={{ label: mode === "reject" ? "Reason (kept on record, shown to the requester)" : "What should be corrected?", min: 3 }} onConfirm={t => decide.mutate({ kind: mode, reason: t ?? "" })}>
        <p style={{ margin: 0 }}>{mode === "reject" ? "No customer will be created. The request stays on record." : "The requester can edit it and send it again. Nothing is created until you approve."}</p></ConfirmDialog>}
    </>
  );
}
