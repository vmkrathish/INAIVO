import { useEffect, useMemo, useState } from "react";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { BillRequestDetail, BillRequestList, BillStatus, MyStock, SaleCustomer } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, ErrorState, errorText, Field, LinkButton, PageHeader, Pager, SearchBox, Segmented, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { idem, useActionKey } from "../orders/shared.tsx";
import { INV, Qty } from "../inventory/shared.tsx";
import { useDebounced } from "../inventory/shared.tsx";
import { eventLabel, live, REQ, RequestBadge, useRequestsRefresh } from "./shared.tsx";

const LIMIT = 25;
type Filter = "ALL" | BillStatus;

/** Salesman: his own bill requests. Office / Administrator: the review queue for every salesman. */
export function BillRequestsPage() {
  const can = useCan(), reviewer = can("request:review"), maker = can("request:bill:create");
  const [status, setStatus] = useState<Filter>(reviewer ? "SUBMITTED" : "ALL"), [search, setSearch] = useState(""), q = useDebounced(search), [offset, setOffset] = useState(0);
  useEffect(() => setOffset(0), [status, q]);
  const list = useQuery({
    queryKey: [REQ, "bill", status, q, offset],
    queryFn: () => api(`/bill-requests?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status !== "ALL" ? { status } : {}), ...(q ? { search: q } : {}) })}`, {}, BillRequestList), ...live,
  });
  const opts: { value: Filter; label: string }[] = reviewer
    ? [{ value: "SUBMITTED", label: "To review" }, { value: "APPROVED", label: "To bill" }, { value: "FULFILLED", label: "Billed" }, { value: "REJECTED", label: "Rejected" }, { value: "CANCELLED", label: "Cancelled" }, { value: "ALL", label: "All" }]
    : [{ value: "ALL", label: "All" }, { value: "DRAFT", label: "Drafts" }, { value: "SUBMITTED", label: "Waiting" }, { value: "APPROVED", label: "Approved" }, { value: "FULFILLED", label: "Billed" }, { value: "REJECTED", label: "Rejected" }, { value: "CANCELLED", label: "Cancelled" }];
  return (
    <>
      <PageHeader title="Bill requests" subtitle={reviewer ? "Review what salesmen want to bill. A request is not an invoice and moves no stock until the office bills it." : "Ask the office to bill a shop from the stock on your vehicle. Nothing is deducted until the office bills it."}
        actions={maker ? <LinkButton to="/bill-requests/new" icon="plus">New bill request</LinkButton> : undefined} />
      <Card>
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder={reviewer ? "Search number, shop or salesman" : "Search number or shop"} /><Segmented value={status} onChange={setStatus} options={opts} /></div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : (list.data?.items.length ?? 0) === 0 ? (
          <EmptyState icon="file" title={q || status !== "ALL" ? "No requests match" : "No bill requests yet"} action={maker && !q ? <LinkButton to="/bill-requests/new" icon="plus">New bill request</LinkButton> : undefined}>
            {q || status !== "ALL" ? "Try a different filter." : maker ? "Raise a request when a shop wants to buy from your vehicle." : "Requests from salesmen appear here."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Bill requests"><thead><tr><th>Request</th><th>Shop</th>{reviewer && <th>Salesman</th>}<th className="num">Lines</th><th className="num">Pieces</th><th>Status</th></tr></thead><tbody>
            {list.data!.items.map(r => <tr key={r.id}><td className="lead"><Link to={`/bill-requests/${r.id}`}>{r.requestNumber}</Link><div className="muted small">{formatDateTime(r.updatedAt)}</div></td><td data-label="Shop">{r.shopName ?? "—"}</td>
              {reviewer && <td data-label="Salesman">{r.salesmanName ?? "—"}</td>}<td className="num" data-label="Lines">{r.lineCount}</td><td className="num" data-label="Pieces">{r.pieces}</td><td data-label="Status"><RequestBadge status={r.status} /></td></tr>)}
          </tbody></table></div>)}
        {list.data && <Pager offset={offset} limit={LIMIT} total={list.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}

const CatalogueLite = z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), brand: z.string().nullable().optional(), units: z.array(z.object({ id: z.string().uuid(), displayName: z.string(), pieceQuantity: z.number().int() })) });
interface Line { productId: string; name: string; unitId: string; unitName: string; unitPieces: number; qty: number }

