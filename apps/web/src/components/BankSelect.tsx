import { useEffect, useId, useMemo, useRef, useState } from "react";
import { BANKS, searchBanks } from "@inaivo/contracts";

interface Props { label: string; value: string; onChange: (v: string) => void; onBlur?: () => void; disabled?: boolean; error?: string; help?: string; id?: string }

/** Searchable bank-name picker: type to filter the bank directory, choose with the keyboard or a tap, or keep any custom name you typed ("Use ... as typed").
 *  The value is always plain text, so a bank that is not in the list never blocks saving. */
export function BankSelect({ label, value, onChange, onBlur, disabled, error, help, id }: Props) {
  const auto = useId(); const inputId = id ?? `bank-${auto}`; const listId = `${inputId}-list`;
  const [open, setOpen] = useState(false); const [active, setActive] = useState(0);
  const box = useRef<HTMLDivElement>(null);
  const matches = useMemo(() => searchBanks(value), [value]);
  const typed = value.trim();
  const exact = BANKS.some(b => b.name.toLowerCase() === typed.toLowerCase());
  const rows = [...matches.map(b => ({ key: b.name, label: b.name, hint: b.ifscPrefix, value: b.name })), ...(typed && !exact ? [{ key: "__custom", label: `Use "${typed}" as typed`, hint: "custom", value: typed }] : [])];
  useEffect(() => { setActive(0); }, [value]);
  useEffect(() => {
    if (!open) return;
    const away = (e: MouseEvent | TouchEvent) => { if (box.current && !box.current.contains(e.target as Node)) setOpen(false); };
    document.addEventListener("mousedown", away); document.addEventListener("touchstart", away);
    return () => { document.removeEventListener("mousedown", away); document.removeEventListener("touchstart", away); };
  }, [open]);
  const pick = (v: string) => { onChange(v); setOpen(false); };
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowDown") { e.preventDefault(); setOpen(true); setActive(a => Math.min(a + 1, rows.length - 1)); }
    else if (e.key === "ArrowUp") { e.preventDefault(); setActive(a => Math.max(a - 1, 0)); }
    else if (e.key === "Enter" && open && rows[active]) { e.preventDefault(); pick(rows[active].value); }
    else if (e.key === "Escape") setOpen(false);
  };
  return (
    <div className={`x-field x-bank${error ? " x-field--error" : ""}`} ref={box}>
      <label htmlFor={inputId}>{label}</label>
      <input id={inputId} className="x-input" role="combobox" aria-expanded={open} aria-controls={listId} aria-autocomplete="list" aria-invalid={error ? true : undefined}
        aria-activedescendant={open && rows[active] ? `${inputId}-o${active}` : undefined} autoComplete="off" placeholder="Search or type a bank name" disabled={disabled} value={value}
        onChange={e => { onChange(e.target.value); setOpen(true); }} onFocus={() => setOpen(true)} onBlur={onBlur} onKeyDown={onKey} />
      {open && !disabled && rows.length > 0 && (
        <ul id={listId} role="listbox" className="x-bank-list" aria-label={`${label} suggestions`}>
          {rows.map((r, i) => (
            <li key={r.key} id={`${inputId}-o${i}`} role="option" aria-selected={i === active} className={`x-bank-opt${i === active ? " active" : ""}${r.key === "__custom" ? " custom" : ""}`}
              onMouseDown={e => e.preventDefault()} onClick={() => pick(r.value)} onMouseEnter={() => setActive(i)}>
              <span>{r.label}</span><small>{r.hint}</small>
            </li>
          ))}
        </ul>
      )}
      {error ? <small className="x-err" role="alert">{error}</small> : help ? <small className="x-help">{help}</small> : null}
    </div>
  );
}
