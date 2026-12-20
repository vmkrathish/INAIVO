import type { ReactNode } from "react";
import { Icon } from "../../components/Icon.tsx";

const POINTS = [
  { icon: "package", text: "Approved catalogue with exact case and piece pricing" },
  { icon: "users", text: "Office staff, salesmen and shops, each with their own access" },
  { icon: "shield", text: "Every action checked by the server and the database" },
] as const;

function Points({ className }: { className: string }) {
  return <ul className={className}>{POINTS.map(p => <li key={p.icon}><Icon name={p.icon} />{p.text}</li>)}</ul>;
}

/** Shared frame for sign-in and recovery: brand panel on the left (stacks above the form on narrow screens without dropping the headline or description), form on the right. */
export function AuthShell({ children }: { children: ReactNode }) {
  return (
    <div className="x-auth">
      <aside className="x-auth-brand">
        <div className="x-auth-lockup">
          <img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={64} height={64} />
          <div className="x-auth-name">INAIVO</div>
          <div className="x-auth-tag">Trade Smarter. Grow Together.</div>
        </div>
        <div className="x-auth-intro">
          <h2>Your distribution business, in one place.</h2>
          <p>Manage the catalogue, stock, orders, invoices and deliveries for your agency, with the right access for every person on your team.</p>
        </div>
        <Points className="x-auth-points" />
      </aside>
      <main className="x-auth-main">
        <div className="x-auth-card">{children}</div>
        <p className="x-auth-foot">Accounts are created by your agency's administrator.</p>
        <Points className="x-auth-points-m" />
      </main>
    </div>
  );
}
