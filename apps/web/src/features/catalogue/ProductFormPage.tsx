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
import { caseMrpText, formatDate, money, toPaise } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, errorText, ErrorState, Field, PageHeader, PageLoader, Modal, Skeleton, SelectField, TextareaField, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";
import { ProdSection, PTile, RelationStrip } from "./product-kit.tsx";

/** The form schema: the category is never typed in (it follows the brand), so it is optional here and checked separately; everything else is the shared contract. */
const FormSchema = ProductForm.extend({ categoryId: z.string().optional() });

type Values = z.input<typeof FormSchema>;
const num = (s: string | undefined) => (s && s.trim() !== "" ? Number(s) : null);
const useMaster = (kind: string) => useQuery({ queryKey: ["masters", kind], queryFn: () => api(`/masters/${kind}`, {}, z.array(MasterOut)) });
const opts = (rows?: z.infer<typeof MasterOut>[]) => (rows ?? []).filter(r => r.active).map(r => ({ value: r.id, label: r.name }));

export function ProductFormPage() {
  const { id } = useParams(), editing = !!id, can = useCan(), admin = can("product:approve"), nav = useNavigate(), qc = useQueryClient(), toast = useToast();
  const existing = useQuery({ queryKey: ["product", id], queryFn: () => api(`/products/${id}`, {}, Product), enabled: editing });
  const cats = useMaster("categories"), brands = useMaster("brands"), makers = useMaster("manufacturers");
  const { register, handleSubmit, watch, reset, setValue, formState: { errors } } = useForm<Values>({ resolver: zodResolver(FormSchema), defaultValues: { piecesPerCase: 10 as never } });
  const [file, setFile] = useState<File | null>(null), [approveNow, setApproveNow] = useState(false);
  const p = existing.data;
  /** One rule, the same on the server and in the Flutter app: the Brand decides the Manufacturer AND the Category, and both are shown read-only. A new product takes its brand's default category.
   *  An existing product shows the category it has and keeps it until its brand is changed; then it takes the new brand's default. What is shown is exactly what is saved. */
  const brandRow = (brandId?: string) => brands.data?.find(b => b.id === brandId);
  const applyBrand = (brandId?: string) => { setValue("manufacturerId", brandRow(brandId)?.manufacturerId ?? "", { shouldDirty: true }); };
  const onBrandChange = (e: { target: { value: string } }) => { applyBrand(e.target.value); };
  useEffect(() => { if (!p) return; reset({ productCode: p.productCode, name: p.name, description: p.description ?? "", barcode: p.barcode ?? "", categoryId: p.categoryId ?? "", brandId: p.brandId ?? "", manufacturerId: p.manufacturerId ?? "",
    piecesPerCase: (p.packaging.piecesPerCase ?? 1) as never, halfCasePieces: p.packaging.halfCasePieces?.toString() ?? "", quarterCasePieces: p.packaging.quarterCasePieces?.toString() ?? "", pieceMrp: p.pendingPrice?.pieceMrp ?? p.pieceMrp ?? "0", retailerCasePrice: p.pendingPrice ? (p.pendingPrice.retailerCasePrice ?? "") : (p.retailerCasePrice ?? ""), hsnCode: p.hsnCode ?? "" }); }, [p, reset]);

  const v = watch();
  const chosen = brandRow(v.brandId), missingMapping = chosen && !chosen.manufacturerId ? "Manufacturer" : "";
  const brandChanged = editing && !!p && !!v.brandId && v.brandId !== (p.brandId ?? "");
  const followsBrand = !editing || brandChanged;   // false: an existing product whose brand is unchanged keeps the category it already has
  const categoryId = followsBrand ? (chosen?.categoryId ?? "") : (p?.categoryId ?? "");
  const categoryName = followsBrand ? (chosen?.category ?? "") : (p?.category ?? "");
  const defaultCat = cats.data?.find(c => c.id === chosen?.categoryId);
  const categoryProblem = followsBrand && chosen
    ? (!chosen.categoryId ? `The brand \u2018${chosen.name}\u2019 has no default Category configured. Ask an Admin to set it under Catalogue > Brands, then choose the brand again.`
      : defaultCat && !defaultCat.active ? `The brand \u2018${chosen.name}\u2019 belongs to the inactive category \u2018${defaultCat.name}\u2019, so it cannot be given to a product now. Ask an Admin to activate the category or move the brand to another category.` : "") : "";
  const savedDiffers = editing && !followsBrand && !!p?.categoryId && !!chosen?.categoryId && p.categoryId !== chosen.categoryId;   // the product's saved category is not its brand's default
  useEffect(() => { if (brands.data && v.brandId) applyBrand(v.brandId); }, [brands.data, v.brandId]);   // eslint-disable-line react-hooks/exhaustive-deps -- the brand list arrives after the form: keep the manufacturer in step
  useEffect(() => { setValue("categoryId", categoryId, { shouldDirty: false }); }, [categoryId]);   // eslint-disable-line react-hooks/exhaustive-deps -- the saved value is always the one shown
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

  const [confirm, setConfirm] = useState<z.output<typeof FormSchema> | null>(null);
  const retailerPaise = toPaise(v.retailerCasePrice);
  const pieceSelling = retailerPaise !== null && ppc > 0 ? (Number(retailerPaise) / ppc / 100).toFixed(2) : null;
  /** True when the retailer price differs from what is stored (a new product: when one is entered). The Admin confirms it before anything is saved. */
  const touched = (f: z.output<typeof FormSchema>) => {
    const base = p?.pendingPrice;
    const curR = (base ? base.retailerCasePrice : p?.retailerCasePrice) ?? undefined;
    return toPaise(f.retailerCasePrice) !== toPaise(curR);
  };
  const inFlight = useRef(false);   // a ref, not state: two quick clicks both arrive before any re-render
  const run = (f: z.output<typeof FormSchema>) => { if (inFlight.current) return; inFlight.current = true; save.mutate(f, { onSettled: () => { inFlight.current = false; } }); };
  const submit = (f: z.output<typeof FormSchema>) => { if (inFlight.current || categoryProblem) return; if (admin && touched(f)) setConfirm(f); else run(f); };   // never a second submit while one is running

  const save = useMutation({
    mutationFn: async (f: z.output<typeof FormSchema>) => {
      let pid = id;
      const outcomes: (UpdateOutcomeT | undefined)[] = [];
      if (!editing) {
        const created = await api("/products", { method: "POST", body: JSON.stringify({ productCode: f.productCode.trim(), name: f.name.trim(), description: f.description?.trim() || null, barcode: f.barcode?.trim() || null, categoryId,
          brandId: f.brandId, manufacturerId: f.manufacturerId || null, piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces), pieceMrp: f.pieceMrp, retailerCasePrice: f.retailerCasePrice || null, hsnCode: f.hsnCode?.trim() || null, approveNow: admin && approveNow && !!f.retailerCasePrice }) }, Product);
        pid = created.id;
      } else if (p) {
        const body: Record<string, unknown> = {};
        if (f.name.trim() !== p.name) body.name = f.name.trim();
        if ((f.description ?? "").trim() !== (p.description ?? "")) body.description = f.description?.trim() || null;
        if ((f.barcode ?? "").trim() !== (p.barcode ?? "")) { if (f.barcode?.trim()) body.barcode = f.barcode.trim(); else body.clearBarcode = true; }
        if ((f.brandId ?? "") !== (p.brandId ?? "")) {
          body.brandId = f.brandId;   // the manufacturer is never sent: the server takes it from the brand
          if (categoryId && categoryId !== (p.categoryId ?? "")) body.categoryId = categoryId;   // a new brand brings its default category, saved explicitly so it is exactly what was shown
        }   // an unrelated edit never sends a category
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
      <form className="p-form" onSubmit={handleSubmit(f => submit(f as z.output<typeof FormSchema>))} noValidate>
        <div className="muted small"><span className="req" style={{ color: "var(--danger)" }}>*</span> marks a required field. Everything else is optional.</div>
        <ProdSection tone="blue" icon="package" title="Product identity" sub="How the product is named and identified." testId="identity-section">
          <div className="x-form-grid">
            <Field label="Product name" required {...register("name")} error={errors.name?.message} autoFocus />
            <Field label="Product code" required readOnly={editing} help={editing ? "A product code cannot be changed." : "Your own unique code (SKU), such as BEV-001."} {...register("productCode")} error={errors.productCode?.message} />
            <Field label="Barcode" help="Optional. Must be unique." {...register("barcode")} error={errors.barcode?.message} />
            <div />
            <div className="full"><TextareaField label="Description" help="Optional." {...register("description")} error={errors.description?.message} /></div>
          </div>
        </ProdSection>
        <ProdSection tone="purple" icon="tag" title="Product classification" testId="classification-section"
          sub="The Brand decides the Manufacturer and the Category. Both are filled in for you and cannot be edited here.">
          <RelationStrip brand={chosen?.name} manufacturer={chosen?.manufacturer} category={categoryName} />
          <div className="x-form-grid">
            <SelectField label="Brand" required placeholder="Choose a brand" options={opts(brands.data)} {...register("brandId", { onChange: onBrandChange })} error={errors.brandId?.message} help="The only classification field you choose." />
            <div />
            <Field label="Category" readOnly disabled tabIndex={-1} value={categoryName} placeholder="Set automatically from the brand" onChange={() => undefined} data-testid="category-readonly"
              help={!v.brandId ? "Determined by the Brand. Choose a brand first." : savedDiffers ? `Saved on this product. The brand's default is ${chosen?.category}; this product keeps its category unless you change the brand.` : followsBrand ? "Determined by the Brand: its default category." : "Determined by the Brand. This product's saved category."} />
            <Field label="Manufacturer" readOnly disabled tabIndex={-1} value={chosen?.manufacturer ?? ""} placeholder="Set automatically from the brand" onChange={() => undefined} help="Determined by the Brand." data-testid="manufacturer-readonly" />
            <input type="hidden" {...register("manufacturerId")} /><input type="hidden" {...register("categoryId")} />
          </div>
          {!v.brandId && <div className="p-note muted small" data-testid="choose-brand-first">Choose a brand first. Its manufacturer and default category are filled in for you.</div>}
          {brandChanged && !categoryProblem && !missingMapping && <div className="p-note" data-testid="brand-change-note">Changing the brand also changes this product&rsquo;s manufacturer{categoryName && categoryName !== (p?.category ?? "") ? <> and category (to <b>{categoryName}</b>)</> : null}. Both are saved together.</div>}
          {cats.isError && <div className="p-blocked"><Banner tone="danger">The categories could not be loaded, so the brand&rsquo;s category cannot be checked. <button type="button" className="x-link" onClick={() => cats.refetch()}>Try again</button></Banner></div>}
          {missingMapping && <div className="p-blocked"><Banner tone="danger">The brand &lsquo;{chosen?.name}&rsquo; has no {missingMapping} configured. Ask an Admin to set it under Catalogue &gt; Brands, then choose the brand again.</Banner></div>}
          {categoryProblem && <div className="p-blocked" data-testid="category-problem"><Banner tone="danger">{categoryProblem}</Banner></div>}
        </ProdSection>
        <ProdSection tone="amber" icon="hash" title="HSN code and tax" testId="hsn-section" sub="The Harmonized System code of this product. Optional; it is printed on invoices and kept on every bill.">
          <div className="x-form-grid">
            <Field label="HSN code" inputMode="numeric" maxLength={8} placeholder="e.g. 22021090" help="4, 6 or 8 digits, numbers only. Leave empty if you do not have it yet." {...register("hsnCode")} error={errors.hsnCode?.message} />
            {editing && <Field label="Tax rate" readOnly disabled tabIndex={-1} value={p?.hsnCode ? `${p.taxRate}%` : "Not configured"} onChange={() => undefined} help="Shown for information; it is not edited here. No tax is assumed without a configured HSN code." />}
          </div>
          <div className="p-hsn-rules" aria-label="Accepted HSN lengths"><span>4 digits</span><span>6 digits</span><span>8 digits</span><span>Numbers only</span></div>
        </ProdSection>
        <ProdSection tone="slate" icon="package" title="Packaging" sub={<>{canEditPackaging ? "Pieces per case, plus optional half and quarter cases for authorised order processing. They never appear as prices in the catalogue." : "Only an administrator can change the packaging."}{approvedByOffice && " Packaging changes are sent to an administrator."}</>}>
          <div className="x-form-grid">
            {editing && !admin && <Field label="Pieces per case" required type="number" min={1} step={1} help="Whole pieces in one full case." {...register("piecesPerCase")} error={errors.piecesPerCase?.message as string | undefined} />}
            <Field label="Half case (pieces)" type="number" min={1} disabled={!canEditPackaging} help="Optional, e.g. 5 for a 9-piece case." {...register("halfCasePieces")} />
            <Field label="Quarter case (pieces)" type="number" min={1} disabled={!canEditPackaging} help="Optional, e.g. 3 for a 9-piece case." {...register("quarterCasePieces")} error={packError} />
          </div>{packError && <div className="x-err" style={{ marginTop: 8 }}>{packError}</div>}
        </ProdSection>
        {!editing || admin ? (
          <ProdSection tone="green" icon="rupee" title="Pricing" testId="pricing-section" sub={<>Amounts are exact decimals. No tax is assumed; configure tax separately when it is verified.{editing && " A change creates a pending version; the approved price stays in force, and in history, until the new one is approved."}</>}>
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
              {editing && <div className="x-price-state">{p?.pendingPrice ? <Badge tone="warn">Pending approval</Badge> : p?.retailerCasePrice ? <Badge tone="success">Approved</Badge> : <Badge tone="">Price not yet approved</Badge>}{p?.pendingPrice && p.retailerCasePrice && <span className="muted small"> &nbsp;Approved price in force: {money(p.retailerCasePrice)} per case</span>}{p?.priceEffectiveFrom && <span className="muted small"> &nbsp;In effect since {formatDate(p.priceEffectiveFrom)}</span>}</div>}
            </div>
            <div className="p-tiles" data-testid="price-summary" aria-label="Calculated prices">
              <PTile tone="blue" label="Pieces per case" value={Number.isFinite(ppc) && ppc > 0 ? ppc : "—"} hint="Quantity in one full case" />
              <PTile tone="slate" label="Total case MRP" value={caseMrp ? money(caseMrp) : "—"} hint="Calculated" />
              <PTile tone="green" big label="Retailer price per case" value={v.retailerCasePrice && toPaise(v.retailerCasePrice) !== null ? money(v.retailerCasePrice) : "—"} hint={pieceSelling ? `₹${pieceSelling} per piece` : "Not set yet"} />
            </div>
          </ProdSection>
        ) : (
          <ProdSection tone="green" icon="rupee" title="Pricing" sub={<>Prices change through the approval workflow so every version is kept. Use <b>Propose price</b> on the product page.</>}>
            <div className="p-tiles">
              <PTile tone="slate" label="Piece MRP" value={p?.pieceMrp ? money(p.pieceMrp) : "—"} />
              <PTile tone="slate" label="Case MRP" value={p?.caseMrp ? money(p.caseMrp) : "—"} />
              <PTile tone="green" big label="Retailer price per case" value={p?.retailerCasePrice ? money(p.retailerCasePrice) : <span className="muted" style={{ fontSize: 15 }}>Price not yet approved</span>} hint={p?.priceEffectiveFrom ? `In effect since ${formatDate(p.priceEffectiveFrom)}` : undefined} />
            </div>
          </ProdSection>
        )}
        <ProdSection tone="teal" icon="image" title="Product image" testId="image-section" sub="Stored privately and shown through a short-lived secure link.">
          <ImagePicker file={file} onFile={setFile} currentFileId={p?.imageFileId} name={v.name || "product"} maxMb={3} />
        </ProdSection>
        <div className="p-foot">
          {admin && <label className="x-check"><input type="checkbox" checked={approveNow} onChange={e => setApproveNow(e.target.checked)} /><span>{editing ? "Approve the price change immediately" : "Approve immediately"}</span></label>}
          <Button type="button" variant="secondary" disabled={dis} onClick={() => nav(editing && p ? `/products/${p.id}` : "/products")}>Cancel</Button>
          <Button type="submit" loading={dis} disabled={!!packError || !!priceError || !!missingMapping || !!categoryProblem || (approveNow && !v.retailerCasePrice)}>{editing ? "Save changes" : admin && approveNow ? "Add and approve" : "Add product"}</Button>
        </div>
      </form>
      {confirm && (() => { return (
        <Modal title="Confirm the price" onClose={() => setConfirm(null)} footer={<><Button variant="secondary" onClick={() => setConfirm(null)}>Go back</Button><Button loading={dis} onClick={() => { const f = confirm; setConfirm(null); run(f); }}>{approveNow && confirm.retailerCasePrice ? "Confirm and approve" : "Confirm and save"}</Button></>}>
          <p style={{ marginTop: 0 }}>Please check the price before it is saved.</p>
          <div className="x-price-block retail" style={{ margin: "8px 0" }}><h4>Retail Selling Price <span className="x-price-tag">Changed</span></h4>
            <p style={{ margin: 0 }}>The retailer pays the agency <b>{confirm.retailerCasePrice ? `₹${confirm.retailerCasePrice}` : "(not set)"}</b> per case{confirm.retailerCasePrice && ppc > 0 ? <> (₹{pieceSelling} per piece)</> : null}.</p></div>
          {approveNow && confirm.retailerCasePrice ? <p className="muted small">The retailer price will be approved immediately.</p> : <p className="muted small">The retailer price stays pending until an administrator approves it.</p>}
        </Modal>); })()}
    </>
  );
}
