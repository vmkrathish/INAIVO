import { useId } from "react";
import { PERCENT_PRESETS, fixedPresets, type DiscountKind } from "../../lib/discount";

/** One discount entry: quick-pick buttons above a manual field with its unit. A button is highlighted only while the field holds exactly that value. */
export function DiscountInput({ kind, value, gross, error, onChange }: { kind: DiscountKind; value: string; gross?: number; error: string | null; onChange: (v: string) => void }) {
  const id = useId(), pct = kind === "PERCENT";
  const presets = pct ? PERCENT_PRESETS : gross === undefined ? [] : fixedPresets(gross);
  const label = (v: number) => pct ? `${v}%` : `₹${v.toLocaleString("en-IN")}`;
  return (
    <div className="x-field">
      <label htmlFor={id}>{pct ? "Discount percentage" : "Discount amount"}<span className="req" aria-hidden="true">*</span></label>
      {presets.length > 0 && <div className="x-presets" role="group" aria-label={pct ? "Quick percentages" : "Quick amounts"}>
        {presets.map(v => <button key={v} type="button" aria-pressed={!error && Number(value) === v} onClick={() => onChange(String(v))}>{label(v)}</button>)}
      </div>}
      <div className="x-input-group x-input-group--after">
        <input className="x-input" id={id} type="text" inputMode="decimal" required autoComplete="off" value={value} placeholder={pct ? "Enter percentage" : "Enter discount amount"}
          aria-invalid={error && value ? true : undefined} aria-describedby={`${id}-msg`} onChange={e => onChange(e.target.value)} />
        <span className="affix">{pct ? "%" : "₹"}</span>
      </div>
      <small id={`${id}-msg`} className={error && value ? "x-err" : "x-help"} role={error && value ? "alert" : undefined}>{error ?? ""}</small>
    </div>
  );
}