/** Create or edit a DRAFT. The product list is only what is on the salesman's own vehicle and no price is ever shown. */
export function BillRequestEditPage() {
  const { id } = useParams(), [params] = useSearchParams(), nav = useNavigate(), toast = useToast(), refresh = useRequestsRefresh(), key = useActionKey();
  const corrects = params.get("corrects") ?? undefined;
  const [customer, setCustomer] = useState(""), [notes, setNotes] = useState(""), [lines, setLines] = useState<Line[]>([]), [err, setErr] = useState(""), [search, setSearch] = useState(""), q = useDebounced(search), [loaded, setLoaded] = useState(!id);
  const stock = useQuery({ queryKey: [INV, "my-stock", "", "ALL"], queryFn: () => api("/inventory/my-stock", {}, MyStock), ...live });
  const cat = useQuery({ queryKey: [REQ, "catalogue", q], queryFn: () => api(`/orders/catalogue?${new URLSearchParams({ inStockOnly: "true", ...(q ? { search: q } : {}) })}`, {}, z.array(CatalogueLite)), staleTime: 15_000 });
  const shops = useQuery({ queryKey: [REQ, "shops"], queryFn: () => api("/sales/customers", {}, z.array(SaleCustomer)), staleTime: 60_000 });
  const existing = useQuery({ queryKey: [REQ, "bill", "detail", id], enabled: !!id, queryFn: () => api(`/bill-requests/${id}`, {}, BillRequestDetail), staleTime: 0 });
  useEffect(() => {
    const d = existing.data; if (!d || loaded) return;
    if (!d.editable) { nav(`/bill-requests/${d.id}`, { replace: true }); return; }
    setCustomer(d.customerId); setNotes(d.notes ?? "");
    setLines(d.items.map(i => ({ productId: i.productId, name: i.productName, unitId: i.packagingOptionId, unitName: i.unitName, unitPieces: i.quantity > 0 ? Math.round(i.pieces / i.quantity) : 1, qty: i.quantity })));
    setLoaded(true);
  }, [existing.data, loaded, nav]);
  const avail = useMemo(() => new Map((stock.data?.flow ?? []).map(f => [f.productId, f])), [stock.data]);
  const used = (pid: string, except = -1) => lines.reduce((t, l, i) => (l.productId === pid && i !== except ? t + l.qty * l.unitPieces : t), 0);
  const save = useMutation({
    mutationFn: async (submit: boolean) => {
      const body = JSON.stringify({ customerId: customer, notes: notes.trim() || undefined, items: lines.map(l => ({ productId: l.productId, packagingOptionId: l.unitId, quantity: l.qty })) });
      const d = id ? await api(`/bill-requests/${id}`, { method: "PUT", body }, BillRequestDetail)
        : await api("/bill-requests", { method: "POST", headers: idem(key.get()), body: corrects ? JSON.stringify({ ...JSON.parse(body), correctsRequestId: corrects }) : body }, BillRequestDetail);
      return submit ? api(`/bill-requests/${d.id}/submit`, { method: "POST" }, BillRequestDetail) : d;
    },
    onSuccess: (d, submit) => { key.reset(); refresh(); toast.success(submit ? `${d.requestNumber} sent to the office` : `${d.requestNumber} saved as a draft`); nav(`/bill-requests/${d.id}`); },
    onError: e => { refresh(); setErr(errorText(e)); },
  });
  const check = (submit: boolean) => {
    setErr("");
    if (!customer) return setErr("Choose the shop.");
    if (lines.length === 0) return setErr("Add at least one product.");
    for (const l of lines) { const a = avail.get(l.productId)?.availablePieces ?? 0; if (used(l.productId) > a) return setErr(`${l.name}: you asked for ${used(l.productId)} pieces but only ${a} are free on your vehicle.`); }
    save.mutate(submit);
  };
  const add = (p: z.infer<typeof CatalogueLite>, unitId: string, qty: number) => {
    const u = p.units.find(x => x.id === unitId); if (!u || qty < 1) return;
    setErr(""); key.reset();
    setLines(ls => { const i = ls.findIndex(l => l.productId === p.productId && l.unitId === unitId);
      return i >= 0 ? ls.map((l, k) => (k === i ? { ...l, qty: l.qty + qty } : l)) : [...ls, { productId: p.productId, name: p.name, unitId, unitName: u.displayName, unitPieces: u.pieceQuantity, qty }]; });
  };
  if (id && existing.isLoading) return <SkeletonRows />;
  if (id && existing.isError) return <ErrorState error={existing.error} onRetry={() => existing.refetch()} />;
  const items = (cat.data ?? []).filter(p => (avail.get(p.productId)?.availablePieces ?? 0) > 0);
  return (
    <>
      <PageHeader title={id ? "Edit bill request" : corrects ? "Corrected bill request" : "New bill request"} crumbs={[{ to: "/bill-requests", label: "Bill requests" }, { label: id ? "Edit" : "New" }]}
        subtitle="Only the stock on your own vehicle can be requested. The office checks it, then bills it and the stock is deducted once." />
      {corrects && !id && <Banner tone="info">You are raising this again after a cancelled or rejected request. The old one stays on record.</Banner>}
      <div className="x-order-grid">
        <Card>
          <CardHead title="Products on your vehicle" sub="Free pieces exclude what is already promised to your other open requests." />
          <div style={{ padding: "0 16px 12px" }}><SelectField label="Shop" required value={customer} onChange={e => setCustomer(e.target.value)} placeholder={shops.isLoading ? "Loading shops" : "Choose a shop on your route"} options={(shops.data ?? []).map(s => ({ value: s.id, label: `${s.shopName} · ${s.city}` }))} /></div>
          <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search product" /></div>
          {cat.isLoading || stock.isLoading ? <SkeletonRows onRetry={() => cat.refetch()} /> : cat.isError ? <ErrorState error={cat.error} onRetry={() => cat.refetch()} /> : items.length === 0 ? (
            <EmptyState icon="truck" title={q ? "No products match" : "Nothing free on your vehicle"}>{q ? "Try a different search." : "Ask the office to load stock onto your vehicle."}</EmptyState>
          ) : <div className="x-prod-list">{items.map(p => <PickRow key={p.productId} p={p} free={avail.get(p.productId)!} onAdd={add} />)}</div>}
        </Card>
        <Card className="x-cart">
          <CardHead title="This request" sub={lines.length ? `${lines.length} ${lines.length === 1 ? "line" : "lines"}` : "Nothing added yet"} />
          <div style={{ padding: 16, display: "grid", gap: 12 }}>
            {lines.length === 0 ? <span className="muted small">Choose a unit and quantity on a product, then add it.</span> : lines.map((l, i) => (
              <div key={l.productId + l.unitId} className="x-cart-line">
                <div style={{ minWidth: 0 }}><b>{l.name}</b><div className="muted small">{l.unitName} · {l.qty * l.unitPieces} pieces</div></div>
                <input className="x-input" aria-label={`Quantity of ${l.name}`} inputMode="numeric" value={String(l.qty)} style={{ width: 70 }}
                  onChange={e => { const n = Number(e.target.value.replace(/\D/g, "")); key.reset(); setLines(c => c.map((x, k) => (k === i ? { ...x, qty: Math.min(Math.max(n, 1), 100000) } : x))); }} />
                <Button sm variant="ghost" aria-label={`Remove ${l.name}`} onClick={() => { key.reset(); setLines(c => c.filter((_, k) => k !== i)); }}>Remove</Button>
              </div>))}
            <TextareaField label="Note for the office (optional)" value={notes} maxLength={500} onChange={e => setNotes(e.target.value)} />
            {err && <small className="x-err" role="alert">{err}</small>}
            <Button block loading={save.isPending && save.variables === true} disabled={save.isPending} onClick={() => check(true)} icon="check">Send to the office</Button>
            <Button block variant="secondary" loading={save.isPending && save.variables === false} disabled={save.isPending} onClick={() => check(false)}>Save as draft</Button>
          </div>
        </Card>
      </div>
    </>
  );
}

