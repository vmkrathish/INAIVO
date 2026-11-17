import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useParams } from "react-router-dom";
import { z } from "zod";
import { PriceHistory, Product } from "@inaivo/contracts";
import { api, apiUpload, apiVoid, ApiError } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, money } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ConfirmDialog, DemoTag, errorText, ErrorState, LinkButton, Modal, PageHeader, PageLoader, Skeleton, SkeletonRows, StatusBadge, Tabs, Thumb, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";
import { PriceHistoryModal, PriceModal, RetailerPriceModal } from "./PriceModals.tsx";

export function ProductDetailPage() {
  const { id } = useParams(), can = useCan(), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["product", id], queryFn: () => api(`/products/${id}`, {}, Product), retry: false });
  const [tab, setTab] = useState<"overview" | "history">("overview");
  const [modal, setModal] = useState<null | "price" | "image" | "reject" | "rejectPrice" | "deactivate" | "history" | "retailer">(null);
  const [file, setFile] = useState<File | null>(null);
  const refresh = () => { for (const k of ["product", "products", "prices", "approvals", "dashboard"]) qc.invalidateQueries({ queryKey: [k] }); };
  const act = useMutation({
    mutationFn: async (a: { run: () => Promise<unknown>; ok: string }) => { await a.run(); return a.ok; },
    onSuccess: (ok) => { refresh(); setModal(null); setFile(null); toast.success(ok); },
    onError: (e) => toast.error(errorText(e)),
  });
  if (q.isLoading) return <PageLoader label="Loading product" />;
  if (q.isError) {
    const missing = q.error instanceof ApiError && q.error.status === 404;
    return <><PageHeader title="Product" crumbs={[{ to: "/products", label: "Products" }]} /><Card><ErrorState error={missing ? new Error("This product was not found, or it is not approved yet.") : q.error} onRetry={missing ? undefined : () => q.refetch()} /></Card></>;
  }
  const p = q.data!, staff = can("product:write"), admin = can("product:approve");
  const post = (path: string, body?: unknown) => () => apiVoid(path, { method: "POST", body: body ? JSON.stringify(body) : undefined });
  return (
    <>
      <PageHeader crumbs={[{ to: "/products", label: "Products" }, { label: p.productCode }]} title={<>{p.name}{p.productCode.startsWith("DEMO-") && <span style={{ marginLeft: 12, verticalAlign: "middle" }}><DemoTag /></span>}</>}
        actions={staff && <>
          <LinkButton to={`/products/${p.id}/edit`} variant="secondary" icon="edit">Edit</LinkButton>
          <Button variant="secondary" icon="image" onClick={() => setModal("image")}>{p.imageFileId ? "Replace image" : "Add image"}</Button>
          <Button variant="secondary" icon="rupee" onClick={() => setModal("price")}>Propose price</Button>
          {admin && p.status === "PENDING" && <><Button variant="danger-outline" onClick={() => setModal("reject")}>Reject</Button><Button icon="check" loading={act.isPending} onClick={() => act.mutate({ run: post(`/products/${p.id}/approve`), ok: "Product approved." })}>Approve</Button></>}
          {admin && (p.status === "APPROVED" || p.status === "INACTIVE") && <Button variant={p.status === "APPROVED" ? "danger-outline" : "secondary"} onClick={() => p.status === "APPROVED" ? setModal("deactivate") : act.mutate({ run: () => api(`/products/${p.id}`, { method: "PATCH", body: JSON.stringify({ status: "APPROVED" }) }, Product), ok: "Product activated." })}>{p.status === "APPROVED" ? "Deactivate" : "Activate"}</Button>}
        </>} />
      {p.status === "PENDING" && <Banner tone="warn"><b>Waiting for approval.</b> Customers and salesmen cannot see this product until an administrator approves it.</Banner>}
      {p.status === "REJECTED" && <Banner tone="danger"><b>Rejected{p.rejectionReason ? `: ${p.rejectionReason}` : "."}</b> {staff && "Edit the product and it goes back for approval."}</Banner>}
      {staff && p.pendingChangeRequests > 0 && <Banner tone="info">{p.pendingChangeRequests} change{p.pendingChangeRequests > 1 ? "s are" : " is"} waiting for an administrator's approval.</Banner>}
      {staff && p.pendingPrice && <Banner tone="warn"><div style={{ display: "flex", gap: 12, alignItems: "center", flexWrap: "wrap" }}><div style={{ flex: 1 }}><b>A price change is waiting for approval:</b> piece MRP {p.pendingPrice.pieceMrp ? money(p.pendingPrice.pieceMrp) : "—"}, case MRP {p.pendingPrice.caseMrp ? money(p.pendingPrice.caseMrp) : "—"}, retailer price per case {p.pendingPrice.retailerCasePrice ? <b>{money(p.pendingPrice.retailerCasePrice)}</b> : <b>not entered yet (Price not yet approved)</b>}{staff && p.pendingPrice.distributorCasePrice ? <>, distributor price per case {money(p.pendingPrice.distributorCasePrice)}</> : null}.</div>
        {admin && <><Button sm variant="danger-outline" onClick={() => setModal("rejectPrice")}>Reject</Button>{!p.pendingPrice.retailerCasePrice && <Button sm onClick={() => setModal("retailer")}>Set retailer price</Button>}<Button sm disabled={!p.pendingPrice.retailerCasePrice} loading={act.isPending} onClick={() => act.mutate({ run: post(`/prices/${p.pendingPrice!.id}/approve`), ok: "Price approved and now in effect." })}>Approve price</Button></>}</div></Banner>}
      <Card>
        <div className="x-hero">
          <Thumb fileId={p.imageFileId} name={p.name} size="lg" />
          <div className="x-hero-body">
            <div style={{ display: "flex", gap: 10, alignItems: "center", flexWrap: "wrap" }}><StatusBadge status={p.status} /><span className="muted">{p.productCode}</span></div>
            {p.description && <p style={{ margin: "10px 0 0", color: "var(--ink-2)" }}>{p.description}</p>}
            <div className="x-price-grid" aria-label="Pricing">
              <div><div className="k">Pieces per case</div><div className="v">{p.piecesPerCase ?? "—"}</div></div>
              <div><div className="k">Individual piece MRP</div><div className="v">{p.pieceMrp ? money(p.pieceMrp) : "—"}</div></div>
              <div><div className="k">Total case MRP</div><div className="v">{p.caseMrp ? money(p.caseMrp) : "—"}</div><div className="h">piece MRP × pieces per case</div></div>
              <div><div className="k">Retailer selling price / case</div><div className="v accent">{p.retailerCasePrice ? money(p.retailerCasePrice) : <span className="muted">Price not yet approved</span>}</div>{p.priceEffectiveFrom && <div className="h">in effect since {formatDate(p.priceEffectiveFrom)}</div>}</div>
              {admin && <div><div className="k">Distributor purchase cost / case</div><div className="v">{p.distributorCasePrice ? money(p.distributorCasePrice) : "—"}</div><div className="h">internal; not a selling price</div></div>}
            </div>
            {!p.retailerCasePrice && <div className="muted small" style={{ marginTop: 10 }}>No approved price yet{p.pendingPrice ? " (one is waiting for approval)" : ""}.</div>}
          </div>
        </div>
      </Card>
      {staff && <div style={{ marginTop: 18 }}><Tabs value={tab} onChange={setTab} tabs={[{ value: "overview", label: "Overview" }, { value: "history", label: "Price history" }]} /></div>}
      {tab === "overview" || !staff ? (
        <div className="x-grid cols-2" style={{ marginTop: staff ? 0 : 18 }}>
          <Card><CardHead title="Product details" /><div className="x-card-pad"><dl className="x-dl">
            <dt>Product code</dt><dd>{p.productCode}</dd><dt>Barcode</dt><dd>{p.barcode ?? "—"}</dd><dt>Category</dt><dd>{p.category ?? "—"}</dd><dt>Brand</dt><dd>{p.brand ?? "—"}</dd><dt>Manufacturer</dt><dd>{p.manufacturer ?? "—"}</dd>
            <dt>HSN code</dt><dd>{p.hsnCode ?? <span className="muted">Not configured</span>}</dd><dt>Tax</dt><dd>{p.hsnCode ? `${p.taxRate}%` : <span className="muted">Not configured: no tax is assumed</span>}</dd>
          </dl></div></Card>
          {staff && <Card><CardHead title="Ordering units" sub="Internal: used when orders are processed" /><div className="x-card-pad"><dl className="x-dl">
            <dt>{/glass bottle/i.test(p.name) ? "Full tray" : "Full case"}</dt><dd>{p.packaging.piecesPerCase ? `${p.packaging.piecesPerCase} Qty / ${/glass bottle/i.test(p.name) ? "Tray" : "Case"}` : "Not confirmed yet"}</dd><dt>Half case</dt><dd>{p.packaging.halfCasePieces ? `${p.packaging.halfCasePieces} pieces` : <span className="muted">Not offered</span>}</dd>
            <dt>Quarter case</dt><dd>{p.packaging.quarterCasePieces ? `${p.packaging.quarterCasePieces} pieces` : <span className="muted">Not offered</span>}</dd><dt>Single piece</dt><dd>1 piece</dd></dl>
            <p className="muted small" style={{ margin: "14px 0 0" }}>Prices for these units follow from the retailer price per case when an order is processed. They are not listed in the catalogue.</p></div></Card>}
        </div>
      ) : <Card><PriceHistoryInline product={p} /></Card>}

      {modal === "price" && <PriceModal product={p} onClose={() => setModal(null)} />}
      {modal === "retailer" && p.pendingPrice && <RetailerPriceModal priceId={p.pendingPrice.id} productId={p.id} productName={p.name} caseMrp={p.pendingPrice.caseMrp} onClose={() => setModal(null)} />}
      {modal === "history" && <PriceHistoryModal product={p} onClose={() => setModal(null)} />}
      {modal === "image" && <Modal title={p.imageFileId ? "Replace product image" : "Add product image"} onClose={() => { setModal(null); setFile(null); }}
        footer={<><Button variant="secondary" onClick={() => { setModal(null); setFile(null); }}>Cancel</Button><Button disabled={!file} loading={act.isPending} onClick={() => act.mutate({ run: async () => { const fid = await apiUpload(file!, "product_image"); await api(`/products/${p.id}/image`, { method: "PUT", body: JSON.stringify({ fileId: fid }) }, Product); },
          ok: admin || p.status === "PENDING" || p.status === "REJECTED" ? "Image saved." : "Image submitted for approval." })}>Save image</Button></>}>
        <ImagePicker file={file} onFile={setFile} currentFileId={p.imageFileId} name={p.name} maxMb={3} />
        {!admin && p.status !== "PENDING" && p.status !== "REJECTED" && <div className="muted small" style={{ marginTop: 12 }}>This product is approved, so the new image goes to an administrator for approval first.</div>}
      </Modal>}
      {modal === "reject" && <ConfirmDialog title="Reject this product?" confirmLabel="Reject product" danger busy={act.isPending} reason={{ label: "Reason (shown to the person who proposed it)", min: 3 }} onClose={() => setModal(null)}
        onConfirm={(r) => act.mutate({ run: post(`/products/${p.id}/reject`, { reason: r }), ok: "Product rejected." })}><span>{p.name} will not appear in the catalogue.</span></ConfirmDialog>}
      {modal === "rejectPrice" && p.pendingPrice && <ConfirmDialog title="Reject this price?" confirmLabel="Reject price" danger busy={act.isPending} reason={{ label: "Reason", min: 3 }} onClose={() => setModal(null)}
        onConfirm={(r) => act.mutate({ run: post(`/prices/${p.pendingPrice!.id}/reject`, { reason: r }), ok: "Price rejected." })}><span>The current price stays in effect.</span></ConfirmDialog>}
      {modal === "deactivate" && <ConfirmDialog title="Deactivate this product?" confirmLabel="Deactivate" danger busy={act.isPending} onClose={() => setModal(null)}
        onConfirm={() => act.mutate({ run: () => api(`/products/${p.id}`, { method: "PATCH", body: JSON.stringify({ status: "INACTIVE" }) }, Product), ok: "Product deactivated." })}><span>{p.name} will disappear from the catalogue for customers and salesmen. You can activate it again at any time.</span></ConfirmDialog>}
    </>
  );
}

