import type { ReactNode } from "react";
import { Icon } from "../../components/Icon.tsx";

/** Shared frame for sign-in and recovery: brand panel on the left (collapses to a compact header on narrow screens), form on the right. */
export function AuthShell({ children }: { children: ReactNode }) {
  return (
    <div className="x-auth">
      <aside className="x-auth-brand">
        <div className="x-auth-lockup">
          <img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={64} height={64} />
          <div className="x-auth-name">INAIVO</div>
          <div className="x-auth-tag">Trade Smarter. Grow Together.</div>
        </div>
        <ul className="x-auth-points">
          <li><Icon name="package" />Approved catalogue with exact case and piece pricing</li>
          <li><Icon name="users" />Office staff, salesmen and shops, each with their own access</li>
          <li><Icon name="shield" />Every action checked by the server and the database</li>
        </ul>
      </aside>
      <main className="x-auth-main">
        <div className="x-auth-card">{children}</div>
        <p className="x-auth-foot">Accounts are created by your agency's administrator.</p>
      </main>
    </div>
  );
}
