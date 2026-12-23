import { lazy, Suspense, useEffect, useMemo, useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { CustomerRequest, CustomerRequestDetail, RouteRow, shopLocationError } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { Banner, Button, Card, CardHead, ErrorState, errorText, Field, PageHeader, Segmented, SelectField, Skeleton, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { REQ, useCustomerRequestDetails, useRequestsRefresh } from "./shared.tsx";

const ShopLocationPicker = lazy(() => import("../../components/map/ShopLocationPicker.tsx"));   // the map library loads only when this page is opened

export interface Shop {
  shopName: string; ownerName: string; phone: string; altPhone: string; address: string; state: string; district: string; city: string; postalCode: string; gstin: string;
  routeId: string; latitude: string; longitude: string; notes: string;
}
export const EMPTY_SHOP: Shop = { shopName: "", ownerName: "", phone: "", altPhone: "", address: "", state: "Tamil Nadu", district: "", city: "", postalCode: "", gstin: "", routeId: "", latitude: "", longitude: "", notes: "" };
const DRAFT_KEY = "inaivo.customer-request.draft";
const STEPS = ["shop", "business", "location", "details", "review"] as const;
type Step = (typeof STEPS)[number];
const LABEL: Record<Step, string> = { shop: "1 Shop", business: "2 Route", location: "3 Location", details: "4 Details", review: "5 Review" };
const digits = (v: string, n: number) => v.replace(/\D/g, "").slice(0, n);

/** What is still missing, per field. Required here = required by the server: an incomplete request cannot be submitted. GPS and the route stay optional. */
export function shopErrors(v: Shop): Partial<Record<keyof Shop, string>> {
  const e: Partial<Record<keyof Shop, string>> = {};
  if (!v.shopName.trim()) e.shopName = "Enter the shop name.";
  if (!v.ownerName.trim()) e.ownerName = "Enter the owner's name.";
  if (!/^[0-9]{10}$/.test(v.phone.trim())) e.phone = "Enter a 10-digit phone number.";
  if (v.altPhone.trim() && !/^[0-9]{10}$/.test(v.altPhone.trim())) e.altPhone = "Enter 10 digits, or leave it empty.";
  if (!v.address.trim()) e.address = "Enter the shop address.";
  if (!v.city.trim()) e.city = "Enter the city or town.";
  if (!/^[0-9]{6}$/.test(v.postalCode.trim())) e.postalCode = "Enter the 6-digit PIN code.";
  const loc = shopLocationError(v.latitude, v.longitude);
  if ((v.latitude || v.longitude) && loc) e.latitude = loc;
  return e;
}
const STEP_FIELDS: Record<Step, (keyof Shop)[]> = { shop: ["shopName", "ownerName", "phone", "altPhone", "address", "city", "postalCode"], business: [], location: ["latitude"], details: [], review: [] };

const body = (v: Shop, more: boolean) => ({
  requestType: "NEW_CUSTOMER", shopName: v.shopName.trim(), ownerName: v.ownerName.trim(), phone: v.phone.trim(), altPhone: more ? v.altPhone.trim() || undefined : undefined, address: v.address.trim(),
  city: v.city.trim(), district: more ? v.district.trim() || undefined : undefined, state: more ? v.state.trim() || undefined : undefined, postalCode: v.postalCode.trim(), gstin: v.gstin.trim() || undefined,
  routeId: v.routeId || undefined, latitude: v.latitude || undefined, longitude: v.longitude || undefined, notes: v.notes.trim() || undefined,
});

/** New customer request (or the correction of a pending / returned one): five short sections, a review screen, and progress that survives a refresh or a dropped connection. */
export function CustomerRequestFormPage() {
  const { id } = useParams(), nav = useNavigate(), toast = useToast(), refresh = useRequestsRefresh(), more = useCustomerRequestDetails();
  const [step, setStep] = useState<Step>("shop"), [v, setV] = useState<Shop>(EMPTY_SHOP), [shown, setShown] = useState(false), [restored, setRestored] = useState(false), [loaded, setLoaded] = useState(!id);
  const existing = useQuery({ queryKey: [REQ, "customer", "detail", id], enabled: !!id, queryFn: () => api(`/customer-requests/${id}`, {}, CustomerRequestDetail), staleTime: 0 });
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000 });
  const activeRoutes = useMemo(() => (routes.data ?? []).filter(r => r.active !== false), [routes.data]);
  useEffect(() => {
    if (id) return;
    try { const raw = localStorage.getItem(DRAFT_KEY); if (raw) { setV({ ...EMPTY_SHOP, ...JSON.parse(raw) }); setRestored(true); } } catch { /* an unreadable draft is ignored */ }
  }, [id]);
  useEffect(() => {
    const r = existing.data; if (!r || loaded) return;
    if (!r.editable) { nav(`/customer-requests/${r.id}`, { replace: true }); return; }
    setV({ shopName: r.shopName ?? "", ownerName: r.ownerName ?? "", phone: r.phone ?? "", altPhone: r.altPhone ?? "", address: r.address ?? "", state: r.state ?? "", district: r.district ?? "", city: r.city ?? "",
      postalCode: r.postalCode ?? "", gstin: r.gstin ?? "", routeId: r.routeId ?? "", latitude: r.latitude ?? "", longitude: r.longitude ?? "", notes: r.notes ?? "" });
    setLoaded(true);
  }, [existing.data, loaded, nav]);
  useEffect(() => { if (!id) { try { localStorage.setItem(DRAFT_KEY, JSON.stringify(v)); } catch { /* storage may be unavailable */ } } }, [v, id]);

  const errs = shopErrors(v), set = (k: keyof Shop) => (e: { target: { value: string } }) => setV(x => ({ ...x, [k]: e.target.value }));
  const phone = (k: "phone" | "altPhone") => (e: { target: { value: string } }) => setV(x => ({ ...x, [k]: digits(e.target.value, 10) }));
  const bad = (k: keyof Shop) => (shown ? errs[k] : undefined);
  const stepOk = (s: Step) => STEP_FIELDS[s].every(k => !errs[k]);
  const idx = STEPS.indexOf(step);
  const go = (s: Step) => { if (STEPS.indexOf(s) > idx) { setShown(true); for (const p of STEPS.slice(0, STEPS.indexOf(s))) if (!stepOk(p)) return setStep(p); } setStep(s); };
  const send = useMutation({
    mutationFn: () => api(id ? `/customer-requests/${id}` : "/customer-requests", { method: id ? "PUT" : "POST", body: JSON.stringify(body(v, more)) }, CustomerRequest),
    onSuccess: r => { try { localStorage.removeItem(DRAFT_KEY); } catch { /* ignore */ } refresh(); toast.success(`${r.requestNumber} ${id ? "updated and sent for review" : "sent for review"}`); nav(`/customer-requests/${r.id}`); },
  });
  const submit = () => { setShown(true); const first = STEPS.find(s => !stepOk(s)); if (first) return setStep(first); send.mutate(); };
  const startOver = () => { try { localStorage.removeItem(DRAFT_KEY); } catch { /* ignore */ } setV(EMPTY_SHOP); setRestored(false); setStep("shop"); setShown(false); };

  if (id && existing.isLoading) return <SkeletonRows />;
  if (id && existing.isError) return <ErrorState error={existing.error} onRetry={() => existing.refetch()} />;
  const hint = [v.address, v.city, v.postalCode].filter(Boolean).join(", ");
  return (
    <>
      <PageHeader title={id ? "Correct customer request" : "New customer request"} crumbs={[{ to: "/customer-requests", label: "Customer requests" }, { label: id ? "Correct" : "New" }]}
        subtitle="Register a shop that is not yet a customer. The customer record is created only when the office approves it." />
      {restored && !id && <Banner tone="info">Your unfinished request was restored. <Button sm variant="ghost" onClick={startOver}>Start a new one</Button></Banner>}
      {id && existing.data?.status === "RETURNED" && <Banner tone="warn"><b>Returned for correction.</b> {existing.data.reviewNote}</Banner>}
      <div style={{ margin: "12px 0" }}><Segmented value={step} onChange={go} options={STEPS.map(s => ({ value: s, label: LABEL[s] }))} /></div>
      <Card>
        {step === "shop" && <>
          <CardHead title="Shop information" sub="Fields marked * are required." />
          <div className="x-form-grid" style={{ padding: 16 }}>
            <Field label="Shop name" required value={v.shopName} onChange={set("shopName")} maxLength={200} error={bad("shopName")} />
            <Field label="Owner name" required value={v.ownerName} onChange={set("ownerName")} maxLength={150} error={bad("ownerName")} />
            <Field label="Phone" required inputMode="numeric" value={v.phone} onChange={phone("phone")} error={bad("phone")} help="10 digits. This becomes the shop's sign-in." />
            {more && <Field label="Alternate phone" inputMode="numeric" value={v.altPhone} onChange={phone("altPhone")} error={bad("altPhone")} />}
            <div style={{ gridColumn: "1 / -1" }}><TextareaField label="Shop address" required value={v.address} onChange={set("address")} maxLength={500} error={bad("address")} /></div>
            <Field label="City / town" required value={v.city} onChange={set("city")} maxLength={100} error={bad("city")} />
            {more && <Field label="District" value={v.district} onChange={set("district")} maxLength={100} />}
            {more && <Field label="State" value={v.state} onChange={set("state")} maxLength={100} />}
            <Field label="PIN code" required inputMode="numeric" value={v.postalCode} onChange={e => setV(x => ({ ...x, postalCode: digits(e.target.value, 6) }))} error={bad("postalCode")} />
          </div>
        </>}
        {step === "business" && <>
          <CardHead title="Route" sub="Optional now. The office confirms the route when approving." />
          <div style={{ padding: 16, display: "grid", gap: 12, maxWidth: 520 }}>
            <SelectField label="Route" value={v.routeId} onChange={set("routeId")} placeholder={routes.isLoading ? "Loading routes…" : routes.isError ? "Could not load routes" : activeRoutes.length ? "Not sure yet" : "No active routes"}
              options={activeRoutes.map(r => ({ value: r.id, label: r.name }))} />
            {routes.isError && <Banner tone="warn">The route list could not be loaded. <Button sm variant="ghost" onClick={() => routes.refetch()}>Retry</Button> You can continue without a route.</Banner>}
            <Field label="GSTIN" value={v.gstin} onChange={set("gstin")} maxLength={15} help="Optional." />
            <div className="muted small">The request is recorded under your name, so the office knows who visited the shop.</div>
          </div>
        </>}
        {step === "location" && <>
          <CardHead title="Shop location" sub="Stand at the shop and press Use current location, tap the map, or drag the pin. You can also add it later." />
          <div style={{ padding: 16 }}>
            <Suspense fallback={<Skeleton h={320} />}><ShopLocationPicker latitude={v.latitude} longitude={v.longitude} addressHint={hint} onChange={(la, lo) => setV(x => ({ ...x, latitude: la, longitude: lo }))} /></Suspense>
            {bad("latitude") && <small className="x-err" role="alert">{bad("latitude")}</small>}
          </div>
        </>}
        {step === "details" && <>
          <CardHead title="Additional details" />
          <div style={{ padding: 16, maxWidth: 640 }}><TextareaField label="Notes for the office" value={v.notes} onChange={set("notes")} maxLength={500} help="Optional: landmarks, timings, anything that helps approve the shop." /></div>
        </>}
        {step === "review" && <>
          <CardHead title="Review and submit" sub="Check everything. Use the section tabs above to change anything." />
          <dl className="x-agency-card-list" style={{ padding: 16 }}>
            {([["Shop", v.shopName], ["Owner", v.ownerName], ["Phone", v.phone], ["Alternate phone", v.altPhone], ["Address", [v.address, v.city, v.district, v.state, v.postalCode].filter(Boolean).join(", ")], ["GSTIN", v.gstin],
              ["Route", activeRoutes.find(r => r.id === v.routeId)?.name ?? (v.routeId ? "Chosen route" : "Not chosen yet")], ["Location", v.latitude && v.longitude ? `${v.latitude}, ${v.longitude}` : "Not set yet"], ["Notes", v.notes]] as [string, string][])
              .filter(([, x]) => !!x).map(([k, x]) => <div key={k}><dt>{k}</dt><dd>{x}</dd></div>)}
          </dl>
          {Object.keys(errs).length > 0 && <div style={{ padding: "0 16px 16px" }}><Banner tone="warn">Some required information is missing: {Object.values(errs).join(" ")}</Banner></div>}
          {!v.latitude && <div style={{ padding: "0 16px 16px" }}><Banner tone="info">No location yet. You can submit and add it later, but a pinned location helps the office and the delivery team.</Banner></div>}
        </>}
      </Card>
      {send.isError && <Banner tone="danger">{errorText(send.error)} Your details are kept. <Button sm variant="ghost" onClick={() => send.mutate()}>Try again</Button></Banner>}
      <div className="x-actions" style={{ position: "sticky", bottom: 0, padding: "12px 0", display: "flex", gap: 8, justifyContent: "space-between" }}>
        <Button variant="secondary" onClick={() => (idx === 0 ? nav("/customer-requests") : setStep(STEPS[idx - 1]!))}>{idx === 0 ? "Cancel" : "Back"}</Button>
        {step === "review" ? <Button icon="check" loading={send.isPending} onClick={submit}>{id ? "Save and send for review" : "Submit for approval"}</Button>
          : <Button onClick={() => { setShown(true); if (!stepOk(step)) return; setStep(STEPS[idx + 1]!); }}>Next</Button>}
      </div>
    </>
  );
}
