import type { ReactNode } from "react";
import { Link } from "react-router-dom";
import type { z } from "zod";
import type { CustomerDetail } from "@inaivo/contracts";
import { Icon } from "../../components/Icon.tsx";
import { StatusBadge } from "../../components/ui.tsx";
import { formatDateTime } from "../../lib/format.ts";
import { Avatar, real } from "./CustomersPage.tsx";
import { dialHref } from "./phone.ts";

type Detail = z.infer<typeof CustomerDetail>;
const NONE = "Not recorded";
const addressOf = (u: Detail) => [u.address, u.city, u.state, u.postalCode].map(x => real(x)).filter(Boolean).join(", ") || null;

function Tile({ icon, label, wide, children }: { icon: string; label: string; wide?: boolean; children: ReactNode }) {
  return <div className={wide ? "x-it wide" : "x-it"}><dt><Icon name={icon} size={13} />{label}</dt><dd>{children}</dd></div>;
}
const Val = ({ v, none = NONE }: { v: string | null; none?: string }) => (v ? <>{v}</> : <span className="muted">{none}</span>);

/** The phone as a tel: link that opens the dialler with the number filled in. It never places a call itself; a number that cannot be dialled stays plain text. */
export function PhoneValue({ phone }: { phone: string | null | undefined }) {
  const shown = real(phone), href = dialHref(phone);
  if (!shown) return <span className="muted">{NONE}</span>;
  return href ? <a className="x-tel" href={href} aria-label={`Call ${shown}`} data-testid="customer-phone-link"><Icon name="phone" size={14} />{shown}</a> : <span data-testid="customer-phone-text">{shown}</span>;
}

export function ProfileHeader({ u, actions }: { u: Detail; actions?: ReactNode }) {
  const owner = real(u.ownerName), address = addressOf(u);
  return (
    <header className="x-prof" data-testid="customer-header">
      <div className="x-crumb"><Link to="/customers">Customers</Link> / {u.shopName}</div>
      <div className="x-prof-top">
        <div className="x-prof-main">
          <Avatar name={real(u.shopName) ?? owner} />
          <div className="x-prof-title"><h1>{u.shopName}</h1><code className="small">{u.customerCode}</code></div>
          <StatusBadge status={u.status} />
        </div>
        {actions && <div className="x-prof-actions">{actions}</div>}
      </div>
      <dl className="x-prof-tiles">
        <Tile icon="user" label="Owner"><Val v={owner} none="Owner not recorded" /></Tile>
        <Tile icon="pin" label="Address"><Val v={address} /></Tile>
      </dl>
    </header>
  );
}

export function IdentityGrid({ u }: { u: Detail }) {
  const owner = real(u.ownerName), address = addressOf(u);
  return (
    <div className="x-idgs">
      <section className="x-idg a" aria-label="Basic identity"><h3>Basic identity</h3><dl className="x-idg-grid">
        <Tile icon="user" label="Customer name"><Val v={owner} /></Tile>
        <Tile icon="store" label="Shop / business"><Val v={real(u.shopName)} /></Tile>
        <Tile icon="hash" label="Customer ID"><code className="small">{u.customerCode}</code></Tile>
        <Tile icon="check" label="Account status"><StatusBadge status={u.status} /></Tile>
        {u.gstin && <Tile icon="file" label="GSTIN">{u.gstin}</Tile>}
      </dl></section>
      <section className="x-idg b" aria-label="Contact details"><h3>Contact details</h3><dl className="x-idg-grid">
        <Tile icon="phone" label="Phone"><PhoneValue phone={u.phone} /></Tile>
        <Tile icon="mail" label="Email"><Val v={real(u.email)} none="Not available" /></Tile>
      </dl></section>
      <section className="x-idg c" aria-label="Location"><h3>Location</h3><dl className="x-idg-grid">
        <Tile icon="pin" label="Address" wide><Val v={address} /></Tile>
        <Tile icon="route" label="Assigned route" wide><Val v={real(u.routeName)} none="No route" /></Tile>
      </dl></section>
      <section className="x-idg d" aria-label="Record information"><h3>Record information</h3><dl className="x-idg-grid">
        <Tile icon="calendar" label="Created" wide>{formatDateTime(u.createdAt)}{u.createdByName ? ` by ${u.createdByName}` : ""}</Tile>
        <Tile icon="calendar" label="Last updated" wide>{formatDateTime(u.updatedAt)}{u.updatedByName ? ` by ${u.updatedByName}` : ""}</Tile>
      </dl></section>
    </div>
  );
}
