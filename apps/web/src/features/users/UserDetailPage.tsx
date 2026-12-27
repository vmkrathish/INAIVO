import { lazy, Suspense, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useParams } from "react-router-dom";
import { z } from "zod";
import { DEFAULT_TEMPORARY_PASSWORD, DiscountPolicy, PASSWORD_MIN_LENGTH, UserDetail, discountError } from "@inaivo/contracts";
import { api, apiVoid, ApiError } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime, generatePassword, money, ROLE_LABEL } from "../../lib/format.ts";
import { InfoGroup } from "../catalogue/product-kit.tsx";
import { PhoneValue } from "../customers/CustomerProfile.tsx";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, errorText, ErrorState, Field, Avatar, LinkButton, Modal, PageHeader, PageLoader, SelectField, Skeleton, StatusBadge, useToast } from "../../components/ui.tsx";

const ShopLocationMap = lazy(() => import("../../components/map/ShopLocationMap.tsx"));

/** The shop's customer ID (CUS-…). The user record does not carry it, so it is looked up among shops of that name and confirmed by its sign-in account. */
async function customerCodeOf(userId: string, shopName: string): Promise<string | null> {
  const { items } = await api(`/customers?${new URLSearchParams({ search: shopName, limit: "50" })}`, {}, z.object({ items: z.array(z.object({ id: z.string(), shopName: z.string() })) }));
  for (const hit of items.filter(h => h.shopName === shopName)) {
    const c = await api(`/customers/${hit.id}`, {}, z.object({ userId: z.string(), customerCode: z.string() }));
    if (c.userId === userId) return c.customerCode;
  }
  return null;
}

