import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { UserPage } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime, initials, ROLE_LABEL } from "../../lib/format.ts";
import { Badge, Card, EmptyState, ErrorState, LinkButton, PageHeader, Pager, SearchBox, Segmented, SelectField, SignedImage, SkeletonRows, StatusBadge } from "../../components/ui.tsx";

const TITLES: Record<string, [string, string]> = { OFFICE_STAFF: ["Office staff", "People who manage the catalogue, customers and approvals' proposals."], SALESMAN: ["Salesmen", "Field salesmen with their routes and vehicles."], CUSTOMER: ["Customers", "The shops you supply."] };
const LIMIT = 25;

export function UsersPage({ role }: { role?: "OFFICE_STAFF" | "SALESMAN" | "CUSTOMER" }) {
  const can = useCan();
  const [filter, setFilter] = useState<string>(role ?? ""), [search, setSearch] = useState(""), [debounced, setDebounced] = useState(""), [status, setStatus] = useState(""), [offset, setOffset] = useState(0);
  useEffect(() => { setFilter(role ?? ""); setOffset(0); }, [role]);
  useEffect(() => { const t = setTimeout(() => { setDebounced(search); setOffset(0); }, 250); return () => clearTimeout(t); }, [search]);
  const active = role ?? filter;
  const q = useQuery({ queryKey: ["users", active, debounced, status, offset], placeholderData: prev => prev,
    queryFn: () => api(`/users?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(active ? { role: active } : {}), ...(debounced ? { search: debounced } : {}), ...(status ? { status } : {}) })}`, {}, UserPage) });
  const [title, sub] = role ? TITLES[role] : ["Users", "Everyone who can sign in: administrators, office staff, salesmen and customers."];
  const counts = q.data?.countsByRole ?? {};
  const total = Object.values(counts).reduce((a, b) => a + b, 0);
  // Staff (Admin, Office staff, Salesman) accounts are created by an Admin only. user:create:customer must never reveal an Add staff button.
  const canCreate = role === "CUSTOMER" ? can("user:create:customer") : can("user:create:staff");
  return (
    <>
      <PageHeader title={title} subtitle={sub} actions={canCreate && <LinkButton to={`/users/new${role ? `?role=${role}` : ""}`} icon="plus">{role ? `Add ${role === "OFFICE_STAFF" ? "office staff" : role.toLowerCase()}` : "Create user"}</LinkButton>} />
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder={role === "CUSTOMER" ? "Search shop, owner, phone or email" : "Search name, phone or email"} />
          {!role && <Segmented className="x-seg--scroll" value={filter} onChange={v => { setFilter(v); setOffset(0); }} options={[{ value: "", label: "All", count: total }, { value: "ADMIN", label: "Administrators", count: counts.ADMIN ?? 0 }, { value: "OFFICE_STAFF", label: "Office staff", count: counts.OFFICE_STAFF ?? 0 }, { value: "SALESMAN", label: "Salesmen", count: counts.SALESMAN ?? 0 }, { value: "CUSTOMER", label: "Customers", count: counts.CUSTOMER ?? 0 }]} />}
          <div style={{ minWidth: 150, marginLeft: "auto" }}><SelectField label="" aria-label="Filter by status" value={status} onChange={e => { setStatus(e.target.value); setOffset(0); }} placeholder="Any status" options={[{ value: "ACTIVE", label: "Active" }, { value: "INACTIVE", label: "Inactive" }, { value: "SUSPENDED", label: "Suspended" }]} /></div>
        </div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : q.data!.items.length === 0 ? (
          <EmptyState icon="users" title={debounced || status ? "No one matches" : "No one here yet"} action={!debounced && !status && canCreate ? <LinkButton to={`/users/new${role ? `?role=${role}` : ""}`} icon="plus">Create the first one</LinkButton> : undefined}>{debounced || status ? "Try a different search or filter." : "Accounts you create appear here."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards">
            <thead><tr><th>Name</th><th>Phone</th><th>Email</th>{!role && <th>Role</th>}<th>{role === "CUSTOMER" ? "Route" : role === "SALESMAN" ? "Route" : "Shop / route"}</th><th>Status</th><th>Last sign-in</th></tr></thead>
            <tbody>{q.data!.items.map(u => (
              <tr key={u.id}>
                <td className="lead"><div className="x-cell-product" style={{ minWidth: 220 }}><span className="x-avatar" data-testid="user-avatar" style={{ background: u.status === "ACTIVE" ? "var(--forest)" : "#9aa59d" }}><SignedImage fileId={u.avatarFileId} alt={`Photo of ${u.shopName ?? u.fullName}`} fallback={initials(u.shopName ?? u.fullName)} /></span><div><Link className="name" to={`/users/${u.id}`}>{u.shopName ?? u.fullName}</Link>{u.shopName && <div className="muted small">{u.fullName}</div>}</div></div></td>
                <td data-label="Phone" className="nowrap">{u.phone}</td><td data-label="Email" className="muted">{u.email ?? "—"}</td>{!role && <td data-label="Role"><Badge tone={u.role === "ADMIN" ? "info" : ""}>{ROLE_LABEL[u.role]}</Badge></td>}
                <td data-label="Route">{u.routeName ?? "—"}</td>
                <td data-label="Status"><StatusBadge status={u.status} />{u.mustChangePassword && <div className="muted small" style={{ marginTop: 4 }}>Must change password</div>}</td>
                <td data-label="Last sign-in" className="muted nowrap">{u.lastLoginAt ? formatDateTime(u.lastLoginAt) : "Never"}</td>
              </tr>))}</tbody>
          </table></div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}
