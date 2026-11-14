import { useEffect, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";
import { z } from "zod";
import { Lookup, Role, UserDetail, UserOut } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { generatePassword, ROLE_LABEL } from "../../lib/format.ts";
import { Banner, Button, Card, errorText, ErrorState, Field, PageHeader, SelectField, Segmented, Skeleton, TextareaField, useToast } from "../../components/ui.tsx";

type R = z.infer<typeof Role>;
const ROLE_HINT: Record<R, string> = { ADMIN: "Full control of the agency, including approvals and users.", OFFICE_STAFF: "Manages the catalogue and customers; proposes changes for approval.", SALESMAN: "Works a route from a vehicle.", CUSTOMER: "A shop that buys from the agency." };
const blank = { fullName: "", phone: "", email: "", password: "", shopName: "", ownerName: "", address: "", city: "", postalCode: "", gstin: "", creditLimit: "", routeId: "", vehicleId: "" };
type F = typeof blank;

export function UserFormPage() {
  const { id } = useParams(), editing = !!id, can = useCan(), nav = useNavigate(), qc = useQueryClient(), toast = useToast(), [sp] = useSearchParams();
  const allowed: R[] = [...(can("user:create:staff") ? (["ADMIN", "OFFICE_STAFF", "SALESMAN"] as R[]) : []), ...(can("user:create:customer") ? (["CUSTOMER"] as R[]) : [])];
  const wanted = sp.get("role") as R | null;
  const [role, setRole] = useState<R>(wanted && allowed.includes(wanted) ? wanted : allowed[0] ?? "CUSTOMER");
  const [f, setF] = useState<F>({ ...blank, password: generatePassword() }), [errs, setErrs] = useState<Partial<Record<keyof F, string>>>({});
  const [created, setCreated] = useState<{ name: string; phone: string; password: string; id: string } | null>(null);
  const existing = useQuery({ queryKey: ["user", id], queryFn: () => api(`/users/${id}`, {}, UserDetail), enabled: editing });
  const routes = useQuery({ queryKey: ["routes"], queryFn: () => api("/lookups/routes", {}, z.array(Lookup)) });
  const vehicles = useQuery({ queryKey: ["vehicles"], queryFn: () => api("/lookups/vehicles", {}, z.array(Lookup)) });
  const u = existing.data;
  useEffect(() => { if (u) { setRole(u.role); setF({ ...blank, fullName: u.fullName, phone: u.phone, email: u.email ?? "", shopName: u.customer?.shopName ?? "", ownerName: u.customer?.ownerName ?? "", address: u.customer?.address ?? "", city: u.customer?.city ?? "",
    postalCode: u.customer?.postalCode ?? "", gstin: u.customer?.gstin ?? "", creditLimit: u.customer?.creditLimit ?? "", routeId: u.customer?.routeId ?? u.salesman?.routeId ?? "", vehicleId: u.salesman?.vehicleId ?? "" }); } }, [u]);
  const set = (k: keyof F) => (e: { target: { value: string } }) => { setF(s => ({ ...s, [k]: e.target.value })); setErrs(s => ({ ...s, [k]: undefined })); };

  const validate = () => {
    const e: Partial<Record<keyof F, string>> = {};
    if (!f.fullName.trim()) e.fullName = "Enter the full name";
    if (!/^[0-9+]{8,20}$/.test(f.phone)) e.phone = "Digits only (and +), 8 to 20 characters. This is the sign-in.";
    if (f.email && !z.string().email().safeParse(f.email).success) e.email = "Enter a valid email";
    if (!editing && f.password.length < 10) e.password = "Use at least 10 characters";
    if (role === "CUSTOMER") { for (const [k, m] of [["shopName", "Enter the shop name"], ["ownerName", "Enter the owner's name"], ["address", "Enter the address"], ["city", "Enter the city"], ["postalCode", "Enter the PIN code"]] as const) if (!f[k].trim()) e[k] = m;
      if (f.gstin && !/^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(f.gstin)) e.gstin = "A GSTIN has 15 characters in the standard format";
      if (f.creditLimit && !/^\d+(\.\d{1,2})?$/.test(f.creditLimit)) e.creditLimit = "Enter an amount such as 25000"; }
    setErrs(e); return Object.keys(e).length === 0;
  };
  const save = useMutation({
    mutationFn: async () => {
      if (editing) {
        const body: Record<string, unknown> = { fullName: f.fullName.trim(), phone: f.phone, ...(f.email ? { email: f.email } : { clearEmail: true }) };
        if (role === "CUSTOMER") Object.assign(body, { shopName: f.shopName, ownerName: f.ownerName, address: f.address, city: f.city, postalCode: f.postalCode, ...(f.gstin ? { gstin: f.gstin } : {}), creditLimit: f.creditLimit || "0", ...(f.routeId ? { routeId: f.routeId } : { clearRoute: true }) });
        if (role === "SALESMAN") Object.assign(body, f.routeId ? { routeId: f.routeId } : { clearRoute: true }, f.vehicleId ? { vehicleId: f.vehicleId } : { clearVehicle: true });
        await api(`/users/${id}`, { method: "PATCH", body: JSON.stringify(body) }, UserDetail); return null;
      }
      const body = { role, fullName: f.fullName.trim(), phone: f.phone, email: f.email || null, password: f.password,
        ...(role === "CUSTOMER" ? { shopName: f.shopName, ownerName: f.ownerName, address: f.address, city: f.city, postalCode: f.postalCode, gstin: f.gstin || null, creditLimit: f.creditLimit || "0", routeId: f.routeId || null } : {}),
        ...(role === "SALESMAN" ? { routeId: f.routeId || null, vehicleId: f.vehicleId || null } : {}) };
      return api("/users", { method: "POST", body: JSON.stringify(body) }, UserOut);
    },
    onSuccess: (out) => { for (const k of ["users", "user", "dashboard"]) qc.invalidateQueries({ queryKey: [k] });
      if (editing) { toast.success("Changes saved."); nav(`/users/${id}`); } else setCreated({ name: f.fullName, phone: f.phone, password: f.password, id: out!.id }); },
    onError: e => toast.error(errorText(e)),
  });

  if (!editing && allowed.length === 0) return <Card><ErrorState error={new Error("You do not have permission to create users.")} /></Card>;
  if (editing && existing.isError) return <Card><ErrorState error={existing.error} onRetry={() => existing.refetch()} /></Card>;
  if (editing && !u) return <Card><div className="x-card-pad"><Skeleton h={24} w={220} /><div style={{ height: 14 }} /><Skeleton h={200} /></div></Card>;

  if (created) return (
    <div style={{ maxWidth: 640 }}>
      <PageHeader title="Account created" subtitle={`${created.name} can now sign in.`} />
      <Card><div className="x-card-pad" style={{ display: "grid", gap: 16 }}>
        <Banner tone="success"><b>Share these sign-in details securely.</b> The password is shown only now and is never stored in readable form. They must change it the first time they sign in.</Banner>
        <dl className="x-dl"><dt>Sign in with</dt><dd>{created.phone}</dd><dt>Temporary password</dt><dd><code style={{ fontSize: 17, letterSpacing: ".04em" }}>{created.password}</code> <Button sm variant="secondary" icon="copy" onClick={() => navigator.clipboard?.writeText(created.password).then(() => toast.success("Copied."))}>Copy</Button></dd></dl>
        <div className="x-actions"><Button variant="secondary" onClick={() => { setCreated(null); setF({ ...blank, password: generatePassword() }); }}>Create another</Button><Button onClick={() => nav(`/users/${created.id}`)}>View account</Button></div>
      </div></Card>
    </div>
  );
  const rLook = (routes.data ?? []).map(r => ({ value: r.id, label: r.name })), vLook = (vehicles.data ?? []).map(v => ({ value: v.id, label: `${v.name}${v.detail ? ` · ${v.detail}` : ""}` }));
  return (
    <>
      <PageHeader crumbs={[{ to: "/users", label: "Users" }, { label: editing ? u!.fullName : "Create user" }]} title={editing ? `Edit ${u!.fullName}` : "Create user"} subtitle={editing ? `${ROLE_LABEL[role]}. A role cannot be changed once the account exists.` : undefined} />
      <Card>
        <form onSubmit={e => { e.preventDefault(); if (validate()) save.mutate(); }} noValidate>
          {!editing && <section className="x-form-section"><h3>Role</h3><div className="sub">{ROLE_HINT[role]}</div><Segmented value={role} onChange={r => { setRole(r); setErrs({}); }} options={allowed.map(r => ({ value: r, label: ROLE_LABEL[r] }))} /></section>}
          <section className="x-form-section"><h3>{role === "CUSTOMER" ? "Contact person" : "Account"}</h3><div className="sub">The phone number is what they sign in with.</div>
            <div className="x-form-grid"><Field label="Full name" required value={f.fullName} onChange={set("fullName")} error={errs.fullName} autoFocus /><Field label="Phone number" required inputMode="tel" value={f.phone} onChange={set("phone")} error={errs.phone} />
              <Field label="Email" type="email" help="Optional." value={f.email} onChange={set("email")} error={errs.email} />
              {!editing && <Field label="Temporary password" required value={f.password} onChange={set("password")} error={errs.password} help="They must change it at first sign-in. A strong one is generated; you can type your own." />}
            </div>
            {!editing && <div style={{ marginTop: 12 }}><Button type="button" variant="ghost" sm icon="refresh" onClick={() => setF(s => ({ ...s, password: generatePassword() }))}>Generate another password</Button></div>}</section>
          {role === "CUSTOMER" && <section className="x-form-section"><h3>Shop</h3><div className="sub">Where the agency delivers.</div>
            <div className="x-form-grid"><Field label="Shop name" required value={f.shopName} onChange={set("shopName")} error={errs.shopName} /><Field label="Owner name" required value={f.ownerName} onChange={set("ownerName")} error={errs.ownerName} />
              <div className="full"><TextareaField label="Address" value={f.address} onChange={set("address")} error={errs.address} /></div>
              <Field label="City" required value={f.city} onChange={set("city")} error={errs.city} /><Field label="PIN code" required value={f.postalCode} onChange={set("postalCode")} error={errs.postalCode} />
              <Field label="GSTIN" help="Optional. Leave empty if not supplied." value={f.gstin} onChange={e => set("gstin")({ target: { value: e.target.value.toUpperCase() } })} error={errs.gstin} />
              <Field label="Credit limit" prefix="₹" inputMode="decimal" help="Optional. Leave empty for no credit." value={f.creditLimit} onChange={set("creditLimit")} error={errs.creditLimit} />
              <SelectField label="Route" placeholder="No route yet" options={rLook} value={f.routeId} onChange={set("routeId")} /></div></section>}
          {role === "SALESMAN" && <section className="x-form-section"><h3>Assignments</h3><div className="sub">Optional now; you can change them any time. A vehicle can have one salesman at a time.</div>
            <div className="x-form-grid"><SelectField label="Route" placeholder="No route yet" options={rLook} value={f.routeId} onChange={set("routeId")} /><SelectField label="Vehicle" placeholder="No vehicle yet" options={vLook} value={f.vehicleId} onChange={set("vehicleId")} /></div></section>}
          {role === "ADMIN" && !editing && <section className="x-form-section"><Banner tone="warn">An administrator can approve products and prices, create and deactivate users and change the agency profile. Create one only for someone you fully trust.</Banner></section>}
          <div className="x-form-foot"><Link to={editing ? `/users/${id}` : "/users"} className="x-btn secondary">Cancel</Link><Button type="submit" loading={save.isPending}>{editing ? "Save changes" : `Create ${ROLE_LABEL[role].toLowerCase()}`}</Button></div>
        </form>
      </Card>
    </>
  );
}