export function UserDetailPage() {
  const { id } = useParams(), me = useAuth(s => s.user)!, can = useCan(), qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["user", id], queryFn: () => api(`/users/${id}`, {}, UserDetail), retry: false });
  const shopName = q.data?.role === "CUSTOMER" ? q.data.customer?.shopName : undefined;
  const code = useQuery({ queryKey: ["user", id, "customer-code", shopName], queryFn: () => customerCodeOf(id!, shopName!), enabled: !!shopName, retry: false });
  const [modal, setModal] = useState<null | "deactivate" | "reset">(null), [pw, setPw] = useState(""), [shown, setShown] = useState<string | null>(null);
  const done = () => { qc.invalidateQueries({ queryKey: ["user", id] }); qc.invalidateQueries({ queryKey: ["users"] }); qc.invalidateQueries({ queryKey: ["dashboard"] }); setModal(null); };
  const status = useMutation({ mutationFn: (s: string) => api(`/users/${id}`, { method: "PATCH", body: JSON.stringify({ status: s }) }, UserDetail), onSuccess: (_d, s) => { done(); toast.success(s === "ACTIVE" ? "Account activated." : "Account deactivated and signed out everywhere."); }, onError: e => { setModal(null); toast.error(errorText(e)); } });
  const reset = useMutation({ mutationFn: () => apiVoid(`/users/${id}/reset-password`, { method: "POST", body: JSON.stringify({ newPassword: pw }) }), onSuccess: () => { setShown(pw); done(); toast.success("Password reset. The person must change it at next sign-in."); }, onError: e => toast.error(errorText(e)) });
  if (q.isLoading) return <PageLoader label="Loading user" />;
  if (q.isError) return <Card><ErrorState error={q.error instanceof ApiError && q.error.status === 404 ? new Error("This user was not found.") : q.error} onRetry={() => q.refetch()} /></Card>;
  const u = q.data!, self = u.id === me.id;
  const canEdit = can("user:update") || (u.role === "CUSTOMER" && can("user:update:customer"));
  return (
    <>
      <PageHeader crumbs={[{ to: "/users", label: "Users" }, { label: u.fullName }]} title="User details" />
      <div className="p-hero u-hero" data-testid="user-header">
        <Avatar fileId={u.avatarFileId} name={u.shopName ?? u.fullName} size={72} />
        <div className="p-hero-body">
          <div className="u-badges"><span className={`x-role x-role--${u.role.toLowerCase()}`} data-testid="user-role">{ROLE_LABEL[u.role]}</span><StatusBadge status={u.status} />{self && <Badge tone="info">This is you</Badge>}</div>
          <h1>{u.shopName ?? u.fullName}</h1>
          {u.shopName && <div className="code">{u.fullName}</div>}
          <div className="p-actions" data-testid="user-actions">
            <LinkButton to="/users" variant="secondary">Back to Users</LinkButton>
            {canEdit && <LinkButton to={`/users/${u.id}/edit`} icon="edit">Edit</LinkButton>}
            {can("user:reset-password") && !self && <Button variant="secondary" icon="key" onClick={() => { setPw(DEFAULT_TEMPORARY_PASSWORD); setShown(null); setModal("reset"); }}>Reset password</Button>}
            {canEdit && !self && (u.status === "ACTIVE" ? <Button variant="danger-outline" onClick={() => setModal("deactivate")}>Deactivate</Button> : <Button variant="secondary" loading={status.isPending} onClick={() => status.mutate("ACTIVE")}>Activate</Button>)}
          </div>
        </div>
      </div>
      {u.status !== "ACTIVE" && <div className="p-warnstrip" role="status" data-testid="inactive-banner">This account is {u.status.toLowerCase()}. The person cannot sign in.</div>}
      <div className="p-info">
        <InfoGroup tone="blue" icon="user" title="Account information" testId="account-info" rows={[
          u.role === "CUSTOMER" ? ["Customer ID", code.isLoading ? <span className="muted">Loading…</span> : code.data ? <code className="small">{code.data}</code> : <span className="muted">Not available</span>] : ["User ID", <code className="small">{u.id}</code>], ["Full name", u.fullName], ["Phone (sign-in)", <PhoneValue phone={u.phone} />], ["Email", u.email ?? <span className="muted">Not provided</span>],
          ["Role", ROLE_LABEL[u.role]], ["Created", formatDate(u.createdAt)], ["Last sign-in", u.lastLoginAt ? formatDateTime(u.lastLoginAt) : "Never"],
          ["Password", u.mustChangePassword ? <Badge tone="warn">Temporary: must be changed at next sign-in</Badge> : u.passwordChangedAt ? `Changed ${formatDate(u.passwordChangedAt)}` : "Set"],
        ]} />
        {u.customer && <InfoGroup tone="purple" icon="store" title="Shop information" testId="shop-info" rows={[
          ["Shop name", u.customer.shopName], ["Owner", u.customer.ownerName?.trim() || <span className="muted">Not provided</span>], ["GSTIN", u.customer.gstin?.trim() || <span className="muted">Not provided</span>],
          ["Address", [u.customer.address, [u.customer.city, u.customer.postalCode].filter(Boolean).join(" ")].filter(Boolean).join(", ") || <span className="muted">Not provided</span>],
          ["Route", u.customer.routeName ?? <span className="muted">Not assigned</span>], ["Credit limit", money(u.customer.creditLimit)],
        ]} />}
        {u.salesman && <InfoGroup tone="green" icon="truck" title="Assignments" testId="assignments" rows={[
          ["Route access", u.salesman.routeMode === "ALL" ? <><Badge tone="info">All Routes</Badge> <span className="muted small">every active route{u.salesman.activeRouteCount != null ? ` (${u.salesman.activeRouteCount} now)` : ""}, including routes added later</span></> : u.salesman.routeName ? <><Badge>Specific route</Badge> {u.salesman.routeName} <span className="muted small">only</span></> : <span className="muted">No route assigned</span>],
          ["Vehicle", u.salesman.vehicleRegistration ? `${u.salesman.vehicleRegistration} · ${u.salesman.vehicleName}` : <span className="muted">No vehicle assigned</span>],
        ]} />}
        {u.customer && (me.role === "ADMIN" || me.role === "OFFICE_STAFF") && <DiscountPolicyCard userId={u.id} />}
        {u.customer && <Card><CardHead title="Shop location" sub={u.customer.latitude != null ? "Saved map pin" : undefined} action={canEdit ? <LinkButton to={`/users/${u.id}/edit`} variant="secondary" sm icon="edit">{u.customer.latitude != null ? "Change" : "Add"}</LinkButton> : undefined} /><div className="x-card-pad">
          {u.customer.latitude != null && u.customer.longitude != null ? <div style={{ display: "grid", gap: 10 }}><Suspense fallback={<Skeleton h={260} />}><ShopLocationMap latitude={u.customer.latitude} longitude={u.customer.longitude} label={u.customer.shopName} /></Suspense>
            <div className="small"><span className="muted">Latitude, longitude:</span> <code>{u.customer.latitude.toFixed(6)}, {u.customer.longitude.toFixed(6)}</code> · <a href={`https://www.openstreetmap.org/?mlat=${u.customer.latitude}&mlon=${u.customer.longitude}#map=17/${u.customer.latitude}/${u.customer.longitude}`} target="_blank" rel="noopener noreferrer">Open in OpenStreetMap</a></div></div>
            : <div className="muted">No location saved for this shop yet.</div>}</div></Card>}
        {can("user:create:staff") && <AccountHistoryCard userId={u.id} />}
      </div>
      {shown && <Card className=""><div className="x-card-pad"><Banner tone="success">Share this temporary password with {u.fullName} securely. It is shown once and they must change it when they sign in.</Banner><div style={{ display: "flex", gap: 10, alignItems: "center" }}><code style={{ fontSize: 18, letterSpacing: ".04em", background: "var(--surface-2)", padding: "8px 14px", borderRadius: 8 }}>{shown}</code><Button sm variant="secondary" icon="copy" onClick={() => navigator.clipboard?.writeText(shown).then(() => toast.success("Copied."))}>Copy</Button></div></div></Card>}
      {modal === "deactivate" && <ConfirmDialog title={`Deactivate ${u.fullName}?`} confirmLabel="Deactivate" danger busy={status.isPending} onClose={() => setModal(null)} onConfirm={() => status.mutate("INACTIVE")}><span>They will be signed out of every device immediately and will not be able to sign in again until you activate the account. Nothing is deleted.</span></ConfirmDialog>}
      {modal === "reset" && <Modal title={`Reset password for ${u.fullName}`} onClose={() => setModal(null)} footer={<><Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button><Button loading={reset.isPending} disabled={pw.length < PASSWORD_MIN_LENGTH} onClick={() => reset.mutate()}>Reset password</Button></>}>
        <div style={{ display: "grid", gap: 14 }}><p style={{ margin: 0 }}>This signs them out everywhere and sets a temporary password they must change at next sign-in.</p>
          <Field label="Temporary password" value={pw} onChange={e => setPw(e.target.value)} help={`The standard temporary password is filled in. Or type another of at least ${PASSWORD_MIN_LENGTH} characters.`} />
          <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}><Button variant="secondary" sm icon="refresh" onClick={() => setPw(DEFAULT_TEMPORARY_PASSWORD)}>Use standard password</Button><Button variant="secondary" sm icon="refresh" onClick={() => setPw(generatePassword())}>Generate a random one</Button></div></div></Modal>}
    </>
  );
}


