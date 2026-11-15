import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { Approvals } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime, money } from "../../lib/format.ts";
import { RetailerPriceModal } from "../catalogue/PriceModals.tsx";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, errorText, ErrorState, PageHeader, SkeletonRows, useToast } from "../../components/ui.tsx";

type Target = { kind: "product" | "price" | "change"; id: string; label: string };
const FIELD_LABEL: Record<string, string> = { name: "Name", description: "Description", barcode: "Barcode", category_id: "Category", brand_id: "Brand", manufacturer_id: "Manufacturer", image_file_id: "Product image" };
const PATH = { product: "products", price: "prices", change: "change-requests" } as const;

export function ApprovalsPage() {
  const can = useCan(), admin = can("product:approve"), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["approvals"], queryFn: () => api("/approvals", {}, Approvals), refetchInterval: 30_000 });
  const [reject, setReject] = useState<Target | null>(null), [setPrice, setSetPrice] = useState<{ id: string; productId: string; name: string; caseMrp: string | null } | null>(null);
  const done = (msg: string) => { for (const k of ["approvals", "products", "product", "prices", "dashboard"]) qc.invalidateQueries({ queryKey: [k] }); setReject(null); toast.success(msg); };
  const approve = useMutation({ mutationFn: (t: Target) => apiVoid(`/${PATH[t.kind]}/${t.id}/approve`, { method: "POST" }), onSuccess: (_d, t) => done(`Approved: ${t.label}`), onError: e => toast.error(errorText(e)) });
  const decline = useMutation({ mutationFn: ({ t, reason }: { t: Target; reason: string }) => apiVoid(`/${PATH[t.kind]}/${t.id}/reject`, { method: "POST", body: JSON.stringify({ reason }) }), onSuccess: (_d, v) => done(`Rejected: ${v.t.label}`), onError: e => toast.error(errorText(e)) });
  const a = q.data;
  const buttons = (t: Target) => admin ? <span style={{ display: "inline-flex", gap: 8 }}><Button sm variant="danger-outline" onClick={() => setReject(t)}>Reject</Button><Button sm loading={approve.isPending && approve.variables?.id === t.id} onClick={() => approve.mutate(t)}>Approve</Button></span> : <span className="muted small">Waiting for an administrator</span>;
  return (
    <>
      <PageHeader title="Approvals" subtitle="New products, price changes and product edits proposed by office staff. Nothing reaches the catalogue until an administrator approves it." />
      {q.isLoading ? <Card><SkeletonRows onRetry={() => q.refetch()} /></Card> : q.isError ? <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card> : a && (
        <div className="x-stack">
          {a.total === 0 && <Card><EmptyState icon="check" title="Nothing is waiting for approval">You are all caught up.</EmptyState></Card>}
          {a.products.length > 0 && <Card><CardHead title="New products" sub={`${a.products.length} waiting`} /><div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th>Proposed by</th><th>When</th><th /></tr></thead><tbody>
            {a.products.map(p => <tr key={p.id}><td className="lead"><Link className="name" to={`/products/${p.id}`}>{p.name}</Link><div className="muted small">{p.productCode}</div></td><td data-label="Proposed by">{p.createdByName ?? "—"}</td><td data-label="When" className="muted">{formatDateTime(p.createdAt)}</td><td data-label="" className="num">{buttons({ kind: "product", id: p.id, label: p.name })}</td></tr>)}</tbody></table></div></Card>}
          {a.prices.length > 0 && <Card><CardHead title="Price changes" sub={`${a.prices.length} waiting`} /><div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th className="num">Piece MRP</th><th className="num">Case MRP</th><th className="num">Retailer price / case</th><th className="num">Distributor price / case</th><th>Proposed by</th><th /></tr></thead><tbody>
            {a.prices.map(p => <tr key={p.id}><td className="lead"><Link className="name" to={`/products/${p.productId}`}>{p.productName}</Link><div className="muted small">{p.productCode}</div></td><td className="num" data-label="Piece MRP">{p.pieceMrp ? money(p.pieceMrp) : "—"}</td><td className="num" data-label="Case MRP">{p.caseMrp ? money(p.caseMrp) : "—"}</td>
              <td className="num strong" data-label="Retailer price / case">{p.retailerCasePrice ? money(p.retailerCasePrice) : <Badge tone="warn">Pending retailer price</Badge>}{p.currentRetailerCasePrice && <div className="muted small">now {money(p.currentRetailerCasePrice)}</div>}</td><td className="num" data-label="Distributor price / case">{p.distributorCasePrice ? money(p.distributorCasePrice) : "—"}</td><td data-label="Proposed by">{p.createdByName ?? "—"}</td>
              <td data-label="" className="num">{p.retailerCasePrice ? buttons({ kind: "price", id: p.id, label: `${p.productName} price` }) : admin ? <span style={{ display: "inline-flex", gap: 8 }}><Button sm variant="danger-outline" onClick={() => setReject({ kind: "price", id: p.id, label: `${p.productName} price` })}>Reject</Button><Button sm onClick={() => setSetPrice({ id: p.id, productId: p.productId, name: p.productName, caseMrp: p.caseMrp })}>Set retailer price</Button></span> : <span className="muted small">Waiting for the retailer price</span>}</td></tr>)}</tbody></table></div></Card>}
          {a.changeRequests.length > 0 && <Card><CardHead title="Product edits" sub={`${a.changeRequests.length} waiting`} /><div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th>Requested change</th><th>Requested by</th><th /></tr></thead><tbody>
            {a.changeRequests.map(c => <tr key={c.id}><td className="lead">{c.productId ? <Link className="name" to={`/products/${c.productId}`}>{c.productName}</Link> : "—"}<div className="muted small">{c.productCode}</div></td>
              <td data-label="Change">{Object.entries(c.proposedData).map(([k, v]) => <div key={k}><span className="muted">{FIELD_LABEL[k] ?? k}:</span> {k.endsWith("_id") ? <span className="muted">(new selection)</span> : String(v ?? "cleared")}</div>)}</td><td data-label="Requested by">{c.requestedByName ?? "—"}</td><td data-label="" className="num">{buttons({ kind: "change", id: c.id, label: c.productName ?? "edit" })}</td></tr>)}</tbody></table></div></Card>}
          {a.stockInwards > 0 && <Banner tone="info"><b>{a.stockInwards} stock inward {a.stockInwards === 1 ? "record is" : "records are"} waiting.</b> The stock inward screens are under development; approval will appear here when they are ready.</Banner>}
        </div>)}
      {setPrice && <RetailerPriceModal priceId={setPrice.id} productId={setPrice.productId} productName={setPrice.name} caseMrp={setPrice.caseMrp} onClose={() => setSetPrice(null)} />}
      {reject && <ConfirmDialog title="Reject this?" confirmLabel="Reject" danger busy={decline.isPending} reason={{ label: "Reason (shown to the person who proposed it)", min: 3 }} onClose={() => setReject(null)} onConfirm={r => decline.mutate({ t: reject, reason: r! })}><span>{reject.label}</span></ConfirmDialog>}
    </>
  );
}
