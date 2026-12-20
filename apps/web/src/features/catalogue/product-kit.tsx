import type { ReactNode } from "react";
import { Icon } from "../../components/Icon.tsx";

/** Shared pieces of the product screens (edit form and details page). The colours are the dashboard system's tones (`.t-*` in styles.css), so a colour means the same thing everywhere:
 *  blue = identity and quantities, purple = classification, amber = HSN, tax and anything waiting, green = prices in force, teal = image, red = a warning, slate = general information. */
export type PTone = "blue" | "purple" | "amber" | "green" | "teal" | "slate" | "red";

/** A tinted, titled form section. */
export function ProdSection({ tone, icon, title, sub, testId, children }: { tone: PTone; icon: string; title: string; sub?: ReactNode; testId?: string; children: ReactNode }) {
  return (
    <section className={`p-sec t-${tone}`} data-testid={testId} aria-label={title}>
      <div className="p-sec-head"><span className="p-sec-ic"><Icon name={icon} /></span><div><h3>{title}</h3>{sub && <div className="sub">{sub}</div>}</div></div>
      {children}
    </section>
  );
}

/** Brand → Manufacturer · Category, so the relationship reads at a glance. */
export function RelationStrip({ brand, manufacturer, category }: { brand?: string | null; manufacturer?: string | null; category?: string | null }) {
  const dash = <b style={{ opacity: .55 }}>—</b>;
  return (
    <div className="p-rel" data-testid="relation-strip" aria-label="Relationship summary">
      <span>Brand</span>{brand ? <b>{brand}</b> : dash}<span className="arrow" aria-hidden>→</span>
      <span>Manufacturer</span>{manufacturer ? <b>{manufacturer}</b> : dash}<span aria-hidden>·</span>
      <span>Category</span>{category ? <b>{category}</b> : dash}
    </div>
  );
}

/** One figure on a tinted tile. `big` makes it the prominent one. */
export function PTile({ label, value, hint, tone, big }: { label: string; value: ReactNode; hint?: ReactNode; tone: PTone; big?: boolean }) {
  return <div className={`p-tile t-${tone}${big ? " big" : ""}`}><div className="k">{label}</div><div className="v">{value}</div>{hint && <div className="h">{hint}</div>}</div>;
}

/** A titled group of labelled facts on the details page. Empty values are shown as a dash or the given muted text, never hidden. */
export function InfoGroup({ tone, icon, title, rows, testId }: { tone: PTone; icon: string; title: string; rows: [string, ReactNode][]; testId?: string }) {
  return (
    <section className={`p-ig t-${tone}`} data-testid={testId} aria-label={title}>
      <div className="p-sec-head"><span className="p-sec-ic"><Icon name={icon} /></span><div><h3>{title}</h3></div></div>
      <dl>{rows.map(([k, v]) => <div key={k} style={{ display: "contents" }}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
    </section>
  );
}