/** A shop's standing discount (admin / office staff). It is copied onto each new invoice draft for the shop; the invoice's own discount always wins and can be changed per bill. */
export function DiscountPolicyCard({ userId }: { userId: string }) {
  const qc = useQueryClient(), toast = useToast();
  const q = useQuery({ queryKey: ["discount-policy", userId], queryFn: () => api(`/customers/${userId}/discount-policy`, {}, DiscountPolicy), staleTime: 0 });
  const [type, setType] = useState<"NONE" | "FIXED" | "PERCENT" | null>(null), [value, setValue] = useState<string | null>(null);
  const t = type ?? q.data?.type ?? "NONE", v = value ?? (q.data?.value ?? "");
  const err = discountError(t, v);
  const save = useMutation({
    mutationFn: () => api(`/customers/${userId}/discount-policy`, { method: "PUT", body: JSON.stringify({ type: t, value: t === "NONE" ? "0" : v.trim() }) }, DiscountPolicy),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["discount-policy", userId] }); setType(null); setValue(null); toast.success("The shop's discount policy was saved."); },
    onError: e => toast.error(errorText(e)),
  });
  if (q.isLoading) return null;
  if (q.isError) return <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card>;
  const dirty = type !== null || value !== null;
  return (
    <Card data-testid="discount-policy">
      <CardHead title="Discount policy" sub="A standing discount for this shop. It is copied onto each new invoice; you can still change or remove it on any bill, and a discount set on a bill is never overridden." />
      <div className="x-card-pad x-form-grid">
        <SelectField label="Discount type" value={t} onChange={e => setType(e.target.value as "NONE" | "FIXED" | "PERCENT")} options={[{ value: "NONE", label: "No standing discount" }, { value: "FIXED", label: "Fixed amount (₹)" }, { value: "PERCENT", label: "Percentage (%)" }]} />
        {t !== "NONE" && <Field label={t === "PERCENT" ? "Percentage off (%)" : "Amount off (₹)"} inputMode="decimal" value={v} error={err ?? undefined} onChange={e => setValue(e.target.value.replace(/[^\d.]/g, ""))} />}
        <div className="full"><Button loading={save.isPending} disabled={!dirty || !!err} onClick={() => save.mutate()}>Save discount policy</Button></div>
      </div>
    </Card>
  );
}

const HistoryItem = z.object({ id: z.string(), action: z.string(), label: z.string(), createdAt: z.string(), actorName: z.string(), fields: z.array(z.string()) });
const FIELD_LABEL: Record<string, string> = { fullName: "name", full_name: "name", shopName: "shop name", shop_name: "shop name", ownerName: "owner", owner_name: "owner", postalCode: "PIN code", postal_code: "PIN code",
  routeId: "route", route_id: "route", routeMode: "route access", route_mode: "route access", assignmentMode: "route access", mustChangePassword: "password change required" };

/** Administrator only: who did what to this account. The server returns kinds, times, people and field NAMES, never the values. */
function AccountHistoryCard({ userId }: { userId: string }) {
  const q = useQuery({ queryKey: ["users", "history", userId], queryFn: () => api(`/users/${userId}/history`, {}, z.object({ items: z.array(HistoryItem) })), staleTime: 15_000 });
  return (
    <Card>
      <div data-testid="account-history">
      <CardHead title="Account history" sub="Who changed this account, and when" />
      <div className="x-card-pad">
        {q.isLoading ? <Skeleton h={60} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} />
          : (q.data?.items ?? []).length === 0 ? <div className="muted">No recorded changes yet.</div>
          : <ul style={{ listStyle: "none", margin: 0, padding: 0, display: "grid", gap: 8 }}>
            {q.data!.items.map(i => <li key={i.id}><b>{i.label}</b>{i.fields.length > 0 && <span className="muted"> ({i.fields.map(f => FIELD_LABEL[f] ?? f).join(", ")})</span>}
              <div className="muted small">{i.actorName} · {formatDateTime(i.createdAt)}</div></li>)}
          </ul>}
      </div>
      </div>
    </Card>
  );
}
