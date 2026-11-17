import { useEffect, useMemo, useState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useNavigate, useParams } from "react-router-dom";
import { z } from "zod";
import { MasterOut, Product, ProductForm } from "@inaivo/contracts";
import { api, apiUpload } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { caseMrpText, money, toPaise } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, errorText, ErrorState, Field, PageHeader, PageLoader, Skeleton, SelectField, TextareaField, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";

type Values = z.input<typeof ProductForm>;
const num = (s: string | undefined) => (s && s.trim() !== "" ? Number(s) : null);
const useMaster = (kind: string) => useQuery({ queryKey: ["masters", kind], queryFn: () => api(`/masters/${kind}`, {}, z.array(MasterOut)) });
const opts = (rows?: z.infer<typeof MasterOut>[]) => (rows ?? []).filter(r => r.active).map(r => ({ value: r.id, label: r.name }));

export function ProductFormPage() {
  const { id } = useParams(), editing = !!id, can = useCan(), admin = can("product:approve"), nav = useNavigate(), qc = useQueryClient(), toast = useToast();
  const existing = useQuery({ queryKey: ["product", id], queryFn: () => api(`/products/${id}`, {}, Product), enabled: editing });
  const cats = useMaster("categories"), brands = useMaster("brands"), makers = useMaster("manufacturers");
  const { register, handleSubmit, watch, reset, formState: { errors } } = useForm<Values>({ resolver: zodResolver(ProductForm), defaultValues: { piecesPerCase: 10 as never } });
  const [file, setFile] = useState<File | null>(null), [approveNow, setApproveNow] = useState(false);
  const p = existing.data;
  useEffect(() => { if (p) reset({ productCode: p.productCode, name: p.name, description: p.description ?? "", barcode: p.barcode ?? "", categoryId: p.categoryId ?? "", brandId: p.brandId ?? "", manufacturerId: p.manufacturerId ?? "",
    piecesPerCase: (p.packaging.piecesPerCase ?? 1) as never, halfCasePieces: p.packaging.halfCasePieces?.toString() ?? "", quarterCasePieces: p.packaging.quarterCasePieces?.toString() ?? "", pieceMrp: p.pendingPrice?.pieceMrp ?? p.pieceMrp ?? "0", retailerCasePrice: p.pendingPrice ? (p.pendingPrice.retailerCasePrice ?? "") : (p.retailerCasePrice ?? ""), distributorCasePrice: p.pendingPrice ? (p.pendingPrice.distributorCasePrice ?? "") : (p.distributorCasePrice ?? "") }); }, [p, reset]);

  const v = watch();
  const ppc = Number(v.piecesPerCase), half = num(v.halfCasePieces), quarter = num(v.quarterCasePieces);
  const caseMrp = caseMrpText(v.pieceMrp, ppc);
  const priceError = (!editing || admin) && caseMrp && toPaise(v.retailerCasePrice) !== null && toPaise(v.retailerCasePrice)! > toPaise(caseMrp)! ? "The retailer price per case cannot be higher than the case MRP." : undefined;
  const packError = useMemo(() => {
    if (half !== null && (!Number.isInteger(half) || half >= ppc)) return "The half case must be a whole number of pieces, smaller than the full case.";
    if (quarter !== null && (!Number.isInteger(quarter) || quarter >= ppc || (half !== null && quarter >= half))) return "The quarter case must be a whole number of pieces, smaller than the half case.";
    if ((half !== null || quarter !== null) && !ppc) return "Enter the pieces per case first.";
    return undefined;
  }, [half, quarter, ppc]);
  const canEditPackaging = !editing || admin;
  const approvedByOffice = editing && !admin && p && p.status !== "PENDING" && p.status !== "REJECTED";

  const save = useMutation({
    mutationFn: async (f: z.output<typeof ProductForm>) => {
      let pid = id;
      if (!editing) {
        const created = await api("/products", { method: "POST", body: JSON.stringify({ productCode: f.productCode.trim(), name: f.name.trim(), description: f.description?.trim() || null, barcode: f.barcode?.trim() || null, categoryId: f.categoryId,
          brandId: f.brandId || null, manufacturerId: f.manufacturerId || null, piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces), pieceMrp: f.pieceMrp, retailerCasePrice: f.retailerCasePrice || null, distributorCasePrice: f.distributorCasePrice || null, approveNow: admin && approveNow && !!f.retailerCasePrice }) }, Product);
        pid = created.id;
      } else if (p) {
        const body: Record<string, unknown> = {};
        if (f.name.trim() !== p.name) body.name = f.name.trim();
        if ((f.description ?? "").trim() !== (p.description ?? "")) body.description = f.description?.trim() || null;
        if ((f.barcode ?? "").trim() !== (p.barcode ?? "")) { if (f.barcode?.trim()) body.barcode = f.barcode.trim(); else body.clearBarcode = true; }
        if (f.categoryId !== (p.categoryId ?? "")) body.categoryId = f.categoryId;
        if ((f.brandId ?? "") !== (p.brandId ?? "")) { if (f.brandId) body.brandId = f.brandId; else body.clearBrand = true; }
        if ((f.manufacturerId ?? "") !== (p.manufacturerId ?? "")) { if (f.manufacturerId) body.manufacturerId = f.manufacturerId; else body.clearManufacturer = true; }
        if (Object.keys(body).length) await api(`/products/${p.id}`, { method: "PATCH", body: JSON.stringify(body) }, Product);
        const base = p.pendingPrice;
        const pricingChanged = admin && (f.piecesPerCase !== (p.packaging.piecesPerCase ?? 0)
          || toPaise(f.pieceMrp) !== toPaise(base?.pieceMrp ?? p.pieceMrp ?? "0")
          || toPaise(f.retailerCasePrice) !== toPaise((base ? base.retailerCasePrice : p.retailerCasePrice) ?? undefined)
          || toPaise(f.distributorCasePrice) !== toPaise((base ? base.distributorCasePrice : p.distributorCasePrice) ?? undefined));
        if (pricingChanged)
          await api(`/products/${p.id}/pricing`, { method: "PUT", body: JSON.stringify({ piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces), pieceMrp: f.pieceMrp,
            retailerCasePrice: f.retailerCasePrice || null, distributorCasePrice: f.distributorCasePrice || null, approveNow: approveNow && !!f.retailerCasePrice }) }, Product);
        else if (admin && (num(f.halfCasePieces) !== p.packaging.halfCasePieces || num(f.quarterCasePieces) !== p.packaging.quarterCasePieces))
          await api(`/products/${p.id}/packaging`, { method: "PUT", body: JSON.stringify({ piecesPerCase: f.piecesPerCase, halfCasePieces: num(f.halfCasePieces), quarterCasePieces: num(f.quarterCasePieces) }) }, Product);
      }
      let imageError: string | null = null;   // the product itself is already saved: a picture that fails must not make the person save it twice
      if (file && pid) { try { const fid = await apiUpload(file, "product_image"); await api(`/products/${pid}/image`, { method: "PUT", body: JSON.stringify({ fileId: fid }) }, Product); } catch (e) { imageError = errorText(e); } }
      return { pid: pid!, imageError };
    },
    onSuccess: ({ pid, imageError }) => { for (const k of ["products", "product", "approvals", "dashboard", "masters"]) qc.invalidateQueries({ queryKey: [k] });
      toast.success(editing ? (approvedByOffice ? "Changes submitted for approval." : "Product saved.") : admin && approveNow ? "Product added and approved." : "Product added and sent for approval."); if (imageError) toast.error(`Saved, but the picture was not uploaded: ${imageError} Open the product and choose the picture again.`); nav(`/products/${pid}`); },
    onError: (e) => toast.error(errorText(e)),
  });

  if (editing && existing.isError) return <Card><ErrorState error={existing.error} onRetry={() => existing.refetch()} /></Card>;
  if (editing && !p) return <PageLoader label="Loading product" />;
  const dis = save.isPending;
  return (
    <>
      <PageHeader crumbs={[{ to: "/products", label: "Products" }, ...(editing && p ? [{ to: `/products/${p.id}`, label: p.productCode }, { label: "Edit" }] : [{ label: "Add product" }])]} title={editing ? `Edit ${p?.name ?? "product"}` : "Add product"}
        subtitle={editing ? undefined : admin ? "As the administrator you can approve the product straight away." : "A new product goes to an administrator for approval before it appears in the catalogue."} />
      {approvedByOffice && <Banner tone="info">This product is approved, so your changes are sent to an administrator and only take effect once approved.</Banner>}
      <Card>
        <form onSubmit={handleSubmit(f => save.mutate(f as z.output<typeof ProductForm>))} noValidate>
          <section className="x-form-section"><h3>Basic information</h3><div className="sub">How the product is named and identified.</div>
            <div className="x-form-grid">
              <Field label="Product name" required {...register("name")} error={errors.name?.message} autoFocus />
              <Field label="Product code" required readOnly={editing} help={editing ? "A product code cannot be changed." : "Your own unique code, such as BEV-001."} {...register("productCode")} error={errors.productCode?.message} />
              <Field label="Barcode" help="Optional. Must be unique." {...register("barcode")} error={errors.barcode?.message} />
              <div />
              <div className="full"><TextareaField label="Description" {...register("description")} error={errors.description?.message} /></div>
            </div></section>
          <section className="x-form-section"><h3>Classification</h3><div className="sub">Category, brand and manufacturer. Add new ones from the Catalogue menu.</div>
            <div className="x-form-grid">
              <SelectField label="Category" required placeholder="Choose a category" options={opts(cats.data)} {...register("categoryId")} error={errors.categoryId?.message} />
              <SelectField label="Brand" placeholder="No brand" options={opts(brands.data)} {...register("brandId")} />
              <SelectField label="Manufacturer" placeholder="No manufacturer" options={opts(makers.data)} {...register("manufacturerId")} />
            </div></section>
          <section className="x-form-section"><h3>Packaging</h3><div className="sub">{canEditPackaging ? "Pieces per case, plus optional half and quarter cases for authorised order processing. They never appear as prices in the catalogue." : "Only an administrator can change the packaging."}</div>
            <div className="x-form-grid">
              <Field label="Half case (pieces)" type="number" min={1} disabled={!canEditPackaging} help="Optional, e.g. 5 for a 9-piece case." {...register("halfCasePieces")} />
              <Field label="Quarter case (pieces)" type="number" min={1} disabled={!canEditPackaging} help="Optional, e.g. 3 for a 9-piece case." {...register("quarterCasePieces")} error={packError} />
            </div>{packError && <div className="x-err" style={{ marginTop: 8 }}>{packError}</div>}</section>
          {!editing || admin ? (
            <section className="x-form-section"><h3>Pricing</h3><div className="sub">Amounts are exact decimals. No tax is assumed; configure tax separately when it is verified.{editing && " A change creates a pending version; the approved price stays in force, and in history, until the new one is approved."}</div>
              {editing && <div style={{ marginBottom: 12 }}><Badge tone={p?.pendingPrice ? "warn" : "success"}>{p?.pendingPrice ? "Pending approval" : p?.retailerCasePrice ? "Approved" : "No approved price"}</Badge>{p?.pendingPrice && p.retailerCasePrice && <span className="muted small"> &nbsp;Approved price in force: {money(p.retailerCasePrice)} per case</span>}</div>}
              <div className="x-form-grid">
                <Field label="Pieces per case" required type="number" min={1} step={1} disabled={!canEditPackaging} help="Whole pieces in one full case." {...register("piecesPerCase")} error={errors.piecesPerCase?.message as string | undefined} />
                <Field label="Individual piece MRP" required prefix="₹" inputMode="decimal" {...register("pieceMrp")} error={errors.pieceMrp?.message} />
                <Field label="Total case MRP" prefix="₹" readOnly tabIndex={-1} value={caseMrp ?? ""} onChange={() => undefined} help="Calculated: piece MRP × pieces per case. It cannot be edited." />
                <Field label="Retailer selling price per case" prefix="₹" inputMode="decimal" help="Leave empty if not decided yet: an administrator enters it before the price can be approved." {...register("retailerCasePrice")} error={errors.retailerCasePrice?.message ?? priceError} />
                <Field label="Distributor purchase cost per case" prefix="₹" inputMode="decimal" help="What the agency pays its supplier. Internal: only administrators see it; it is never a selling price." {...register("distributorCasePrice")} error={errors.distributorCasePrice?.message} />
              </div>
            </section>
          ) : <section className="x-form-section"><h3>Pricing</h3><div className="sub">Prices change through the approval workflow so every version is kept. Use <b>Propose price</b> on the product page.</div>
            <dl className="x-dl"><dt>Piece MRP</dt><dd>{p?.pieceMrp ? money(p.pieceMrp) : "—"}</dd><dt>Case MRP</dt><dd>{p?.caseMrp ? money(p.caseMrp) : "—"}</dd><dt>Retailer price per case</dt><dd>{p?.retailerCasePrice ? money(p.retailerCasePrice) : <span className="muted">Pending retailer price</span>}</dd></dl></section>}
          <section className="x-form-section"><h3>Product image</h3><div className="sub">Stored privately and shown through a short-lived secure link.</div>
            <ImagePicker file={file} onFile={setFile} currentFileId={p?.imageFileId} name={v.name || "product"} maxMb={3} /></section>
          <div className="x-form-foot">
            {admin && <label className="x-check" style={{ marginRight: "auto" }}><input type="checkbox" checked={approveNow} onChange={e => setApproveNow(e.target.checked)} /><span>{editing ? "Approve the price change immediately" : "Approve immediately"}</span></label>}
            <Button type="button" variant="secondary" onClick={() => nav(editing && p ? `/products/${p.id}` : "/products")}>Cancel</Button>
            <Button type="submit" loading={dis} disabled={!!packError || !!priceError || (approveNow && !v.retailerCasePrice)}>{editing ? "Save changes" : admin && approveNow ? "Add and approve" : "Add product"}</Button>
          </div>
        </form>
      </Card>
    </>
  );
}