function PickRow({ p, free, onAdd }: { p: z.infer<typeof CatalogueLite>; free: { availablePieces: number; piecesPerCase?: number | null }; onAdd: (p: z.infer<typeof CatalogueLite>, unitId: string, qty: number) => void }) {
  const [unit, setUnit] = useState(p.units[0]?.id ?? ""), [qty, setQty] = useState("1");
  const per = free.piecesPerCase ?? null;
  return (
    <div className="x-prod-row">
      <div style={{ minWidth: 0 }}><b>{p.name}</b><div className="muted small">{p.productCode}{p.brand ? ` · ${p.brand}` : ""}</div>
        <div className="small" style={{ marginTop: 4 }}>Free: <b><Qty cases={per ? Math.floor(free.availablePieces / per) : 0} loose={per ? free.availablePieces % per : free.availablePieces} perCase={per} /></b></div></div>
      <div className="x-prod-ctl">
        <SelectField label="Unit" value={unit} onChange={e => setUnit(e.target.value)} options={p.units.map(u => ({ value: u.id, label: u.displayName }))} />
        <Field label="Qty" inputMode="numeric" value={qty} onChange={e => setQty(e.target.value.replace(/\D/g, "").slice(0, 6))} style={{ width: 80 }} />
        <Button sm variant="secondary" icon="plus" disabled={!unit || Number(qty) < 1} onClick={() => onAdd(p, unit, Number(qty))}>Add</Button>
      </div>
    </div>
  );
}

