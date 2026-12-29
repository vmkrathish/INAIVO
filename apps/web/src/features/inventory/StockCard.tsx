import { memo, type CSSProperties } from "react";
import { StockRow } from "@inaivo/contracts";
import { Icon } from "../../components/Icon.tsx";
import { Button, Thumb } from "../../components/ui.tsx";
import { casesText, describe as describeQty, piecesText, split, describe } from "../../lib/qty.ts";
import { locationLabel } from "../../lib/locationName.ts";
import { StockBadge } from "./shared.tsx";
import { brandTint } from "../../lib/tag-colors.ts";
import { BrandTag, CategoryTag } from "../../components/Tags.tsx";

/** How a quantity reads in a tile: the big line (cases, or pieces when there is no case size), an optional "+ loose pieces" line and the total in pieces.
 *  Same arithmetic as describe() (split); only the layout differs. 3,610 at 12 per case -> "300 cases", "+ 10 pieces", "3,610 pieces". */
export function qtyView(total: number, perCase: number | null | undefined): { primary: string; loose: string | null; total: string | null } {
  if (total === 0 || !perCase || perCase < 1) return { primary: piecesText(total), loose: null, total: null };
  const s = split(total, perCase);
  if (s.cases === 0) return { primary: piecesText(s.loose), loose: null, total: null };
  return { primary: casesText(s.cases), loose: s.loose > 0 ? `+ ${piecesText(s.loose)}` : null, total: piecesText(total) };
}

type Tone = "phys" | "res" | "avail";
function Tile({ tone, icon, label, hint, v }: { tone: Tone; icon: string; label: string; hint: string; v: ReturnType<typeof qtyView> }) {
  return (
    <div className={`x-sc-tile x-sc-tile--${tone}`} title={hint} aria-label={`${label}: ${v.primary}${v.loose ? ` ${v.loose}` : ""}${v.total ? `, ${v.total}` : ""}`} role="group">
      <div className="x-sc-tile-k"><Icon name={icon} /><span>{label}</span></div>
      <div className="x-sc-tile-v">{v.primary}</div>
      {v.loose && <div className="x-sc-tile-l">{v.loose}</div>}
      {v.total && <div className="x-sc-tile-t">{v.total}</div>}
    </div>
  );
}

/** One godown stock row as a card. `r` is the row exactly as the server sent it; nothing is recalculated here. */
export const StockCard = memo(function StockCard({ r, imageFileId, canEdit, onOpen, onAlert }: { r: StockRow; imageFileId: string | null | undefined; canEdit: boolean; onOpen: () => void; onAlert: () => void }) {
  const per = r.piecesPerCase && r.piecesPerCase >= 1 ? r.piecesPerCase : null, loc = locationLabel(r.location);
  const bt = brandTint(r.brand);
  return (
    <article className="x-sc" data-status={r.status} aria-label={r.productName} style={{ "--brand-accent": bt.accent, "--brand-bg": bt.bg } as CSSProperties}>
      <div className="x-sc-top">
        <div className="x-sc-img"><Thumb fileId={imageFileId} name={r.productName} /></div>
        <div className="x-sc-id">
          <div className="x-sc-head"><button type="button" className="x-sc-name x-linkbtn" onClick={onOpen}>{r.productName}</button><StockBadge status={r.status} /></div>
          <div className="x-sc-code">{r.productCode}</div>
          <div className="x-sc-tags">
            {r.brand && <BrandTag name={r.brand} />}
            {r.category && <CategoryTag name={r.category} />}
            <span className="x-sc-tag pack">{per ? `${per} pieces per case` : "Sold in pieces"}</span>
          </div>
        </div>
      </div>
      <div className="x-sc-tiles">
        <Tile tone="phys" icon="warehouse" label="Physical Stock" hint="Physical Stock: everything physically in the godown, including stock that is reserved." v={qtyView(r.totalPieces, per)} />
        <Tile tone="res" icon="shield" label="Reserved Stock" hint="Reserved Stock: held for confirmed customer orders; still in the godown until delivered." v={qtyView(r.reservedPieces, null)} />
        <Tile tone="avail" icon="check" label="Available Stock" hint="Available Stock = Physical − Reserved. What can be used for new bills, loading and write-offs." v={qtyView(r.availablePieces, per)} />
      </div>
      {(r.damagedPieces > 0 || r.pendingInwardPieces > 0 || r.pendingOutPieces > 0) && (
        <div className="x-sc-notes">
          {r.damagedPieces > 0 && <span className="x-sc-note dmg"><Icon name="alert" />Damaged (kept apart, not sellable): {describe(r.damagedPieces, per)}</span>}
          {r.pendingInwardPieces > 0 && <span className="x-sc-note"><Icon name="inbox" />+{describe(r.pendingInwardPieces, per)} awaiting approval</span>}
          {r.pendingOutPieces > 0 && <span className="x-sc-note"><Icon name="truck" />{describe(r.pendingOutPieces, per)} reserved for loading</span>}
        </div>)}
      <div className="x-sc-foot">
        <span className="x-sc-threshold" data-testid="alert-threshold"><Icon name="alert" /><span className="x-sc-threshold-k">Alert threshold:</span>{" "}<b>{describeQty(r.lowStockAt, per)}</b>{" "}<span className={`x-sc-src ${r.lowStockCustom ? "custom" : "default"}`} data-testid="alert-source">{r.lowStockCustom ? "Custom" : "Default"}</span></span>
        {loc && <span className="x-sc-info"><Icon name="map" />{loc}</span>}
        {canEdit && <Button sm variant="ghost" onClick={onAlert}>Alert level</Button>}
      </div>
    </article>
  );
});
