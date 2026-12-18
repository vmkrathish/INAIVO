import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link, useParams } from "react-router-dom";
import { z } from "zod";
import { PriceHistory, Product } from "@inaivo/contracts";
import { api, apiUpload, apiVoid, ApiError } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, money } from "../../lib/format.ts";
import { Banner, Button, Card, ConfirmDialog, DemoTag, errorText, ErrorState, LinkButton, Modal, PageHeader, PageLoader, SkeletonRows, StatusBadge, Tabs, Thumb, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";
import { PriceHistoryModal, PriceModal, RetailerPriceModal } from "./PriceModals.tsx";
import { Icon } from "../../components/Icon.tsx";
import { InfoGroup, type PTone } from "./product-kit.tsx";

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
  const glass = /glass bottle/i.test(p.name);
  return (
    <>
      <div className="x-crumb" style={{ marginBottom: 10 }}><Link to="/products">Products</Link> / {p.productCode}</div>
      {p.status === "PENDING" && <Banner tone="warn"><b>Waiting for approval.</b> Customers and salesmen cannot see this product until an administrator approves it.</Banner>}
      {p.status === "REJECTED" && <Banner tone="danger"><b>Rejected{p.rejectionReason ? `: ${p.rejectionReason}` : "."}</b> {staff && "Edit the product and it goes back for approval."}</Banner>}
      {staff && p.pendingChangeRequests > 0 && <Banner tone="info">{p.pendingChangeRequests} change{p.pendingChangeRequests > 1 ? "s are" : " is"} waiting for an administrator's approval.</Banner>}
      {staff && p.pendingPrice && <Banner tone="warn"><div style={{ display: "flex", gap: 12, alignItems: "center", flexWrap: "wrap" }}><div style={{ flex: 1 }}><b>A price change is waiting for approval:</b> piece MRP {p.pendingPrice.pieceMrp ? money(p.pendingPrice.pieceMrp) : "—"}, case MRP {p.pendingPrice.caseMrp ? money(p.pendingPrice.caseMrp) : "—"}, retailer price per case {p.pendingPrice.retailerCasePrice ? <b>{money(p.pendingPrice.retailerCasePrice)}</b> : <b>not entered yet (Price not yet approved)</b>}.</div>
        {admin && <><Button sm variant="danger-outline" onClick={() => setModal("rejectPrice")}>Reject</Button>{!p.pendingPrice.retailerCasePrice && <Button sm onClick={() => setModal("retailer")}>Set retailer price</Button>}<Button sm disabled={!p.pendingPrice.retailerCasePrice} loading={act.isPending} onClick={() => act.mutate({ run: post(`/prices/${p.pendingPrice!.id}/approve`), ok: "Price approved and now in effect." })}>Approve price</Button></>}</div></Banner>}

      <div className="p-hero x-product-hero" data-testid="product-header">
        <Thumb fileId={p.imageFileId} name={p.name} size="lg" />
        <div className="p-hero-body">
          <div style={{ display: "flex", gap: 10, alignItems: "center", flexWrap: "wrap" }}><StatusBadge status={p.status} />{p.productCode.startsWith("DEMO-") && <DemoTag />}</div>
          <h1>{p.name}</h1>
          <div className="code">Product code {p.productCode}</div>
          <div className="p-chips" aria-label="Classification">
            <span className="p-chip t-purple" data-testid="chip-category"><Icon name="tag" />{p.category ?? "No category"}</span>
            <span className="p-chip t-blue" data-testid="chip-brand"><Icon name="award" />{p.brand ?? "No brand"}</span>
          </div>
          {p.description && <p style={{ margin: "12px 0 0", color: "var(--ink-2)" }}>{p.description}</p>}
          <div className="p-actions" data-testid="product-actions">
            <LinkButton to="/products" variant="secondary">Back to Products</LinkButton>
            {staff && <>
              <LinkButton to={`/products/${p.id}/edit`} icon="edit">Edit</LinkButton>
              <Button variant="secondary" icon="image" onClick={() => setModal("image")}>{p.imageFileId ? "Replace image" : "Add image"}</Button>
              <Button variant="secondary" icon="rupee" onClick={() => setModal("price")}>Propose price</Button>
              {admin && p.status === "PENDING" && <><Button variant="danger-outline" onClick={() => setModal("reject")}>Reject</Button><Button icon="check" loading={act.isPending} onClick={() => act.mutate({ run: post(`/products/${p.id}/approve`), ok: "Product approved." })}>Approve</Button></>}
              {admin && (p.status === "APPROVED" || p.status === "INACTIVE") && <Button variant={p.status === "APPROVED" ? "danger-outline" : "secondary"} onClick={() => p.status === "APPROVED" ? setModal("deactivate") : act.mutate({ run: () => api(`/products/${p.id}`, { method: "PATCH", body: JSON.stringify({ status: "APPROVED" }) }, Product), ok: "Product activated." })}>{p.status === "APPROVED" ? "Deactivate" : "Activate"}</Button>}
            </>}
          </div>
        </div>
      </div>

      <section className="p-sec p-pricing t-green" aria-label="Pricing overview" data-testid="pricing-panel">
        <div className="p-sec-head"><span className="p-sec-ic"><Icon name="rupee" /></span><div><h3>Pricing</h3><div className="sub">Prices in force today. A pending change is shown above and never replaces these until it is approved.</div></div></div>
        <div className="x-price-grid" aria-label="Pricing">
          <div className="t-blue"><div className="k">Pieces per case</div><div className="v">{p.piecesPerCase ?? "—"}</div></div>
          <div className="t-slate"><div className="k">Individual piece MRP</div><div className="v">{p.pieceMrp ? money(p.pieceMrp) : "—"}</div></div>
          <div className="t-slate"><div className="k">Total case MRP</div><div className="v">{p.caseMrp ? money(p.caseMrp) : "—"}</div><div className="h">piece MRP × pieces per case</div></div>
          <div className={p.retailerCasePrice ? "t-green" : "t-amber"}><div className="k">Retailer selling price / case</div><div className="v accent">{p.retailerCasePrice ? money(p.retailerCasePrice) : <span className="muted">Price not yet approved</span>}</div>{p.priceEffectiveFrom && <div className="h">in effect since {formatDate(p.priceEffectiveFrom)}</div>}</div>
        </div>
        {!p.retailerCasePrice && <div className="muted small" style={{ marginTop: 10 }}>No approved price yet{p.pendingPrice ? " (one is waiting for approval)" : ""}.</div>}
        {p.status === "INACTIVE" && <div className="p-warnstrip" data-testid="inactive-pricing-warning"><b>This product is inactive.</b> It is not offered for sale, so these prices are not in use until it is activated again.</div>}
      </section>

      {staff && <div style={{ marginTop: 18 }}><Tabs value={tab} onChange={setTab} tabs={[{ value: "overview", label: "Overview" }, { value: "history", label: "Price history" }]} /></div>}
      {tab === "overview" || !staff ? (
        <div className="p-info" style={{ marginTop: staff ? 14 : 16 }}>
          <InfoGroup tone="blue" icon="package" title="Identification" testId="group-identification" rows={[["Product code", p.productCode], ["Barcode", p.barcode ?? <span className="muted">Not set</span>], ["Status", <StatusBadge key="s" status={p.status} />]]} />
          <InfoGroup tone="purple" icon="tag" title="Classification" testId="group-classification" rows={[["Category", p.category ?? "—"], ["Brand", p.brand ?? "—"], ["Manufacturer", p.manufacturer ?? "—"]]} />
          <InfoGroup tone="amber" icon="hash" title="HSN and tax" testId="group-tax" rows={[["HSN code", p.hsnCode ?? <span className="muted">Not configured</span>], ["Tax", p.hsnCode ? `${p.taxRate}%` : <span className="muted">Not configured: no tax is assumed</span>]]} />
          {staff && <section className="p-ig t-blue" data-testid="group-ordering" aria-label="Ordering units"><div className="p-sec-head"><span className="p-sec-ic"><Icon name="repeat" /></span><div><h3>Ordering units</h3><div className="sub">Internal: used when orders are processed</div></div></div>
            <dl><dt>{glass ? "Full tray" : "Full case"}</dt><dd>{p.packaging.piecesPerCase ? `${p.packaging.piecesPerCase} Qty / ${glass ? "Tray" : "Case"}` : "Not confirmed yet"}</dd><dt>Half case</dt><dd>{p.packaging.halfCasePieces ? `${p.packaging.halfCasePieces} pieces` : <span className="muted">Not offered</span>}</dd>
              <dt>Quarter case</dt><dd>{p.packaging.quarterCasePieces ? `${p.packaging.quarterCasePieces} pieces` : <span className="muted">Not offered</span>}</dd><dt>Single piece</dt><dd>1 piece</dd></dl>
            <p className="muted small" style={{ margin: "14px 0 0" }}>Prices for these units follow from the retailer price per case when an order is processed. They are not listed in the catalogue.</p></section>}
        </div>
      ) : <Card><PriceHistoryInline product={p} /></Card>}

      {modal === "price" && <PriceModal product={p} onClose={() => setModal(null)} />}
      {modal === "retailer" && p.pendingPrice && <RetailerPriceModal priceId={p.pendingPrice.id} productId={p.id} productName={p.name} caseMrp={p.pendingPrice.caseMrp} onClose={() => setModal(null)} />}
      {modal === "history" && <PriceHistoryModal product={p} onClose={() => setModal(null)} />}
      {modal === "image" && <Modal title={p.imageFileId ? "Replace product image" : "Add product image"} onClose={() => { setModal(null); setFile(null); }}
        footer={<><Button variant="secondary" onClick={() => { setModal(null); setFile(null); }}>Cancel</Button><Button disabled={!file} loading={act.isPending} onClick={() => act.mutate({ run: async () => { const fid = await apiUpload(file!, "product_image"); await api(`/products/${p.id}/image`, { method: "PUT", body: JSON.stringify({ fileId: fid }) }, Product); },
          ok: "Image saved." })}>Save image</Button></>}>
        <ImagePicker file={file} onFile={setFile} currentFileId={p.imageFileId} name={p.name} maxMb={3} />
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

const VERSION_TONE: Record<string, [PTone, string]> = { APPROVED: ["green", "check"], PENDING: ["amber", "clock"], REJECTED: ["red", "alert"] };

/** Every price version as a card on a timeline: green when approved, amber while pending, red when rejected. Only versions the server holds are shown; nothing is filled in. */
function PriceHistoryInline({ product }: { product: z.infer<typeof Product> }) {
  const q = useQuery({ queryKey: ["prices", product.id], queryFn: () => api(`/products/${product.id}/prices`, {}, z.array(PriceHistory)) });
  if (q.isLoading) return <SkeletonRows rows={3} onRetry={() => q.refetch()} />;
  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  if (q.data!.length === 0) return <div className="x-card-pad muted">No price versions yet.</div>;
  return (
    <ol className="p-vers" data-testid="price-history">
      {q.data!.map(h => { const [tone, icon] = VERSION_TONE[h.approvalStatus] ?? ["slate", "clock"] as [PTone, string]; const current = h.approvalStatus === "APPROVED" && !h.effectiveTo;
        return (
          <li className="p-ver" key={h.id} data-status={h.approvalStatus}>
            <span className={`p-ver-dot t-${tone}`}><Icon name={icon} /></span>
            <div className={`p-ver-card t-${tone}`}>
              <div className="p-ver-head"><span className="when">Proposed {formatDate(h.createdAt)}</span><span style={{ display: "inline-flex", gap: 8, alignItems: "center" }}>{current && <span className="x-badge success">In force</span>}<StatusBadge status={h.approvalStatus} /></span></div>
              <div className="p-ver-head"><span className="eff">{h.approvalStatus === "APPROVED" ? `Effective ${formatDate(h.effectiveFrom)}${h.effectiveTo ? ` – ${formatDate(h.effectiveTo)}` : " onwards"}` : h.rejectionReason ? `Reason: ${h.rejectionReason}` : "Waiting for approval"}</span></div>
              <div className="p-ver-grid">
                <div><div className="k">Piece MRP</div><div className="v">{h.pieceMrp ? money(h.pieceMrp) : "—"}</div></div>
                <div><div className="k">Case MRP</div><div className="v">{h.caseMrp ? money(h.caseMrp) : "—"}</div>{h.piecesPerCase != null && <div className="k">{h.piecesPerCase} pieces / case</div>}</div>
                <div><div className="k">Retailer price / case</div><div className="v">{h.retailerCasePrice ? money(h.retailerCasePrice) : <span className="muted">Pending</span>}</div></div>
              </div>
              <div className="p-ver-actors"><span>Proposed by: {h.createdByName ?? "—"}</span><span>Approved by: {h.approvedByName ?? "—"}</span></div>
            </div>
          </li>); })}
    </ol>
  );
}