type Action = "submit" | "cancel" | "approve" | "reject" | "post" | null;

/** The request, its lines and its history. Locked once it has left DRAFT: the buttons below are the only ways forward. */
export function BillRequestDetailPage() {
  const { id } = useParams(), nav = useNavigate(), can = useCan(), toast = useToast(), refresh = useRequestsRefresh(), [action, setAction] = useState<Action>(null);
  const reviewer = can("request:review"), maker = can("request:bill:create");
  const d = useQuery({ queryKey: [REQ, "bill", "detail", id], queryFn: () => api(`/bill-requests/${id}`, {}, BillRequestDetail), ...live });
  const run = useMutation({
    mutationFn: async ({ kind, text }: { kind: Exclude<Action, null>; text?: string }) => {
      const body = kind === "reject" ? { reason: text } : kind === "cancel" ? { reason: text || undefined } : kind === "approve" ? { note: text || undefined } : undefined;
      return api(`/bill-requests/${id}/${kind}`, { method: "POST", ...(body ? { body: JSON.stringify(body) } : {}) }, BillRequestDetail);
    },
    onSuccess: (r, v) => { refresh(); setAction(null); toast.success({ submit: "Sent to the office", cancel: "Request cancelled", approve: "Request approved", reject: "Request rejected", post: `Billed as ${r.orderNumber ?? "an order"}; stock deducted` }[v.kind]); },
    onError: e => { refresh(); setAction(null); toast.error(errorText(e)); },
  });
  const reraise = useMutation({
    mutationFn: async () => { const r = d.data!; return api("/bill-requests", { method: "POST", body: JSON.stringify({ customerId: r.customerId, notes: r.notes ?? undefined, correctsRequestId: r.id, items: r.items.map(i => ({ productId: i.productId, packagingOptionId: i.packagingOptionId, quantity: i.quantity })) }) }, BillRequestDetail); },
    onSuccess: n => { refresh(); toast.success(`${n.requestNumber} created as a draft. Check it and send it again.`); nav(`/bill-requests/${n.id}/edit`); },
    onError: e => toast.error(errorText(e)),
  });
  if (d.isLoading) return <SkeletonRows />;
  if (d.isError || !d.data) return <Card><ErrorState error={d.error} onRetry={() => d.refetch()} /></Card>;
  const r = d.data, s = r.status, owner = maker && !reviewer;
  const btn: Record<string, string> = { submit: "Send to the office", cancel: "Cancel request", approve: "Approve", reject: "Reject", post: "Bill and deduct stock" };
  return (
    <>
      <PageHeader title={<>{r.requestNumber} <RequestBadge status={s} /></>} crumbs={[{ to: "/bill-requests", label: "Bill requests" }, { label: r.requestNumber }]}
        subtitle={`${r.shopName ?? "Shop"}${r.salesmanName && reviewer ? ` · ${r.salesmanName}` : ""}`}
        actions={<div className="x-actions no-print">
          {owner && r.editable && <LinkButton to={`/bill-requests/${r.id}/edit`} variant="secondary" icon="edit">Edit draft</LinkButton>}
          {owner && s === "DRAFT" && <Button icon="check" onClick={() => setAction("submit")}>Send to the office</Button>}
          {owner && (s === "DRAFT" || s === "SUBMITTED") && <Button variant="danger-outline" onClick={() => setAction("cancel")}>Cancel</Button>}
          {owner && (s === "REJECTED" || s === "CANCELLED") && <Button variant="secondary" icon="refresh" loading={reraise.isPending} onClick={() => reraise.mutate()}>Correct and raise again</Button>}
          {reviewer && s === "SUBMITTED" && <><Button icon="check" onClick={() => setAction("approve")}>Approve</Button><Button variant="danger-outline" onClick={() => setAction("reject")}>Reject</Button></>}
          {reviewer && s === "APPROVED" && <><Button icon="rupee" onClick={() => setAction("post")}>Bill and deduct stock</Button><Button variant="danger-outline" onClick={() => setAction("cancel")}>Cancel</Button></>}
          {(s === "FULFILLED" || s === "APPROVED") && <Button variant="secondary" icon="file" onClick={() => window.print()}>Print / save as PDF</Button>}
          {can("invoice:manage") && s === "FULFILLED" && !r.invoiceNumber && <LinkButton variant="secondary" icon="file" to={`/invoices/new?billRequestId=${r.id}`}>Create invoice</LinkButton>}
        </div>} />
      {s === "DRAFT" && <Banner tone="info">This is a draft. You can still change it. It is not an invoice and no stock has moved.</Banner>}
      {s === "SUBMITTED" && <Banner tone="warn">Waiting for the office. The request is locked while it is reviewed; cancel it and raise a new one to change it.</Banner>}
      {s === "APPROVED" && <Banner tone="info">Approved by {r.reviewedByName ?? "the office"}. Stock is deducted from the vehicle when the office bills it, not before.</Banner>}
      {s === "FULFILLED" && <Banner tone="success">Billed{r.orderNumber ? ` as ${r.orderNumber}` : ""}{r.invoiceNumber ? ` · invoice ${r.invoiceNumber}` : ""}. Stock was deducted from the vehicle once.</Banner>}
      {(s === "REJECTED") && <Banner tone="danger"><b>Rejected{r.reviewedByName ? ` by ${r.reviewedByName}` : ""}.</b> {r.reviewNote}</Banner>}
      {s === "CANCELLED" && <Banner tone="warn">Cancelled{r.cancelReason ? `: ${r.cancelReason}` : "."}</Banner>}
      <div className="x-grid main-side">
        <Card>
          <CardHead title="Products" sub={`${r.lineCount} ${r.lineCount === 1 ? "line" : "lines"} · ${r.pieces} pieces`} />
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Request lines"><thead><tr><th>Product</th><th>Unit</th><th className="num">Quantity</th><th className="num">Pieces</th></tr></thead><tbody>
            {r.items.map(i => <tr key={i.id}><td className="lead">{i.productName}<div className="muted small">{i.productCode}</div></td><td data-label="Unit">{i.unitName}</td><td className="num" data-label="Quantity">{i.quantity}</td><td className="num" data-label="Pieces">{i.pieces}</td></tr>)}
          </tbody></table></div>
          {r.notes && <div style={{ padding: "0 16px 16px" }}><div className="muted small">Note</div>{r.notes}</div>}
          {r.correctsRequestNumber && <div className="muted small" style={{ padding: "0 16px 16px" }}>Raised again after {r.correctsRequestNumber}.</div>}
        </Card>
        <Card className="no-print">
          <CardHead title="History" />
          <ol className="x-timeline">{r.events.map(e => <li key={e.id}><b>{eventLabel(e.event)}</b><div className="muted small">{e.actorName ?? "Office"} · {formatDateTime(e.createdAt)}</div>{e.note && <div className="small">{e.note}</div>}</li>)}</ol>
        </Card>
      </div>
      {action && <ConfirmDialog title={btn[action]!} confirmLabel={btn[action]!} danger={action === "reject" || action === "cancel"} busy={run.isPending} onClose={() => setAction(null)}
        reason={action === "reject" ? { label: "Reason (shown to the salesman)", min: 3 } : undefined} onConfirm={t => run.mutate({ kind: action, text: t })}>
        <p style={{ margin: 0 }}>{{ submit: "Once sent, you cannot edit this request. To change it you would cancel it and raise a new one.", cancel: "The request will be cancelled. No stock has moved, so nothing needs to be put back.", approve: "The salesman can then be billed. Stock moves only when you bill it.", reject: "The salesman will see your reason and can raise a corrected request.", post: "This creates the delivered sale and deducts the stock from the salesman's vehicle. It can happen only once." }[action]}</p>
      </ConfirmDialog>}
    </>
  );
}
