import { useEffect, useMemo, useRef, useState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useNavigate, useParams } from "react-router-dom";
import { z } from "zod";
import { MasterOut, Product, ProductForm, ProductSaved, UpdateOutcome } from "@inaivo/contracts";

type UpdateOutcomeT = z.infer<typeof UpdateOutcome>;
export const PENDING_MESSAGE = "Your product changes have been submitted for Admin approval. The existing approved product information will remain active until the changes are approved.";
import { api, apiUpload } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { caseMrpText, money, toPaise } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, errorText, ErrorState, Field, PageHeader, PageLoader, Modal, Skeleton, SelectField, TextareaField, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";

type Values = z.input<typeof ProductForm>;
const num = (s: string | undefined) => (s && s.trim() !== "" ? Number(s) : null);
const useMaster = (kind: string) => useQuery({ queryKey: ["masters", kind], queryFn: () => api(`/masters/${kind}`, {}, z.array(MasterOut)) });
const opts = (rows?: z.infer<typeof MasterOut>[]) => (rows ?? []).filter(r => r.active).map(r => ({ value: r.id, label: r.name }));

export function ProductFormPage() {
  const { id } = useParams(), editing = !!id, can = useCan(), admin = can("product:approve"), nav = useNavigate(), qc = useQueryClient(), toast = useToast();
  const existing = useQuery({ queryKey: ["product", id], queryFn: () => api(`/products/${id}`, {}, Product), enabled: editing });
  const cats = useMaster("categories"), brands = useMaster("brands"), makers = useMaster("manufacturers");
  const { register, handleSubmit, watch, reset, setValue, formState: { errors } } = useForm<Values>({ resolver: zodResolver(ProductForm), defaultValues: { piecesPerCase: 10 as never } });
  const [file, setFile] = useState<File | null>(null), [approveNow, setApproveNow] = useState(false);
  const p = existing.data;
  const prevBrand = useRef("");
  /** One rule, same on the server and in the Flutter app: the Brand decides the Manufacturer (shown read-only). The Category belongs to the product: the brand's category is only the
   *  suggestion for a NEW product, until the person chooses one; editing a product never changes its category unless the person does. */
  const brandRow = (brandId?: string) => brands.data?.find(b => b.id === brandId);
  const categoryTouched = useRef(false);
  const applyBrand = (brandId?: string, suggest = false) => { const b = brandRow(brandId); setValue("manufacturerId", b?.manufacturerId ?? "", { shouldDirty: true });
    if (suggest && !editing && !categoryTouched.current) setValue("categoryId", b?.categoryId ?? "", { shouldDirty: true }); };
  const onBrandChange = (e: { target: { value: string } }) => { applyBrand(e.target.value, true); prevBrand.current = e.target.value; };
  useEffect(() => { if (!p) return; reset({ productCode: p.productCode, name: p.name, description: p.description ?? "", barcode: p.barcode ?? "", categoryId: p.categoryId ?? "", brandId: p.brandId ?? "", manufacturerId: p.manufacturerId ?? "",
    piecesPerCase: (p.packaging.piecesPerCase ?? 1) as never, halfCasePieces: p.packaging.halfCasePieces?.toString() ?? "", quarterCasePieces: p.packaging.quarterCasePieces?.toString() ?? "", pieceMrp: p.pendingPrice?.pieceMrp ?? p.pieceMrp ?? "0", retailerCasePrice: p.pendingPrice ? (p.pendingPrice.retailerCasePrice ?? "") : (p.retailerCasePrice ?? ""), hsnCode: p.hsnCode ?? "" }); prevBrand.current = p.brandId ?? ""; }, [p, reset]);

  const v = watch();
  const chosen = brandRow(v.brandId), missingMapping = chosen && !chosen.manufacturerId ? "Manufacturer" : "";
  useEffect(() => { if (brands.data && v.brandId) applyBrand(v.brandId, true); /* the brand list arrives after the form: keep the manufacturer in step, and suggest the category on a new product */ }, [brands.data, v.brandId]);   // eslint-disable-line react-hooks/exhaustive-deps
  /** Active categories, plus the one this product already has (shown even if it was deactivated since, so an unrelated edit never silently changes it). */
  const catOptions = useMemo(() => { const rows = opts(cats.data); const cur = v.categoryId || p?.categoryId || ""; const known = rows.some(o => o.value === cur);
    return !cur || known ? rows : [{ value: cur, label: `${cats.data?.find(c => c.id === cur)?.name ?? p?.category ?? "Current category"}${cats.data?.find(c => c.id === cur)?.active === false ? " (inactive)" : ""}` }, ...rows]; }, [cats.data, v.categoryId, p]);
  const ppc = Number(v.piecesPerCase), half = num(v.halfCasePieces), quarter = num(v.quarterCasePieces);
  const caseMrp = caseMrpText(v.pieceMrp, ppc);
  const priceError = (!editing || admin) && caseMrp && toPaise(v.retailerCasePrice) !== null && toPaise(v.retailerCasePrice)! > toPaise(caseMrp)! ? "The retailer price per case cannot be higher than the case MRP." : undefined;
  const packError = useMemo(() => {
    if (half !== null && (!Number.isInteger(half) || half >= ppc)) return "The half case must be a whole number of pieces, smaller than the full case.";
    if (quarter !== null && (!Number.isInteger(quarter) || quarter >= ppc || (half !== null && quarter >= half))) return "The quarter case must be a whole number of pieces, smaller than the half case.";
    if ((half !== null || quarter !== null) && !ppc) return "Enter the pieces per case first.";
    return undefined;
  }, [half, quarter, ppc]);
  const canEditPackaging = true;   // office staff may ask for packaging changes; on an approved product they go to an administrator
  const approvedByOffice = editing && !admin && p && p.status !== "PENDING" && p.status !== "REJECTED";

  const [confirm, setConfirm] = useState<z.output<typeof ProductForm> | null>(null);
  const retailerPaise = toPaise(v.retailerCasePrice);
  const pieceSelling = retailerPaise !== null && ppc > 0 ? (Number(retailerPaise) / ppc / 100).toFixed(2) : null;
  /** True when the retailer price differs from what is stored (a new product: when one is entered). The Admin confirms it before anything is saved. */
  const touched = (f: z.output<typeof ProductForm>) => {
    const base = p?.pendingPrice;
    const curR = (base ? base.retailerCasePrice : p?.retailerCasePrice) ?? undefined;
    return toPaise(f.retailerCasePrice) !== toPaise(curR);
  };
  const submit = (f: z.output<typeof ProductForm>) => { if (admin && touched(f)) setConfirm(f); else save.mutate(f); };

  const save = useMutation({
    mutationFn: async (f: z.output<typeof ProductForm>) => {
      let pid = id;
      const outcomes: (UpdateOutcomeT | undefined)[] = [];
      if (!editing) {
        const created = await api("/products", { method: "POST", body: JSON.stringify({ productCode: f.productCode.trim(), name: f.name.trim(), description: f.description?.trim() || null, barcode: f.barcode?.trim() || null, categoryId: f.categoryId,
          brandId: f.brandId, manufacturerId: f.manufacturerId || null, piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces), pieceMrp: f.pieceMrp, retailerCasePrice: f.retailerCasePrice || null, hsnCode: f.hsnCode?.trim() || null, approveNow: admin && approveNow && !!f.retailerCasePrice }) }, Product);
        pid = created.id;
      } else if (p) {
        const body: Record<string, unknown> = {};
        if (f.name.trim() !== p.name) body.name = f.name.trim();
        if ((f.description ?? "").trim() !== (p.description ?? "")) body.description = f.description?.trim() || null;
        if ((f.barcode ?? "").trim() !== (p.barcode ?? "")) { if (f.barcode?.trim()) body.barcode = f.barcode.trim(); else body.clearBarcode = true; }
        if ((f.brandId ?? "") !== (p.brandId ?? "")) body.brandId = f.brandId;   // the manufacturer is never sent: the server takes it from the brand
        if ((f.categoryId ?? "") !== (p.categoryId ?? "")) body.categoryId = f.categoryId;   // sent only when the person changed it: an unrelated edit never touches the category
        if ((f.hsnCode ?? "").trim() !== (p.hsnCode ?? "")) { if (f.hsnCode?.trim()) body.hsnCode = f.hsnCode.trim(); else body.clearHsn = true; }
        if (Object.keys(body).length) outcomes.push((await api(`/products/${p.id}`, { method: "PATCH", body: JSON.stringify(body) }, ProductSaved)).updateOutcome);
        const base = p.pendingPrice;
        const pricingChanged = admin && (f.piecesPerCase !== (p.packaging.piecesPerCase ?? 0)
          || toPaise(f.pieceMrp) !== toPaise(base?.pieceMrp ?? p.pieceMrp ?? "0")
          || toPaise(f.retailerCasePrice) !== toPaise((base ? base.retailerCasePrice : p.retailerCasePrice) ?? undefined));
        if (pricingChanged)
          await api(`/products/${p.id}/pricing`, { method: "PUT", body: JSON.stringify({ piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces), pieceMrp: f.pieceMrp,
            retailerCasePrice: f.retailerCasePrice || null, approveNow: approveNow && !!f.retailerCasePrice }) }, Product);
        else if (admin ? (num(f.halfCasePieces) !== p.packaging.halfCasePieces || num(f.quarterCasePieces) !== p.packaging.quarterCasePieces)
          : (Number(f.piecesPerCase) !== (p.packaging.piecesPerCase ?? 0) || num(f.halfCasePieces) !== p.packaging.halfCasePieces || num(f.quarterCasePieces) !== p.packaging.quarterCasePieces))
          outcomes.push((await api(`/products/${p.id}/packaging`, { method: "PUT", body: JSON.stringify({ piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces) }) }, ProductSaved)).updateOutcome);
      }
      let imageError: string | null = null;   // the product itself is already saved: a picture that fails must not make the person save it twice
      if (file && pid) { try { const fid = await apiUpload(file, "product_image"); await api(`/products/${pid}/image`, { method: "PUT", body: JSON.stringify({ fileId: fid }) }, Product); } catch (e) { imageError = errorText(e); } }
      return { pid: pid!, imageError, pending: outcomes.some(o => (o?.pending.length ?? 0) > 0) };
    },
    onSuccess: ({ pid, imageError, pending }) => { for (const k of ["products", "product", "approvals", "dashboard", "masters"]) qc.invalidateQueries({ queryKey: [k] });
      toast.success(editing ? (pending ? PENDING_MESSAGE : "Product saved.") : admin && approveNow ? "Product added and approved." : "Product added and sent for approval."); if (imageError) toast.error(`Saved, but the picture was not uploaded: ${imageError} Open the product and choose the picture again.`); nav(`/products/${pid}`); },
    onError: (e) => toast.error(errorText(e)),
  });

  if (editing && existing.isError) return <Card><ErrorState error={existing.error} onRetry={() => existing.refetch()} /></Card>;
  if (editing && !p) return <PageLoader label="Loading product" />;
  const dis = save.isPending;
  return (
    <>
      <PageHeader crumbs={[{ to: "/products", label: "Products" }, ...(editing && p ? [{ to: `/products/${p.id}`, label: p.productCode }, { label: "Edit" }] : [{ label: "Add product" }])]} title={editing ? `Edit ${p?.name ?? "product"}` : "Add product"}
        subtitle={editing ? undefined : admin ? "As the administrator you can approve the product straight away." : "A new product goes to an administrator for approval before it appears in the catalogue."} />
      {approvedByOffice && <Banner tone="info">You can change the name, HSN code and image straight away. Every other change, including packaging and price, goes to an administrator, and the approved product stays as it is until then.</Banner>}
      <Card>
        <form onSubmit={handleSubmit(f => submit(f as z.output<typeof ProductForm>))} noValidate>
          <section className="x-form-section"><h3>Basic information</h3><div className="sub">How the product is named and identified.</div>
            <div className="x-form-grid">
              <Field label="Product name" required {...register("name")} error={errors.name?.message} autoFocus />
              <Field label="Product code" required readOnly={editing} help={editing ? "A product code cannot be changed." : "Your own unique code, such as BEV-001."} {...register("productCode")} error={errors.productCode?.message} />
              <Field label="Barcode" help="Optional. Must be unique." {...register("barcode")} error={errors.barcode?.message} />
              <div />
              <div className="full"><TextareaField label="Description" {...register("description")} error={errors.description?.message} /></div>
            </div></section>
          <section className="x-form-section" data-testid="classification-section"><h3>Classification</h3><div className="sub">The Brand decides the Manufacturer and suggests the Category. The Category is saved on this product only: changing it does not change the brand or any other product.</div>
            <div className="x-form-grid">
              <SelectField label="Brand" required placeholder="Choose a brand" options={opts(brands.data)} {...register("brandId", { onChange: onBrandChange })} error={errors.brandId?.message} />
              {!v.brandId && <div className="full muted small" data-testid="choose-brand-first">Choose a brand first. Its manufacturer and default category are filled in for you.</div>}
              {v.brandId && <>
              <SelectField key={cats.isSuccess ? "categories-ready" : "categories-loading"} label="Category" required placeholder={cats.isLoading ? "Loading categories…" : "Choose a category"} options={catOptions} disabled={cats.isLoading || dis}
                help={editing ? "Saved on this product only." : chosen?.category ? `Suggested from the brand: ${chosen.category}. You can choose another.` : "Choose the product's category."}
                {...register("categoryId", { onChange: () => { categoryTouched.current = true; } })} error={errors.categoryId?.message} data-testid="category-select" />
              <Field label="Manufacturer" readOnly disabled tabIndex={-1} value={chosen?.manufacturer ?? ""} placeholder="Set automatically from the brand" onChange={() => undefined} help="Determined by the Brand." data-testid="manufacturer-readonly" />
              </>}
              <input type="hidden" {...register("manufacturerId")} />
            </div>
            {cats.isError && <div style={{ marginTop: 10 }}><Banner tone="danger">The categories could not be loaded, so the category cannot be chosen. <button type="button" className="x-link" onClick={() => cats.refetch()}>Try again</button></Banner></div>}
            {missingMapping && <div style={{ marginTop: 10 }}><Banner tone="danger">The brand &lsquo;{chosen?.name}&rsquo; has no {missingMapping} configured. Ask an Admin to set it under Catalogue &gt; Brands, then choose the brand again.</Banner></div>}</section>
          <section className="x-form-section" data-testid="hsn-section"><h3>HSN code</h3><div className="sub">The Harmonized System code of this product. Optional; it is printed on invoices and kept on every bill.</div>
            <div className="x-form-grid">
              <Field label="HSN code" inputMode="numeric" maxLength={8} placeholder="e.g. 22021090" help="4, 6 or 8 digits, numbers only. Leave empty if you do not have it yet." {...register("hsnCode")} error={errors.hsnCode?.message} />
            </div></section>
          <section className="x-form-section"><h3>Packaging</h3><div className="sub">{canEditPackaging ? "Pieces per case, plus optional half and quarter cases for authorised order processing. They never appear as prices in the catalogue." : "Only an administrator can change the packaging."}{approvedByOffice && " Packaging changes are sent to an administrator."}</div>
            <div className="x-form-grid">
              {editing && !admin && <Field label="Pieces per case" required type="number" min={1} step={1} help="Whole pieces in one full case." {...register("piecesPerCase")} error={errors.piecesPerCase?.message as string | undefined} />}
              <Field label="Half case (pieces)" type="number" min={1} disabled={!canEditPackaging} help="Optional, e.g. 5 for a 9-piece case." {...register("halfCasePieces")} />
              <Field label="Quarter case (pieces)" type="number" min={1} disabled={!canEditPackaging} help="Optional, e.g. 3 for a 9-piece case." {...register("quarterCasePieces")} error={packError} />
            </div>{packError && <div className="x-err" style={{ marginTop: 8 }}>{packError}</div>}</section>
          {!editing || admin ? (
            <section className="x-form-section"><h3>Pricing</h3><div className="sub">Amounts are exact decimals. No tax is assumed; configure tax separately when it is verified.{editing && " A change creates a pending version; the approved price stays in force, and in history, until the new one is approved."}</div>
              <div className="x-price-block mrp" data-testid="price-mrp">
                <h4>Maximum Retail Price <span className="x-price-tag">Printed on the pack</span></h4>
                <p>The price printed on the product. It is a ceiling, not what anyone is charged.</p>
                <div className="x-form-grid">
                  <Field label="Pieces per case" required type="number" min={1} step={1} disabled={!canEditPackaging} help="Whole pieces in one full case." {...register("piecesPerCase")} error={errors.piecesPerCase?.message as string | undefined} />
                  <Field label="Individual piece MRP" required prefix="₹" inputMode="decimal" help="Per piece, as printed." {...register("pieceMrp")} error={errors.pieceMrp?.message} />
                  <Field label="Total case MRP" prefix="₹" readOnly tabIndex={-1} value={caseMrp ?? ""} onChange={() => undefined} help="Calculated: piece MRP × pieces per case. It cannot be edited." />
                </div>
              </div>
              <div className="x-price-block retail" data-testid="price-retail">
                <h4>Retail Selling Price <span className="x-price-tag">Charged to the retailer</span></h4>
                <p>What the <b>retailer pays the agency</b> for one case. Shown to office staff, salesmen and customers once approved.</p>
                <div className="x-form-grid">
                  <Field label="Retailer selling price per case" prefix="₹" inputMode="decimal" help="Leave empty if not decided yet: it must be entered before the price can be approved." {...register("retailerCasePrice")} error={errors.retailerCasePrice?.message ?? priceError} />
                  <Field label="Selling price per piece (calculated)" prefix="₹" readOnly tabIndex={-1} value={pieceSelling ?? ""} onChange={() => undefined} help="Retailer price per case ÷ pieces per case. Not entered by hand." />
                </div>
                {editing && <div className="x-price-state">{p?.pendingPrice ? <Badge tone="warn">Pending approval</Badge> : p?.retailerCasePrice ? <Badge tone="success">Approved</Badge> : <Badge tone="">Price not yet approved</Badge>}{p?.pendingPrice && p.retailerCasePrice && <span className="muted small"> &nbsp;Approved price in force: {money(p.retailerCasePrice)} per case</span>}</div>}
              </div>
            </section>
          ) : <section className="x-form-section"><h3>Pricing</h3><div className="sub">Prices change through the approval workflow so every version is kept. Use <b>Propose price</b> on the product page.</div>
            <dl className="x-dl"><dt>Piece MRP</dt><dd>{p?.pieceMrp ? money(p.pieceMrp) : "—"}</dd><dt>Case MRP</dt><dd>{p?.caseMrp ? money(p.caseMrp) : "—"}</dd><dt>Retailer price per case</dt><dd>{p?.retailerCasePrice ? money(p.retailerCasePrice) : <span className="muted">Price not yet approved</span>}</dd></dl></section>}
          <section className="x-form-section"><h3>Product image</h3><div className="sub">Stored privately and shown through a short-lived secure link.</div>
            <ImagePicker file={file} onFile={setFile} currentFileId={p?.imageFileId} name={v.name || "product"} maxMb={3} /></section>
          <div className="x-form-foot">
            {admin && <label className="x-check" style={{ marginRight: "auto" }}><input type="checkbox" checked={approveNow} onChange={e => setApproveNow(e.target.checked)} /><span>{editing ? "Approve the price change immediately" : "Approve immediately"}</span></label>}
            <Button type="button" variant="secondary" onClick={() => nav(editing && p ? `/products/${p.id}` : "/products")}>Cancel</Button>
            <Button type="submit" loading={dis} disabled={!!packError || !!priceError || !!missingMapping || (approveNow && !v.retailerCasePrice)}>{editing ? "Save changes" : admin && approveNow ? "Add and approve" : "Add product"}</Button>
          </div>
        </form>
      </Card>
      {confirm && (() => { return (
        <Modal title="Confirm the price" onClose={() => setConfirm(null)} footer={<><Button variant="secondary" onClick={() => setConfirm(null)}>Go back</Button><Button loading={dis} onClick={() => { const f = confirm; setConfirm(null); save.mutate(f); }}>{approveNow && confirm.retailerCasePrice ? "Confirm and approve" : "Confirm and save"}</Button></>}>
          <p style={{ marginTop: 0 }}>Please check the price before it is saved.</p>
          <div className="x-price-block retail" style={{ margin: "8px 0" }}><h4>Retail Selling Price <span className="x-price-tag">Changed</span></h4>
            <p style={{ margin: 0 }}>The retailer pays the agency <b>{confirm.retailerCasePrice ? `₹${confirm.retailerCasePrice}` : "(not set)"}</b> per case{confirm.retailerCasePrice && ppc > 0 ? <> (₹{pieceSelling} per piece)</> : null}.</p></div>
          {approveNow && confirm.retailerCasePrice ? <p className="muted small">The retailer price will be approved immediately.</p> : <p className="muted small">The retailer price stays pending until an administrator approves it.</p>}
        </Modal>); })()}
    </>
  );
}
