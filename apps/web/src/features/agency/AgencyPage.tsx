import { notStored, notStoredMessage } from "./verify-saved.ts";
import { useEffect, useState } from "react";
import { Controller, useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { AgencyProfile, AgencyProfileIn, ifscBankHint, invoiceNumberExample } from "@inaivo/contracts";
import { api, ApiError, apiUpload } from "../../lib/api.ts";
import { RefreshProfile, refreshAgency } from "./RefreshProfile.tsx";
import { useCan } from "../../lib/permissions.ts";
import { initials } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, errorText, ErrorState, Field, forgetPictureLinks, PageHeader, SignedImage, Viewable, PageLoader, Skeleton, TextareaField, useToast } from "../../components/ui.tsx";
import { ImagePicker } from "../../components/ImagePicker.tsx";
import { BankSelect } from "../../components/BankSelect.tsx";

type Values = z.input<typeof AgencyProfileIn>;
const EMPTY: Values = { legalName: "", displayName: "", ownerName: "", gstin: "", addressLine1: "", addressLine2: "", locality: "", city: "", district: "", state: "", postalCode: "", countryCode: "IN", phone: "", email: "", invoicePrefix: "INV", invoiceFooter: "", timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true };

import { AgencyCardPage } from "./AgencyCardPage.tsx";

/** Administrator edits the profile; everyone else gets the read-only identity card (the server sends them nothing more). */
export function AgencyPage() { return useCan()("agency:write") ? <AgencyAdminPage /> : <AgencyCardPage />; }

