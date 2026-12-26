import type { ReactNode } from "react";
import { Button, Thumb } from "../../components/ui.tsx";
import { describe, piecesText } from "../../lib/qty.ts";

/** One product's quantities, the same on Create Bill and Edit order: who it is, the pack size and stock, the Cases and Loose pieces boxes, and the total in pieces. */
export function QuantityCard({ name, title, code, imageFileId, perCase, available, note, total, amount, error, removeLabel, onRemove, children, testId }: {
  name: string; title?: string; code?: string | null; imageFileId?: string | null; perCase: number | null; available?: number; note?: ReactNode; total: number; amount?: ReactNode;
  error?: ReactNode; removeLabel: string; onRemove: () => void; children: ReactNode; testId: string;
}) {
  return (
    <div className="x-qcard" data-testid={testId} role="group" aria-label={name}>
      <div className="x-qcard-head">
        <Thumb fileId={imageFileId} name={name} viewable={false} />
        <div className="info">
          <b>{title ?? name}</b>
          <div className="muted small">{[code, perCase ? `1 case = ${piecesText(perCase)}` : "Sold in pieces only"].filter(Boolean).join(" · ")}</div>
          {available !== undefined && <div className="muted small" data-testid="row-stock">Available: {describe(Math.max(0, available), perCase)}</div>}
          {note && <div className="muted small">{note}</div>}
        </div>
        {amount}
        <Button sm variant="ghost" aria-label={removeLabel} onClick={onRemove}>Remove</Button>
      </div>
      {children}
      <div className="x-qcard-total" data-testid="row-pieces">Total quantity: <b>{piecesText(total)}</b></div>
      {error}
    </div>
  );
}

/** The product card's one action on Create Bill and Edit order. It only ever adds: quantities are changed in the list of products. */
export function SelectButton({ name, selected, unavailable, onSelect }: { name: string; selected: boolean; unavailable?: string | null; onSelect: () => void }) {
  return <Button sm className={`x-select${selected ? " is-selected" : ""}`} variant={selected ? "secondary" : "primary"} disabled={selected || !!unavailable}
    aria-label={selected ? `${name} selected` : unavailable ? `${name}: ${unavailable}` : `Select ${name}`} onClick={onSelect}>{selected ? "Selected ✓" : unavailable ?? "Select"}</Button>;
}