function PriceHistoryInline({ product }: { product: z.infer<typeof Product> }) {
  const admin = useCan()("product:approve");
  const q = useQuery({ queryKey: ["prices", product.id], queryFn: () => api(`/products/${product.id}/prices`, {}, z.array(PriceHistory)) });
  if (q.isLoading) return <SkeletonRows rows={3} onRetry={() => q.refetch()} />;
  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  return (
    <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Proposed</th><th className="num">Piece MRP</th><th className="num">Case MRP</th><th className="num">Pieces / case</th><th className="num">Retailer price / case</th>{admin && <th className="num">Distributor cost / case</th>}<th>Status</th><th>Proposed by</th><th>Approved by</th></tr></thead><tbody>
      {q.data!.map(h => <tr key={h.id}><td className="lead">{formatDate(h.createdAt)}<div className="muted small">{h.approvalStatus === "APPROVED" ? `Effective ${formatDate(h.effectiveFrom)}${h.effectiveTo ? ` – ${formatDate(h.effectiveTo)}` : " onwards"}` : h.rejectionReason ? `Reason: ${h.rejectionReason}` : "Waiting for approval"}</div></td>
        <td className="num" data-label="Piece MRP">{h.pieceMrp ? money(h.pieceMrp) : "—"}</td><td className="num" data-label="Case MRP">{h.caseMrp ? money(h.caseMrp) : "—"}</td><td className="num" data-label="Pieces / case">{h.piecesPerCase ?? "—"}</td>
        <td className="num strong" data-label="Retailer price / case">{h.retailerCasePrice ? money(h.retailerCasePrice) : <span className="muted">Pending</span>}</td>{admin && <td className="num" data-label="Distributor cost / case">{h.distributorCasePrice ? money(h.distributorCasePrice) : "—"}</td>}<td data-label="Status"><StatusBadge status={h.approvalStatus} /></td><td data-label="Proposed by">{h.createdByName ?? "—"}</td><td data-label="Approved by">{h.approvedByName ?? "—"}</td></tr>)}
    </tbody></table></div>
  );
}
