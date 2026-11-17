import { lazy, Suspense, useEffect, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";
import { z } from "zod";
import { DEFAULT_TEMPORARY_PASSWORD, Lookup, optionalEmailError, optionalGstinError, PASSWORD_MIN_LENGTH, PASSWORD_MIN_MESSAGE, phoneError, pinError, Role, shopLocationError, UserDetail, UserOut } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { AddressSync, type GeoAddress } from "../../lib/geo.ts";
import { useCan } from "../../lib/permissions.ts";
import { generatePassword, ROLE_LABEL } from "../../lib/format.ts";
import { Banner, Button, Card, errorText, ErrorState, Field, PageHeader, SelectField, Segmented, PageLoader, Skeleton, TextareaField, useToast } from "../../components/ui.tsx";

const ShopLocationPicker = lazy(() => import("../../components/map/ShopLocationPicker.tsx"));   // the map library loads only when a customer form is opened
const ALL_ROUTES = "ALL";                                                                        // a form value only; the API takes routeMode "ALL", never a fake route id

type R = z.infer<typeof Role>;
const ROLE_HINT: Record<R, string> = { ADMIN: "Full control of the agency, including approvals and users.", OFFICE_STAFF: "Manages the catalogue and customers; proposes changes for approval.", SALESMAN: "Works a route from a vehicle.", CUSTOMER: "A shop that buys from the agency." };
const blank = { fullName: "", phone: "", email: "", password: "", shopName: "", ownerName: "", address: "", city: "", postalCode: "", state: "", gstin: "", creditLimit: "", routeId: "", vehicleId: "", latitude: "", longitude: "" };
type F = typeof blank;
/** What the API is told about a salesman's route: ALL, one SPECIFIC route, or (on edit) clear it. */
const routeBody = (v: string, editing: boolean) => v === ALL_ROUTES ? { routeMode: "ALL" } : v ? { routeId: v } : editing ? { clearRoute: true } : { routeId: null };

export function UserFormPage() {
  const { id } = useParams(), editing = !!id, can = useCan(), nav = useNavigate(), qc = useQueryClient(), toast = useToast(), [sp] = useSearchParams();
  const allowed: R[] = [...(can("user:create:staff") ? (["ADMIN", "OFFICE_STAFF", "SALESMAN"] as R[]) : []), ...(can("user:create:customer") ? (["CUSTOMER"] as R[]) : [])];
  const wanted = sp.get("role") as R | null;
  const [role, setRole] = useState<R>(wanted && allowed.includes(wanted) ? wanted : allowed[0] ?? "CUSTOMER");
  const [f, setF] = useState<F>({ ...blank, password: DEFAULT_TEMPORARY_PASSWORD }), [errs, setErrs] = useState<Partial<Record<keyof F, string>>>({});
  const [created, setCreated] = useState<{ name: string; phone: string; password: string; id: string } | null>(null);
  const existing = useQuery({ queryKey: ["user", id], queryFn: () => api(`/users/${id}`, {}, UserDetail), enabled: editing });
  const routes = useQuery({ queryKey: ["routes"], queryFn: () => api("/lookups/routes", {}, z.array(Lookup)) });
  const vehicles = useQuery({ queryKey: ["vehicles"], queryFn: () => api("/lookups/vehicles", {}, z.array(Lookup)) });
  const u = existing.data;
  useEffect(() => { if (u) { setRole(u.role); setF({ ...blank, fullName: u.fullName, phone: u.phone, email: u.email ?? "", shopName: u.customer?.shopName ?? "", ownerName: u.customer?.ownerName ?? "", address: u.customer?.address ?? "", city: u.customer?.city ?? "",
    postalCode: u.customer?.postalCode ?? "", state: u.customer?.state ?? "", gstin: u.customer?.gstin ?? "", creditLimit: u.customer?.creditLimit ?? "", routeId: u.customer?.routeId ?? (u.salesman?.routeMode === "ALL" ? ALL_ROUTES : u.salesman?.routeId) ?? "", vehicleId: u.salesman?.vehicleId ?? "",
    latitude: u.customer?.latitude != null ? String(u.customer.latitude) : "", longitude: u.customer?.longitude != null ? String(u.customer.longitude) : "" }); } }, [u]);
  const set = (k: keyof F) => (e: { target: { value: string } }) => { setF(s => ({ ...s, [k]: e.target.value })); setErrs(s => ({ ...s, [k]: undefined })); };
  const [addrSync] = useState(() => new AddressSync());   // keeps the Address field and the map pin consistent (see lib/geo.ts)
  /** The address for a newly chosen map position replaces the Address text (editable afterwards); city and PIN are only filled when still empty. */
  const applyAddress = (a: GeoAddress) => {
    if (!a.address) return;
    const pin = a.components?.postcode?.replace(/\D/g, "") ?? "";
    setF(s => ({ ...s, address: a.address!, city: s.city.trim() ? s.city : a.components?.town_or_city ?? a.components?.locality ?? s.city, postalCode: s.postalCode.trim() || pin.length !== 6 ? s.postalCode : pin }));
    setErrs(s => ({ ...s, address: undefined }));
  };

  const validate = () => {
    const e: Partial<Record<keyof F, string>> = {};
    if (!f.fullName.trim()) e.fullName = "Enter the full name";
    const ph = phoneError(f.phone); if (ph) e.phone = ph;
    const em = optionalEmailError(f.email); if (em) e.email = em;
    if (!editing && f.password.length < PASSWORD_MIN_LENGTH) e.password = PASSWORD_MIN_MESSAGE;
    if (role === "CUSTOMER") { for (const [k, m] of [["shopName", "Enter the shop name"], ["ownerName", "Enter the owner's name"], ["address", "Enter the address"], ["city", "Enter the city"], ["postalCode", "Enter the PIN code"]] as const) if (!f[k].trim()) e[k] = m;
      if (!e.postalCode) { const pe = pinError(f.postalCode); if (pe) e.postalCode = pe; }
      const ge = optionalGstinError(f.gstin); if (ge) e.gstin = ge;
      if (f.creditLimit && !/^\d+(\.\d{1,2})?$/.test(f.creditLimit)) e.creditLimit = "Enter an amount such as 25000";
      const loc = shopLocationError(f.latitude, f.longitude); if (loc) e[loc.startsWith("Longitude") ? "longitude" : "latitude"] = loc; }
    setErrs(e); return Object.keys(e).length === 0;
  };
  const save = useMutation({
    mutationFn: async () => {
      if (editing) {
        const body: Record<string, unknown> = { fullName: f.fullName.trim(), phone: f.phone.trim(), ...(f.email ? { email: f.email } : { clearEmail: true }) };
        if (role === "CUSTOMER") Object.assign(body, { shopName: f.shopName.trim(), ownerName: f.ownerName.trim(), address: f.address.trim(), city: f.city.trim(), postalCode: f.postalCode.trim(), ...(f.state.trim() ? { state: f.state.trim() } : {}), ...(f.gstin ? { gstin: f.gstin.trim().toUpperCase() } : {}), creditLimit: f.creditLimit || "0", ...(f.routeId ? { routeId: f.routeId } : { clearRoute: true }),
          ...(f.latitude ? { latitude: Number(f.latitude), longitude: Number(f.longitude) } : u?.customer?.latitude != null ? { clearLocation: true } : {}) });
        if (role === "SALESMAN") Object.assign(body, routeBody(f.routeId, true), f.vehicleId ? { vehicleId: f.vehicleId } : { clearVehicle: true });
        await api(`/users/${id}`, { method: "PATCH", body: JSON.stringify(body) }, UserDetail); return null;
      }
      const body = { role, fullName: f.fullName.trim(), phone: f.phone.trim(), email: f.email || null, password: f.password,
        ...(role === "CUSTOMER" ? { shopName: f.shopName.trim(), ownerName: f.ownerName.trim(), address: f.address.trim(), city: f.city.trim(), postalCode: f.postalCode.trim(), state: f.state.trim() || undefined, gstin: f.gstin.trim().toUpperCase() || null, creditLimit: f.creditLimit || "0", routeId: f.routeId || null,
          ...(f.latitude ? { latitude: Number(f.latitude), longitude: Number(f.longitude) } : {}) } : {}),
        ...(role === "SALESMAN" ? { ...routeBody(f.routeId, false), vehicleId: f.vehicleId || null } : {}) };
      return api("/users", { method: "POST", body: JSON.stringify(body) }, UserOut);
    },
    onSuccess: (out) => { for (const k of ["users", "user", "dashboard"]) qc.invalidateQueries({ queryKey: [k] });
      if (editing) { toast.success("Changes saved."); nav(`/users/${id}`); } else setCreated({ name: f.fullName, phone: f.phone, password: f.password, id: out!.id }); },
    onError: e => toast.error(errorText(e)),
  });

  if (!editing && allowed.length === 0) return <Card><ErrorState error={new Error("You do not have permission to create users.")} /></Card>;
  if (editing && existing.isError) return <Card><ErrorState error={existing.error} onRetry={() => existing.refetch()} /></Card>;
  if (editing && !u) return <PageLoader label="Loading user" />;

  if (created) return (
    <div style={{ maxWidth: 640 }}>
      <PageHeader title="Account created" subtitle={`${created.name} can now sign in.`} />
      <Card><div className="x-card-pad" style={{ display: "grid", gap: 16 }}>
        <Banner tone="success"><b>Share these sign-in details securely.</b> The password is shown only now and is never stored in readable form. They must change it the first time they sign in.</Banner>
        <dl className="x-dl"><dt>Sign in with</dt><dd>{created.phone}</dd><dt>Temporary password</dt><dd><code style={{ fontSize: 17, letterSpacing: ".04em" }}>{created.password}</code> <Button sm variant="secondary" icon="copy" onClick={() => navigator.clipboard?.writeText(created.password).then(() => toast.success("Copied."))}>Copy</Button></dd></dl>
        <div className="x-actions"><Button variant="secondary" onClick={() => { setCreated(null); setF({ ...blank, password: DEFAULT_TEMPORARY_PASSWORD }); }}>Create another</Button><Button onClick={() => nav(`/users/${created.id}`)}>View account</Button></div>
      </div></Card>
    </div>
  );
  const rLook = (routes.data ?? []).map(r => ({ value: r.id, label: r.name })), salesmanRoutes = [{ value: ALL_ROUTES, label: "All Routes (every active route, including new ones)" }, ...rLook], vLook = (vehicles.data ?? []).map(v => ({ value: v.id, label: `${v.name}${v.detail ? ` · ${v.detail}` : ""}` }));
  return (
    <>
      <PageHeader crumbs={[{ to: "/users", label: "Users" }, { label: editing ? u!.fullName : "Create user" }]} title={editing ? `Edit ${u!.fullName}` : "Create user"} subtitle={editing ? `${ROLE_LABEL[role]}. A role cannot be changed once the account exists.` : undefined} />
      <Card>
        <form onSubmit={e => { e.preventDefault(); if (validate()) save.mutate(); }} noValidate>
          {!editing && <section className="x-form-section"><h3>Role</h3><div className="sub">{ROLE_HINT[role]}</div><Segmented value={role} onChange={r => { setRole(r); setErrs({}); }} options={allowed.map(r => ({ value: r, label: ROLE_LABEL[r] }))} /></section>}
          <section className="x-form-section"><h3>{role === "CUSTOMER" ? "Contact person" : "Account"}</h3><div className="sub">The phone number is what they sign in with.</div>
            <div className="x-form-grid"><Field label="Full name" required value={f.fullName} onChange={set("fullName")} error={errs.fullName} autoFocus /><Field label="Phone number" required inputMode="numeric" help="10 digits. This is the sign-in." autoComplete="tel-national" value={f.phone} onChange={set("phone")} error={errs.phone} />
              <Field label="Email" type="email" help="Optional." value={f.email} onChange={set("email")} error={errs.email} />
              {!editing && <Field label="Temporary password" required value={f.password} onChange={set("password")} error={errs.password} help={f.password === DEFAULT_TEMPORARY_PASSWORD ? "The standard temporary password. They must change it at first sign-in." : "They must change it at first sign-in."} />}
            </div>
            {!editing && <div style={{ marginTop: 12 }}><Button type="button" variant="ghost" sm icon="refresh" onClick={() => setF(s => ({ ...s, password: DEFAULT_TEMPORARY_PASSWORD }))}>Use standard password</Button> <Button type="button" variant="ghost" sm icon="refresh" onClick={() => setF(s => ({ ...s, password: generatePassword() }))}>Generate a random one</Button></div>}</section>
          {role === "CUSTOMER" && <section className="x-form-section"><h3>Shop</h3><div className="sub">Where the agency delivers.</div>
            <div className="x-form-grid"><Field label="Shop name" required value={f.shopName} onChange={set("shopName")} error={errs.shopName} /><Field label="Owner name" required value={f.ownerName} onChange={set("ownerName")} error={errs.ownerName} />
              <div className="full"><TextareaField label="Address" value={f.address} onChange={e => { addrSync.userEdited(); set("address")(e); }} error={errs.address} help="Filled from the map when you pick a location; you can edit it." /></div>
              <Field label="City" required value={f.city} onChange={set("city")} error={errs.city} /><Field label="PIN code" required value={f.postalCode} onChange={set("postalCode")} error={errs.postalCode} /><Field label="State" value={f.state} onChange={set("state")} help="Optional. Used for the place of supply on invoices." />
              <Field label="GSTIN" help="Optional. Leave empty if not supplied." value={f.gstin} onChange={e => set("gstin")({ target: { value: e.target.value.toUpperCase() } })} error={errs.gstin} />
              <Field label="Credit limit" prefix="₹" inputMode="decimal" help="Optional. Leave empty for no credit." value={f.creditLimit} onChange={set("creditLimit")} error={errs.creditLimit} />
              <SelectField label="Route" placeholder="No route yet" options={rLook} value={f.routeId} onChange={set("routeId")} /></div></section>}
          {role === "CUSTOMER" && <section className="x-form-section"><h3>Shop location <span className="muted" style={{ fontWeight: 400, fontSize: 13 }}>(optional)</span></h3><div className="sub">Mark the shop on the map so deliveries and routes can use it later. Click Use current location (your device location is only requested when you click it), click the map, or drag the pin; the address above is filled in for you.</div>
            <Suspense fallback={<Skeleton h={320} />}><ShopLocationPicker latitude={f.latitude} longitude={f.longitude} sync={addrSync} onAddress={applyAddress} addressHint={[f.address, f.city, f.postalCode].filter(Boolean).join(", ")} onChange={(latitude, longitude) => { setF(s => ({ ...s, latitude, longitude })); setErrs(s => ({ ...s, latitude: undefined, longitude: undefined })); }} /></Suspense>
            {(errs.latitude || errs.longitude) && <small className="x-err">{errs.latitude ?? errs.longitude}</small>}</section>}
          {role === "SALESMAN" && <section className="x-form-section"><h3>Assignments</h3><div className="sub">Optional now; you can change them any time. A vehicle can have one salesman at a time.</div>
            <div className="x-form-grid"><SelectField label="Route" placeholder="No route yet" options={salesmanRoutes} value={f.routeId} onChange={set("routeId")} help={f.routeId === ALL_ROUTES ? "Can work every active route, including routes added later." : f.routeId ? "Limited to this route only." : "Nothing assigned: this salesman cannot work any route yet."} /><SelectField label="Vehicle" placeholder="No vehicle yet" options={vLook} value={f.vehicleId} onChange={set("vehicleId")} /></div></section>}
          {role === "ADMIN" && !editing && <section className="x-form-section"><Banner tone="warn">An administrator can approve products and prices, create and deactivate users and change the agency profile. Create one only for someone you fully trust.</Banner></section>}
          <div className="x-form-foot"><Link to={editing ? `/users/${id}` : "/users"} className="x-btn secondary">Cancel</Link><Button type="submit" loading={save.isPending}>{editing ? "Save changes" : `Create ${ROLE_LABEL[role].toLowerCase()}`}</Button></div>
        </form>
      </Card>
    </>
  );
}
