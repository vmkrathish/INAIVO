import { useEffect, useState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import type { z } from "zod";
import { AgencyProfile, AgencyProfileIn } from "@inaivo/contracts";
import { api, apiUpload } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { initials } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, errorText, ErrorState, Field, PageHeader, SignedImage, Skeleton, TextareaField, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";

type Values = z.input<typeof AgencyProfileIn>;
const EMPTY: Values = { legalName: "", displayName: "", ownerName: "", gstin: "", addressLine1: "", addressLine2: "", city: "", state: "", postalCode: "", countryCode: "IN", phone: "", email: "", invoicePrefix: "INV", invoiceFooter: "", timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true };

export function AgencyPage() {
  const can = useCan(), admin = can("agency:write"), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["agency", "profile"], queryFn: () => api("/agency/profile", {}, AgencyProfile), retry: false });
  const { register, handleSubmit, reset, formState: { errors, isDirty } } = useForm<Values>({ resolver: zodResolver(AgencyProfileIn), defaultValues: EMPTY });
  const [file, setFile] = useState<File | null>(null);
  const p = q.data;
  useEffect(() => { if (p) reset({ ...EMPTY, ...p, ownerName: p.ownerName ?? "", gstin: p.gstin ?? "", addressLine2: p.addressLine2 ?? "", invoiceFooter: p.invoiceFooter ?? "" }); }, [p, reset]);
  const notSet = q.isError && (q.error as { code?: string }).code === "PROFILE_NOT_CONFIGURED";
  const save = useMutation({
    mutationFn: (v: Values) => api("/agency/profile", { method: "PUT", body: JSON.stringify({ ...v, ownerName: v.ownerName ?? "", gstin: v.gstin || null, addressLine2: v.addressLine2 || null, invoiceFooter: v.invoiceFooter || null }) }, AgencyProfile),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["agency"] }); toast.success("Agency profile saved."); }, onError: e => toast.error(errorText(e)),
  });
  const logo = useMutation({
    mutationFn: async () => { const id = await apiUpload(file!, "agency_logo"); return api("/agency/logo", { method: "PUT", body: JSON.stringify({ fileId: id }) }, AgencyProfile); },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["agency"] }); qc.invalidateQueries({ queryKey: ["signed-url"] }); setFile(null); toast.success("Agency logo updated."); }, onError: e => toast.error(errorText(e)),
  });
  if (q.isLoading) return <><PageHeader title="Agency profile" /><Card><div className="x-card-pad"><Skeleton h={220} /></div></Card></>;
  if (q.isError && !notSet) return <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card>;
  const dis = !admin;
  return (
    <>
      <PageHeader title="Agency profile" subtitle="Your agency's identity on invoices and in the app. Anything you have not supplied yet stays empty; nothing is filled in for you." />
      {!admin && <Banner tone="info">Only an administrator can change the agency profile.</Banner>}
      {notSet && <Banner tone="warn">The agency profile has not been set up yet. Enter the agency name to begin.</Banner>}
      <div className="x-grid main-side" style={{ alignItems: "start" }}>
        <Card>
          <form onSubmit={handleSubmit(v => save.mutate(v))} noValidate>
            <section className="x-form-section"><h3>Business</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <Field label="Agency name" required disabled={dis} {...register("displayName")} error={errors.displayName?.message} />
              <Field label="Owner name" disabled={dis} {...register("ownerName")} error={errors.ownerName?.message} />
              <Field label="Legal name" disabled={dis} help="As registered. Leave empty until confirmed." {...register("legalName")} error={errors.legalName?.message} />
              <Field label="GSTIN" disabled={dis} help="Leave empty if not supplied. It is never guessed." {...register("gstin")} error={errors.gstin?.message} />
            </div></section>
            <section className="x-form-section"><h3>Contact</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <Field label="Phone" disabled={dis} inputMode="tel" {...register("phone")} error={errors.phone?.message} /><Field label="Email" type="email" disabled={dis} {...register("email")} error={errors.email?.message} />
            </div></section>
            <section className="x-form-section"><h3>Address</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <div className="full"><Field label="Address line 1" disabled={dis} {...register("addressLine1")} error={errors.addressLine1?.message} /></div><div className="full"><Field label="Address line 2" disabled={dis} {...register("addressLine2")} /></div>
              <Field label="City" disabled={dis} {...register("city")} error={errors.city?.message} /><Field label="State" disabled={dis} {...register("state")} error={errors.state?.message} />
              <Field label="PIN code" disabled={dis} {...register("postalCode")} error={errors.postalCode?.message} /><Field label="Country" disabled {...register("countryCode")} help="India" />
            </div></section>
            <section className="x-form-section"><h3>Invoice settings</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <Field label="Invoice number prefix" disabled={dis} help="Invoice numbers look like INV-000123." {...register("invoicePrefix")} error={errors.invoicePrefix?.message} /><Field label="Currency" disabled {...register("currencyCode")} help="Indian rupee (₹)" />
              <div className="full"><TextareaField label="Invoice footer" disabled={dis} help="Printed at the bottom of every invoice, e.g. payment terms." {...register("invoiceFooter")} error={errors.invoiceFooter?.message} /></div>
              <div className="full"><label className="x-check"><input type="checkbox" disabled={dis} {...register("taxEnabled")} /><span>Apply tax on invoices <span className="muted small">(tax is only calculated for products with a verified HSN and rate; none is assumed)</span></span></label></div>
            </div></section>
            {admin && <div className="x-form-foot"><Button type="submit" loading={save.isPending} disabled={!isDirty && !notSet}>Save profile</Button></div>}
          </form>
        </Card>
        <Card>
          <CardHead title="Agency logo" sub="Shown in the header. Not the INAIVO app logo." />
          <div className="x-card-pad" style={{ display: "grid", gap: 16 }}>
            <div style={{ display: "flex", gap: 16, alignItems: "center" }}>
              <div className="x-thumb lg" style={{ background: "#fff" }}><SignedImage fileId={p?.logoFileId} alt={`${p?.displayName ?? "Agency"} logo`} fallback={<span style={{ fontSize: 34, fontWeight: 700, color: "var(--forest)" }}>{initials(p?.displayName ?? "A")}</span>} /></div>
              <div className="muted small">{p?.logoFileId ? "This is the logo shown to your team." : "No logo uploaded yet. Initials are shown instead."}</div>
            </div>
            {admin ? <>
              <ImagePicker file={file} onFile={setFile} currentFileId={null} name="agency logo" maxMb={2} hint="PNG, JPEG or WebP, up to 2 MB. A square image on a plain background works best." />
              <Button disabled={!file || !p} loading={logo.isPending} icon="upload" onClick={() => logo.mutate()}>Upload and use this logo</Button>
              {!p && <div className="muted small">Save the profile first, then upload the logo.</div>}
            </> : null}
          </div>
        </Card>
      </div>
    </>
  );
}
