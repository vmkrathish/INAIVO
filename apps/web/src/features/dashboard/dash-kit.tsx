import type { ReactNode } from "react";
import { Link } from "react-router-dom";
import { Icon } from "../../components/Icon.tsx";
import { Card, CardHead } from "../../components/ui.tsx";
import { formatDateTime } from "../../lib/format.ts";

/**
 * Shared dashboard building blocks: the administrator, office and salesman dashboards are all compositions of these, and they mirror the Flutter `dash_kit.dart`
 * (same names, same tones, same hierarchy). Colour carries meaning, never decoration, and a metric keeps the same colour on every dashboard:
 *   green (emerald) = sales and collections · blue = products and inventory · teal = approved/ordered work and stock movement · purple = customers and team
 *   amber = waiting for a decision · red (coral) = money owed and urgent warnings · slate = general information.
 * Each tone is a faint tint with a darker foreground (tokens --d-* in styles.css, "Dashboard system").
 */
export type DashTone = "green" | "blue" | "teal" | "purple" | "amber" | "red" | "slate" | "grey";

export const greeting = () => { const h = new Date().getHours(); return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"; };

export interface DashAction { to: string; icon: string; label: string; primary?: boolean }

/** The welcome band: greeting, one line of context and at most two actions. */
export function DashHero({ kicker, title, children, actions }: { kicker?: ReactNode; title: ReactNode; children?: ReactNode; actions?: DashAction[] }) {
  return (
    <section className="d-hero" data-testid="dash-hero">
      <div className="d-hero-text">
        {kicker && <div className="d-hero-kicker">{kicker}</div>}
        <h1>{title}</h1>
        {children && <p>{children}</p>}
      </div>
      {actions && actions.length > 0 && <div className="d-hero-actions">{actions.map(a => <Link key={a.to + a.label} to={a.to} className={`x-btn${a.primary ? "" : " secondary"}`}><Icon name={a.icon} />{a.label}</Link>)}</div>}
    </section>
  );
}

/** One figure on a tinted card: coloured icon container, title, strong value, short explanation. A link when it leads somewhere. `hot` strengthens the border and colours the value. */
export function KpiCard({ label, value, hint, icon, tone = "green", to, hot, testId }: { label: string; value: ReactNode; hint?: ReactNode; icon: string; tone?: DashTone; to?: string; hot?: boolean; testId?: string }) {
  const body = <>
    <span className="d-kpi-top"><span className="d-kpi-label">{label}</span><span className="d-kpi-icon"><Icon name={icon} /></span></span>
    <span className="d-kpi-value" data-testid={testId}>{value}</span>
    {hint && <span className="d-kpi-hint">{hint}</span>}
  </>;
  const cls = `d-kpi t-${tone}${hot ? " hot" : ""}`;
  return to ? <Link to={to} className={cls}>{body}</Link> : <div className={cls}>{body}</div>;
}

/** A titled group of related KPI cards: two to a row on a phone, `cols` on a wide screen. `footer` holds the group's distribution bar. */
export function MetricGroup({ title, icon, tone, children, cols = 4, footer }: { title: string; icon: string; tone: DashTone; children: ReactNode; cols?: 2 | 3 | 4; footer?: ReactNode }) {
  return (
    <section className={`d-group t-${tone}`} aria-label={title}>
      <h2 className="d-group-title"><span className="d-group-icon"><Icon name={icon} /></span>{title}</h2>
      <div className={`d-kpis cols-${cols}`}>{children}</div>
      {footer && <div className="d-group-footer">{footer}</div>}
    </section>
  );
}

/** A card with a header; the dashboards' standard section. */
export function DashSection({ title, sub, action, children, testId }: { title: string; sub?: ReactNode; action?: ReactNode; children: ReactNode; testId?: string }) {
  return <div data-testid={testId}><Card><CardHead title={title} sub={sub} action={action} /><div className="x-card-pad">{children}</div></Card></div>;
}

export function DashEmpty({ icon, title, children }: { icon: string; title: string; children?: ReactNode }) {
  return <div className="d-empty"><span className="d-empty-icon"><Icon name={icon} /></span><b>{title}</b>{children && <span>{children}</span>}</div>;
}

/** Ranked horizontal comparison bars. Names wrap rather than truncate; the bar sits under the name so it stays readable on a phone. Small values keep a visible sliver. */
export interface RankRow { label: string; value: number; display?: string; to?: string; sub?: string; tone?: DashTone }
export function RankBars({ rows, unit = "", ranked, tone = "green", empty, max }: { rows: RankRow[]; unit?: string; ranked?: boolean; tone?: DashTone; empty?: ReactNode; max?: number }) {
  if (rows.length === 0) return <>{empty}</>;
  const top = max ?? Math.max(...rows.map(r => r.value), 1);
  return (
    <ol className={`d-rank t-${tone}${ranked ? " ranked" : ""}`}>
      {rows.map((r, i) => (
        <li key={`${r.label}-${i}`} className={r.tone ? `t-${r.tone}` : undefined}>
          {ranked && <span className="d-rank-no" aria-label={`Rank ${i + 1}`}>{i + 1}</span>}
          <div className="d-rank-main">
            <div className="d-rank-head"><span className="d-rank-name">{r.to ? <Link to={r.to}>{r.label}</Link> : r.label}{r.sub && <small>{r.sub}</small>}</span><b className="d-rank-val">{r.display ?? `${r.value.toLocaleString("en-IN")}${unit}`}</b></div>
            <div className="d-rank-bar" role="presentation"><span style={{ width: `${Math.max(r.value / top * 100, r.value > 0 ? 2 : 0)}%` }} /></div>
          </div>
        </li>
      ))}
    </ol>
  );
}

/** A stacked bar showing the parts of one whole, with a legend that names every part and its count. Empty parts stay in the legend so the absence is visible. */
export function SplitBar({ parts, label }: { parts: { label: string; value: number; tone: DashTone }[]; label: string }) {
  const total = parts.reduce((s, p) => s + p.value, 0);
  return (
    <div className="d-split" role="img" aria-label={label}>
      <div className="d-split-bar">{parts.filter(p => p.value > 0).map(p => <span key={p.label} className={`t-${p.tone}`} style={{ flexGrow: p.value }} title={`${p.label}: ${p.value}`} />)}{total === 0 && <span className="t-slate muted" style={{ flexGrow: 1 }} />}</div>
      <ul className="d-legend">{parts.map(p => <li key={p.label} className={`t-${p.tone}`}><i />{p.label} <b>{p.value.toLocaleString("en-IN")}</b></li>)}</ul>
    </div>
  );
}

/** Inventory warnings: amber for low, red for the most urgent. Shows the product, its code and the stock that is left. */
export interface WarnRow { key: string; label: string; sub?: string; value: string; severity: "amber" | "red"; badge: string; to?: string }
export function WarnList({ rows }: { rows: WarnRow[] }) {
  return (
    <ul className="d-warn" data-testid="low-stock-list">
      {rows.map(r => (
        <li key={r.key} className={`t-${r.severity}`}>
          <span className="d-warn-icon"><Icon name="alert" /></span>
          <span className="d-warn-main">{r.to ? <Link to={r.to}>{r.label}</Link> : r.label}{r.sub && <small>{r.sub}</small>}</span>
          <span className="d-warn-end"><b>{r.value}</b><em>{r.badge}</em></span>
        </li>
      ))}
    </ul>
  );
}

/**
 * The colour and icon of an activity, decided from what the audit log says happened, in a fixed order, so the same event always looks the same:
 * rejected → red; approved / sent for approval → amber; prices and money → green; stock movement → teal; people and accounts → purple; catalogue → blue; anything else → slate.
 */
export function activityKind(text: string): { tone: DashTone; icon: string } {
  const t = text.toLowerCase();
  if (/reject|declin|deactivat|cancel|revers|delet|block|disabled/.test(t)) return { tone: "red", icon: "alert" };
  if (/approved|for approval|approval/.test(t)) return { tone: "amber", icon: "check" };
  if (/price|payment|invoice|collect|receipt|paid/.test(t)) return { tone: "green", icon: "rupee" };
  if (/stock|inward|vehicle|\bload|godown|adjust|movement|dispatch/.test(t)) return { tone: "teal", icon: "warehouse" };
  if (/password/.test(t)) return { tone: "purple", icon: "key" };
  if (/user|customer|salesm|staff/.test(t)) return { tone: "purple", icon: "users" };
  if (/product|category|brand|manufactur|packaging/.test(t)) return { tone: "blue", icon: "package" };
  if (/agency/.test(t)) return { tone: "slate", icon: "building" };
  if (/file|upload|logo/.test(t)) return { tone: "slate", icon: "upload" };
  return { tone: "slate", icon: "clock" };
}

/** Who did what, and when, as a vertical timeline with a coloured marker per kind of event. Only events the system recorded. */
export function Timeline({ items }: { items: { at: string; actor: string; text: string }[] }) {
  return (
    <ol className="d-timeline" data-testid="activity-timeline">
      {items.map((a, i) => {
        const k = activityKind(a.text);
        return (
          <li key={i} className={`t-${k.tone}`} data-kind={k.tone}>
            <span className="d-tl-icon"><Icon name={k.icon} /></span>
            <div className="d-tl-body"><div><b>{a.actor}</b> {a.text}</div><time dateTime={a.at}>{formatDateTime(a.at)}</time></div>
          </li>
        );
      })}
    </ol>
  );
}