function AgencyAdminPage() {
  const can = useCan(), admin = can("agency:write"), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["agency", "profile"], queryFn: () => api("/agency/profile", {}, AgencyProfile), retry: false });
  const p = q.data;
  const caps = useQuery({ queryKey: ["capabilities"], queryFn: () => api("/capabilities", {}, z.object({ agencyAddressDetail: z.boolean().optional() }).passthrough()), retry: false });
  const detailOk = caps.data?.agencyAddressDetail === true || (p != null && p.district !== undefined);   // village / locality and district need a database update that may not be applied yet
  const { register, handleSubmit, reset, setError, watch, control, formState: { errors, isDirty } } = useForm<Values>({ resolver: zodResolver(AgencyProfileIn), defaultValues: EMPTY, mode: "onTouched" });
  const prefix = watch("invoicePrefix") ?? "";
  const bankHint = ifscBankHint(watch("bankName"), watch("bankIfsc"));
  const [file, setFile] = useState<File | null>(null);
  useEffect(() => { if (p) reset({ ...EMPTY, ...p, ownerName: p.ownerName ?? "", gstin: p.gstin ?? "", addressLine2: p.addressLine2 ?? "", locality: p.locality ?? "", district: p.district ?? "", invoiceFooter: p.invoiceFooter ?? "", upiId: p.upiId ?? "", upiPayeeName: p.upiPayeeName ?? "", fssaiNumber: p.fssaiNumber ?? "", invoiceDeclaration: p.invoiceDeclaration ?? "", bankName: p.bankName ?? "", bankAccountNumber: p.bankAccountNumber ?? "", bankIfsc: p.bankIfsc ?? "" }); }, [p, reset]);
  const notSet = q.isError && (q.error as { code?: string }).code === "PROFILE_NOT_CONFIGURED";
  const save = useMutation({
    mutationFn: async ({ city: _city, locality: _locality, ...v }: Values) => {
      const sent = { ...v, invoicePrefix: (v.invoicePrefix ?? "").trim().toUpperCase(), ownerName: (v.ownerName ?? "").trim(), gstin: (v.gstin ?? "").trim().toUpperCase() || null, addressLine2: (v.addressLine2 ?? "").trim() || null, upiId: (v.upiId ?? "").trim() || null, upiPayeeName: (v.upiPayeeName ?? "").trim() || null, fssaiNumber: (v.fssaiNumber ?? "").trim() || null, invoiceDeclaration: (v.invoiceDeclaration ?? "").trim() || null, district: (v.district ?? "").trim() || null, invoiceFooter: v.invoiceFooter || null,
        bankName: (v.bankName ?? "").replace(/\s+/g, " ").trim() || null, bankAccountNumber: (v.bankAccountNumber ?? "").replace(/[ -]/g, "") || null, bankIfsc: (v.bankIfsc ?? "").replace(/ /g, "").toUpperCase() || null };
      const saved = await api("/agency/profile", { method: "PUT", body: JSON.stringify(sent) }, AgencyProfile);
      const missing = notStored(sent, saved as unknown as Record<string, unknown>);
      if (missing.length) throw new Error(notStoredMessage(missing));   // never say "saved" for something the server did not keep
      return saved;
    },
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["agency"] }); toast.success("Agency profile saved."); }, onError: e => {   // the server re-checks every rule: show its message next to the field, and keep what was typed
      const rows = e instanceof ApiError && Array.isArray(e.details) ? (e.details as { field: string; message: string }[]) : [];
      rows.forEach(r => setError(r.field as keyof Values, { type: "server", message: r.message }));
      toast.error(rows.length ? "Please correct the highlighted fields." : errorText(e));
    },
  });
  const logo = useMutation({
    mutationFn: async () => { const id = await apiUpload(file!, "agency_logo"); return api("/agency/logo", { method: "PUT", body: JSON.stringify({ fileId: id }) }, AgencyProfile); },
    onSuccess: saved => {
      const old = p?.logoFileId;
      qc.setQueryData(["agency", "profile"], saved);                                      // the header and this page change at once, before the refetch below confirms it
      if (old && old !== saved.logoFileId) { qc.removeQueries({ queryKey: ["signed-url", old] }); forgetPictureLinks([old]); }   // never show the replaced picture again
      void refreshAgency(qc).catch(() => undefined);
      setFile(null); toast.success("Agency logo updated.");
    },
    onError: e => toast.error(`The logo was not changed. ${errorText(e)}`),   // the saved logo is untouched
  });
  if (q.isLoading) return <PageLoader label="Loading agency profile" />;
  if (q.isError && !notSet) return <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card>;
  const dis = !admin;
  return (
    <>
      <PageHeader title="Agency profile" subtitle="Your agency's identity on invoices and in the app. Anything you have not supplied yet stays empty; nothing is filled in for you." actions={<RefreshProfile />} />
      {!admin && <Banner tone="info">Only an administrator can change the agency profile.</Banner>}
      {notSet && <Banner tone="warn">The agency profile has not been set up yet. Enter the agency name to begin.</Banner>}
      <div className="x-grid main-side" style={{ alignItems: "start" }}>
        <Card>
          <form onSubmit={handleSubmit(v => save.mutate(v))} noValidate>
            <section className="x-form-section"><h3>Business</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <Field label="Agency name" required disabled={dis} {...register("displayName")} error={errors.displayName?.message} />
              <Field label="Proprietor name" required disabled={dis} {...register("ownerName")} error={errors.ownerName?.message} />
              <Field label="Legal name" disabled={dis} help="As registered. Optional; leave empty until confirmed." {...register("legalName")} error={errors.legalName?.message} />
              <Field label="GSTIN / GST number" required disabled={dis} autoCapitalize="characters" maxLength={15} placeholder="Enter GSTIN" help="15 characters." {...register("gstin")} error={errors.gstin?.message} />
            </div></section>
            <section className="x-form-section"><h3>Contact</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <Field label="Phone number" required disabled={dis} inputMode="numeric" autoComplete="tel-national" help="Exactly 10 digits." {...register("phone")} error={errors.phone?.message} />
              <Field label="Email address" type="email" required disabled={dis} {...register("email")} error={errors.email?.message} />
            </div></section>
            <section className="x-form-section"><h3>Address</h3><div className="x-form-grid" style={{ marginTop: 14 }}>
              <div className="full"><Field label="Address line 1" required disabled={dis} {...register("addressLine1")} error={errors.addressLine1?.message} /></div>
              <div className="full"><Field label="Address line 2" disabled={dis} help="Optional." {...register("addressLine2")} error={errors.addressLine2?.message} /></div>
              <Field label="District" required disabled={dis || !detailOk} {...register("district")} error={errors.district?.message} />
              <Field label="State" required disabled={dis} {...register("state")} error={errors.state?.message} />
              <Field label="PIN code" required disabled={dis} inputMode="numeric" autoComplete="postal-code" help="Exactly 6 digits." {...register("postalCode")} error={errors.postalCode?.message} />
              <Field label="Country" required disabled {...register("countryCode")} help="India" />
            </div></section>
            <section className="x-form-section"><h3>Bank details</h3>
              <p className="muted small" style={{ margin: "6px 0 0" }}>Optional. Printed under the signature on every invoice when set. Copy them from a cheque or the passbook; nothing is filled in for you, and only an administrator can change them.</p>
              <div className="x-form-grid" style={{ marginTop: 14 }} data-testid="bank-details">
                <Controller control={control} name="bankName" render={({ field }) => <BankSelect label="Bank name" value={field.value ?? ""} onChange={field.onChange} onBlur={field.onBlur} disabled={dis} error={errors.bankName?.message} help="Choose from the list or type your own." />} />
                <Field label="Account number" disabled={dis} inputMode="numeric" autoComplete="off" maxLength={29} help="6 to 24 digits." {...register("bankAccountNumber")} error={errors.bankAccountNumber?.message} />
                <Field label="IFSC code" disabled={dis} autoCapitalize="characters" autoComplete="off" maxLength={11} placeholder="e.g. ABCD0123456" help={bankHint ?? "11 characters: 4 letters, 0, then 6 letters or digits."} {...register("bankIfsc")} error={errors.bankIfsc?.message} />
              </div>
              {bankHint && <div className="x-bank-hint" role="status">{bankHint}</div>}
            </section>
            <section className="x-form-section"><h3>Invoice settings</h3><div className="x-inv-stack">
              <div className="x-inv-block" data-testid="inv-prefix"><Field label="Invoice number prefix" required disabled={dis} maxLength={10} autoCapitalize="characters" help="1 to 10 letters, digits, - or /. Changes only the invoices you create from now on." {...register("invoicePrefix")} error={errors.invoicePrefix?.message} /></div>
              <div className="x-inv-block x-invoice-preview" aria-live="polite" data-testid="invoice-preview">
                <span className="muted small">Example invoice number (not an issued invoice)</span>
                <code>{invoiceNumberExample(prefix)}</code>
              </div>
              <div className="x-inv-block" data-testid="inv-currency"><Field label="Currency" disabled {...register("currencyCode")} help="Indian rupee (₹)" /></div>
              <div className="x-inv-block"><TextareaField label="Invoice footer" disabled={dis} help="Optional. Printed at the bottom of every invoice, e.g. payment terms." {...register("invoiceFooter")} error={errors.invoiceFooter?.message} /></div>
              <div className="x-inv-block"><Field label="UPI ID" disabled={dis} placeholder="name@bank" help="Optional. When set, invoices print a UPI QR code. Leave empty to print none." {...register("upiId")} error={errors.upiId?.message} /></div>
              <div className="x-inv-block"><Field label="UPI payee name" disabled={dis} placeholder="Name shown in the UPI app" help="Optional. The name a customer's UPI app shows when they scan the invoice QR code. If empty, the agency name is used." {...register("upiPayeeName")} error={errors.upiPayeeName?.message} /></div>
              <div className="x-inv-block"><Field label="FSSAI License / Registration Number" disabled={dis} inputMode="numeric" maxLength={14} help="Optional. 14 digits, numbers only. Printed on invoices and documents when set." {...register("fssaiNumber")} error={errors.fssaiNumber?.message} /></div>
              <div className="x-inv-block"><TextareaField label="Invoice declaration" disabled={dis} help="Optional. Printed on invoices exactly as you write it. Nothing is added for you." {...register("invoiceDeclaration")} error={errors.invoiceDeclaration?.message} /></div>
              <div className="x-inv-block"><label className="x-check"><input type="checkbox" disabled={dis} {...register("taxEnabled")} /><span>Apply tax on invoices <span className="muted small">(tax is only calculated for products with a verified HSN and rate; none is assumed)</span></span></label></div>
            </div></section>
            {admin && <div className="x-form-foot"><Button type="submit" loading={save.isPending} disabled={!isDirty && !notSet}>Save profile</Button></div>}
          </form>
        </Card>
        <Card>
          <CardHead title="Agency logo" sub="Shown in the header. Not the INAIVO app logo." />
          <div className="x-card-pad" style={{ display: "grid", gap: 16 }}>
            <div style={{ display: "flex", gap: 16, alignItems: "center" }}>
              <Viewable fileId={p?.logoFileId} label={`${p?.displayName ?? "Agency"} logo`}><div className="x-thumb lg" style={{ background: "#fff" }}><SignedImage fileId={p?.logoFileId} alt={`${p?.displayName ?? "Agency"} logo`} fallback={<span style={{ fontSize: 34, fontWeight: 700, color: "var(--forest)" }}>{initials(p?.displayName ?? "A")}</span>} /></div></Viewable>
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
