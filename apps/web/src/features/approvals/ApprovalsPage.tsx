import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { Approvals } from "@inaivo/contracts";
import { api, apiVoid, ApiError } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime, money } from "../../lib/format.ts";
import { RetailerPriceModal } from "../catalogue/PriceModals.tsx";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, errorText, ErrorState, PageHeader, SkeletonRows, useToast } from "../../components/ui.tsx";

type Target = { kind: "product" | "price" | "change"; id: string; label: string };
const PATH = { product: "products", price: "prices", change: "change-requests" } as const;

export function ApprovalsPage() {
  const can = useCan(), admin = can("product:approve"), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["approvals"], queryFn: () => api("/approvals", {}, Approvals), refetchInterval: 30_000 });
  const [reject, setReject] = useState<Target | null>(null), [confirmApprove, setConfirmApprove] = useState<Target | null>(null), [stale, setStale] = useState<Target | null>(null), [setPrice, setSetPrice] = useState<{ id: string; productId: string; name: string; caseMrp: string | null } | null>(null);
  const done = (msg: string) => { for (const k of ["approvals", "products", "product", "prices", "dashboard", "notifications"]) qc.invalidateQueries({ queryKey: [k] }); setReject(null); setConfirmApprove(null); setStale(null); toast.success(msg); };
  const approve = useMutation({ mutationFn: ({ t, ack }: { t: Target; ack?: boolean }) => apiVoid(`/${PATH[t.kind]}/${t.id}/approve`, { method: "POST", ...(ack ? { body: JSON.stringify({ acknowledgeConflict: true }) } : {}) }), onSuccess: (_d, v) => done(`Approved: ${v.t.label}`),
    onError: (e, v) => { setConfirmApprove(null); if (e instanceof ApiError && e.code === "STALE_REQUEST") setStale(v.t); else toast.error(errorText(e)); } });
  const decline = useMutation({ mutationFn: ({ t, reason }: { t: Target; reason: string }) => apiVoid(`/${PATH[t.kind]}/${t.id}/reject`, { method: "POST", body: JSON.stringify({ reason }) }), onSuccess: (_d, v) => done(`Rejected: ${v.t.label}`), onError: e => toast.error(errorText(e)) });
  const a = q.data;
  const buttons = (t: Target) => admin ? <span style={{ display: "inline-flex", gap: 8 }}><Button sm variant="danger-outline" onClick={() => setReject(t)}>Reject</Button><Button sm loading={approve.isPending && approve.variables?.t.id === t.id} onClick={() => setConfirmApprove(t)}>Approve</Button></span> : <span className="muted small">Waiting for an administrator</span>;
  return (
    <>
      <PageHeader title="Approvals" subtitle="New products, price changes and product edits proposed by office staff. Nothing reaches the catalogue until an administrator approves it." />
      {q.isLoading ? <Card><SkeletonRows onRetry={() => q.refetch()} /></Card> : q.isError ? <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card> : a && (
        <div className="x-stack">
          {a.total === 0 && <Card><EmptyState icon="check" title="Nothing is waiting for approval">You are all caught up.</EmptyState></Card>}
          {a.products.length > 0 && <Card><CardHead title="New products" sub={`${a.products.length} waiting`} /><div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th>Proposed by</th><th>When</th><th /></tr></thead><tbody>
            {a.products.map(p => <tr key={p.id}><td className="lead"><Link className="name" to={`/products/${p.id}`}>{p.name}</Link><div className="muted small">{p.productCode}</div></td><td data-label="Proposed by">{p.createdByName ?? "—"}</td><td data-label="When" className="muted">{formatDateTime(p.createdAt)}</td><td data-label="" className="num">{buttons({ kind: "product", id: p.id, label: p.name })}</td></tr>)}</tbody></table></div></Card>}
          {a.prices.length > 0 && <Card><CardHead title="Price changes (Price Change requests)" sub={`${a.prices.length} waiting`} /><div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th className="num">Piece MRP</th><th className="num">Case MRP</th><th className="num">Retailer price / case</th><th>Proposed by</th><th /></tr></thead><tbody>
            {a.prices.map(p => <tr key={p.id}><td className="lead"><Link className="name" to={`/products/${p.productId}`}>{p.productName}</Link><div className="muted small">{p.productCode}</div></td><td className="num" data-label="Piece MRP">{p.pieceMrp ? money(p.pieceMrp) : "—"}{p.currentPieceMrp && p.currentPieceMrp !== p.pieceMrp && <div className="muted small">now {money(p.currentPieceMrp)}</div>}</td><td className="num" data-label="Case MRP">{p.caseMrp ? money(p.caseMrp) : "—"}{p.currentCaseMrp && p.currentCaseMrp !== p.caseMrp && <div className="muted small">now {money(p.currentCaseMrp)}</div>}</td>
              <td className="num strong" data-label="Retailer price / case">{p.retailerCasePrice ? money(p.retailerCasePrice) : <Badge tone="warn">Price not yet approved</Badge>}{p.currentRetailerCasePrice && <div className="muted small">now {money(p.currentRetailerCasePrice)}</div>}</td><td data-label="Proposed by">{p.createdByName ?? "—"}</td>
              <td data-label="" className="num">{p.retailerCasePrice ? buttons({ kind: "price", id: p.id, label: `${p.productName} price` }) : admin ? <span style={{ display: "inline-flex", gap: 8 }}><Button sm variant="danger-outline" onClick={() => setReject({ kind: "price", id: p.id, label: `${p.productName} price` })}>Reject</Button><Button sm onClick={() => setSetPrice({ id: p.id, productId: p.productId, name: p.productName, caseMrp: p.caseMrp })}>Set retailer price</Button></span> : <span className="muted small">Waiting for the retailer price</span>}</td></tr>)}</tbody></table></div></Card>}
          {a.changeRequests.length > 0 && <Card><CardHead title="Product modifications" sub={`${a.changeRequests.length} waiting`} /><div className="x-stack" style={{ padding: 14 }}>
            {a.changeRequests.map(c => <div key={c.id} className="x-card x-card-pad" data-testid="change-request" style={{ display: "grid", gap: 10 }}>
              <div style={{ display: "flex", gap: 10, flexWrap: "wrap", alignItems: "center", justifyContent: "space-between" }}>
                <div>{c.productId ? <Link className="name" to={`/products/${c.productId}`}>{c.productName}</Link> : "—"} <span className="muted small">{c.productCode}</span>
                  <div className="muted small">{c.requestType ?? "Product Modification"} · requested by {c.requestedByName ?? "—"} · {c.createdAt ? formatDateTime(c.createdAt) : ""}</div></div>
                <span style={{ display: "inline-flex", gap: 8, alignItems: "center" }}><Badge tone="warn">{c.status ?? "PENDING"}</Badge>{buttons({ kind: "change", id: c.id, label: c.productName ?? "edit" })}</span>
              </div>
              {c.conflict && <Banner tone="warn"><b>This product was changed after the request was made.</b> Check the current values before approving.</Banner>}
              <div className="x-table-wrap"><table className="x-table cards" aria-label="Field comparison"><thead><tr><th>Field</th><th>Current (approved)</th><th>Requested</th></tr></thead><tbody>
                {(c.changes ?? []).map(f => <tr key={f.field}><td className="lead" data-label="Field">{f.label}{f.conflict && <div className="small" style={{ color: "#b4412b" }}>Changed since the request</div>}</td><td data-label="Current">{f.current ?? <span className="muted">—</span>}</td><td data-label="Requested" className="strong">{f.requested ?? <span className="muted">cleared</span>}</td></tr>)}
              </tbody></table></div>
            </div>)}</div></Card>}
          {a.stockInwards > 0 && <Banner tone="info"><b>{a.stockInwards} stock inward {a.stockInwards === 1 ? "record is" : "records are"} waiting.</b> The stock inward screens are under development; approval will appear here when they are ready.</Banner>}
        </div>)}
      {setPrice && <RetailerPriceModal priceId={setPrice.id} productId={setPrice.productId} productName={setPrice.name} caseMrp={setPrice.caseMrp} onClose={() => setSetPrice(null)} />}
      {confirmApprove && <ConfirmDialog title="Approve this?" confirmLabel="Approve" busy={approve.isPending} onClose={() => setConfirmApprove(null)} onConfirm={() => approve.mutate({ t: confirmApprove })}><span>{confirmApprove.label}. {confirmApprove.kind === "price" ? "The new price becomes the active price from now on; the old price stays in the history." : confirmApprove.kind === "change" ? "Only the requested fields are applied to the product." : "The product becomes available."}</span></ConfirmDialog>}
      {stale && <ConfirmDialog title="Product changed since this request" confirmLabel="Approve anyway" danger busy={approve.isPending} onClose={() => setStale(null)} onConfirm={() => approve.mutate({ t: stale, ack: true })}><span>{stale.label} was edited after this request was made, so the approved values are no longer the ones the requester saw. Approving applies the requested fields on top of the current product. Reject it instead if the request is out of date.</span></ConfirmDialog>}
      {reject && <ConfirmDialog title="Reject this?" confirmLabel="Reject" danger busy={decline.isPending} reason={{ label: reject.kind === "change" ? "Reason (optional, shown to the requester)" : "Reason (shown to the person who proposed it)", min: reject.kind === "change" ? 0 : 3 }} onClose={() => setReject(null)} onConfirm={r => decline.mutate({ t: reject, reason: r! })}><span>{reject.label}</span></ConfirmDialog>}
    </>
  );
}
