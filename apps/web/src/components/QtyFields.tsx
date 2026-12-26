import { ReactNode, useEffect, useRef, useState } from "react";
import { Field } from "./ui.tsx";
import { describe, piecesText, reconcile } from "../lib/qty.ts";

const WHOLE_ONLY = "Whole numbers only: no decimals, minus signs or letters. The quantity was not changed.";

export interface QtyFieldsProps {
  perCase: number | null | undefined;
  cases: string; loose: string;
  /** Always receives the normalised text for both inputs. */
  onChange: (cases: string, loose: string) => void;
  /** Most pieces that may be entered (undefined/null = no stock limit, e.g. stock coming in). */
  available?: number | null;
  /** Finishes "available ...": "in the godown", "on this vehicle", "to order". */
  where?: string;
  casesLabel?: string; looseLabel?: string; casesAria?: string; looseAria?: string;
  casesDisabled?: boolean; looseDisabled?: boolean; disabled?: boolean;
  /** Placed beside the two inputs (cost, rate…). */
  children?: ReactNode;
  /** Compact: fixed-width inputs side by side (product rows). */
  compact?: boolean; hideSummary?: boolean;
  /** Order quantities: a minus sign, decimal point or letter refuses the whole edit and says so, instead of being dropped from what was typed. */
  strict?: boolean;
  /** False for quantities already agreed on an order: they are rewritten only after the person edits them, never just because the screen opened. */
  autoApply?: boolean;
}

/**
 * THE Cases + Loose pieces input, used by every screen that takes a quantity. Typing in either box rewrites both boxes at once: 13 loose at 12/case becomes
 * 1 case + 1 piece in the boxes themselves, and a quantity above `available` is cut back to the most that is available, with a red warning that stays until the
 * next edit. The arithmetic is lib/qty.ts `reconcile` (integers only; the server re-checks everything).
 */
export function QtyFields({ perCase, cases, loose, onChange, available, where = "in the godown", casesLabel = "Cases", looseLabel = "Loose pieces", casesAria, looseAria, casesDisabled, looseDisabled, disabled, children, strict, autoApply = true, compact, hideSummary }: QtyFieldsProps) {
  const per = perCase && perCase >= 1 ? perCase : null;
  const [warn, setWarn] = useState<string | null>(null), [bad, setBad] = useState<string | null>(null);
  const latest = useRef({ cases, loose, onChange }); latest.current = { cases, loose, onChange };

  const apply = (c: string, l: string) => {
    if (strict && !/^\d{0,9}$/.test(c + "")) return setBad(WHOLE_ONLY);
    if (strict && !/^\d{0,9}$/.test(l + "")) return setBad(WHOLE_ONLY);
    setBad(null);
    const r = reconcile(c, l, per, available, where);
    setWarn(r.message);
    if (r.cases !== latest.current.cases || r.loose !== latest.current.loose) latest.current.onChange(r.cases, r.loose);
  };
  // The limit or the case size arrives or changes after the user typed (stock loads late, someone else moved stock): re-apply it once, then stop.
  useEffect(() => {
    if (!autoApply) return;
    const r = reconcile(latest.current.cases, latest.current.loose, per, available, where);
    setWarn(r.message);
    if (r.cases !== latest.current.cases || r.loose !== latest.current.loose) latest.current.onChange(r.cases, r.loose);
  }, [available, per, where]);

  const total = reconcile(cases, loose, per, available, where).total;
  return (
    <div className={`x-qty${warn ? " x-qty--over" : ""}${compact ? " x-qty--compact" : ""}`} data-testid="qty-fields">
      <div className="x-qty-grid">
        <Field label={casesLabel} aria-label={casesAria} inputMode="numeric" autoComplete="off" placeholder="0" value={cases} disabled={disabled || casesDisabled || !per}
          aria-invalid={warn ? true : undefined} onChange={e => apply(e.target.value, loose)} />
        <Field label={looseLabel} aria-label={looseAria} inputMode="numeric" autoComplete="off" placeholder="0" value={loose} disabled={disabled || looseDisabled}
          aria-invalid={warn ? true : undefined} onChange={e => apply(cases, e.target.value)} />
        {children}
      </div>
      {!hideSummary && <small className="muted x-qty-sum" data-testid="qty-summary">
        {per ? `${per} ${per === 1 ? "piece" : "pieces"} / case` : "No case size: loose pieces only"}
        {total > 0 && <> · Total <b>{piecesText(total)}</b>{per && per > 1 ? <> = {describe(total, per).replace(/ \(.*\)$/, "")}</> : null}</>}
        {available != null && !warn && <> · up to {describe(Math.max(0, available), per)} available</>}
      </small>}
      {bad && <small className="x-err" role="alert" data-testid="qty-invalid">{bad}</small>}
      {warn && <small className="x-err x-qty-warn" role="alert" data-testid="qty-warning">{warn}</small>}
    </div>
  );
}
