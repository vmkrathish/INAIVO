import { useEffect, useRef, useState, type ReactNode } from "react";
import type { InvoiceDetail } from "@inaivo/contracts";
import { SignedImage } from "../../components/ui.tsx";
import { formatDate } from "../../lib/format.ts";
import { derivedPieceRate, qtyText, rs } from "./shared.tsx";
import { describeProduct } from "../../lib/qty.ts";

type Party = Record<string, unknown>;
const s = (v: unknown) => (typeof v === "string" ? v.trim() : "");

/** The invoice as an A4 sheet on screen (and when printed). Everything shown comes from the stored invoice; for an issued invoice that is the frozen snapshot. */
export function InvoiceSheet({ inv }: { inv: InvoiceDetail }) {
  const ag = inv.agency as Party, by = inv.buyer as Party;
  const address = [ag.addressLine1, ag.addressLine2, ag.locality, ag.city, ag.district, [s(ag.state), s(ag.postalCode)].filter(Boolean).join(" - ")].map(s).filter(Boolean).join(", ");
  const buyerAddress = [by.address, by.city, by.state, by.postalCode].map(s).filter(Boolean).join(", ");
  const date = inv.issuedAt ?? inv.createdAt;
  const mark = inv.displayStatus === "DRAFT" ? "DRAFT" : inv.displayStatus === "CANCELLED" ? "CANCELLED" : null;
  const tax = inv.taxEnabled;
  const roundOff = Number(inv.roundOff);
  // Same lines and order as the printed PDF: every figure is the server's (the screen never recomputes money).
  const disc = Number(inv.discountTotal ?? 0);
  const rows: [string, string][] = [["Gross Product Amount", rs(inv.subtotal)]];
  if (disc > 0) rows.push([`Discount${inv.discountType === "PERCENT" && inv.discountValue ? ` (${Number(inv.discountValue)}%)` : ""}`, `- ${rs(inv.discountTotal)}`]);
  if (tax) {
    if (Number(inv.igstTotal) > 0) rows.push(["IGST", rs(inv.igstTotal)]);
    else rows.push(["CGST", rs(inv.cgstTotal)], ["SGST", rs(inv.sgstTotal)]);
  }
  const received = inv.receivedOnInvoice ?? "0.00", payable = inv.totalPayable ?? inv.amountPayable;
  rows.push(["Round Off", `(${roundOff < 0 ? "-" : "+"} ${Math.abs(roundOff).toFixed(2)})`], ["Current Invoice Amount", rs(inv.grandTotal)], ["Previous Outstanding", rs(inv.previousOutstanding ?? inv.balancePayable)],
    ["Total Payable", rs(payable)], ["Payment Received", `- ${rs(received)}`], ["Remaining Balance", rs(inv.remainingBalance ?? (Number(payable) - Number(received)).toFixed(2))]);
  const name = s(ag.displayName) || s(ag.legalName);
  return (
    <article className="x-sheet" aria-label={`Invoice ${inv.invoiceNumber ?? "draft"}`} data-testid="invoice-sheet">
      {mark && <div className="x-sheet-mark" aria-hidden="true">{mark}</div>}
      <div className="x-sheet-top"><span>Date: {formatDate(date)}</span></div>
      <header className="x-sheet-head">
        <div className="x-sheet-brand">
          {s(ag.logoFileId) && <div className="x-sheet-logo"><SignedImage fileId={s(ag.logoFileId)} alt="" fallback={null} /></div>}
          <div>
            <h2>{name}</h2>
            <p>{address}</p>
            {inv.vehicleNumber && <p>Vehicle no.: {inv.vehicleNumber}</p>}
          </div>
        </div>
        <div className="x-sheet-no">
          <div>Invoice ID : <b>{inv.invoiceNumber ?? "DRAFT (not numbered yet)"}</b></div>
          <div>Invoice Date: {formatDate(date)}</div>
          {mark && <div className="x-sheet-status">STATUS: {mark}{mark === "DRAFT" ? " - NOT A TAX INVOICE" : ""}</div>}
        </div>
      </header>
      <section className="x-sheet-contact">
        <div><div>Contact: {s(ag.phone)}</div><div>E-mail : {s(ag.email)}</div></div>
        <div><div>GSTIN NO: {s(ag.gstin) || "None"}</div><div>FSSAI NO: {s(ag.fssaiNumber) || "None"}</div></div>
        {s(ag.upiId) && <div className="x-sheet-upi"><div>UPI ID:</div><code>{s(ag.upiId)}</code></div>}
      </section>
      <section className="x-sheet-buyer">
        <div><span className="muted">Buyer info:</span><h3>{s(by.shopName).toUpperCase()}</h3><div>Address: {buyerAddress}</div></div>
        <dl>
          <dt>Owner</dt><dd>{s(by.ownerName) || "—"}</dd><dt>Retailer ID</dt><dd>{s(by.customerCode) || "—"}</dd>
          <dt>Contact</dt><dd>{s(by.phone) || "—"}</dd><dt>Route</dt><dd>{s(by.route) || "—"}</dd><dt>GSTIN</dt><dd data-testid="buyer-gstin">{s(by.gstin) || ""}</dd>
        </dl>
      </section>
      <div className="x-sheet-table-wrap">
        <table className="x-sheet-table" aria-label="Invoice items">
          <thead><tr><th className="c">Sno.</th><th className="l">Product Description</th><th className="r">Qty</th><th className="r">Piece MRP</th><th className="r">Piece Rate</th><th className="r">Case Rate</th><th className="r">Amount</th></tr></thead>
          <tbody>
            {inv.lines.map((l, i) => (
              <tr key={`${l.productId}-${l.lineType}-${i}`} data-testid="invoice-row"><td className="c">{l.lineNo ?? i + 1}</td><td className="l">{describeProduct(l.productName, l.piecesPerCase, l.lineType === "COMPLEMENTARY")}</td>
                <td className="r">{qtyText(l.quantityPieces, l.piecesPerCase)}</td><td className="r">{l.pieceMrp ? rs(l.pieceMrp) : "—"}</td><td className="r">{rs(l.pieceRate ?? derivedPieceRate(l.ratePerCase, l.piecesPerCase))}</td>
                <td className="r">{rs(l.ratePerCase)}</td><td className="r">{rs(l.lineTotal)}</td></tr>
            ))}
          </tbody>
        </table>
      </div>
      <section className="x-sheet-foot">
        <div className="x-sheet-sign"><div>For <b>{name}</b></div><div className="x-sheet-line">( Authorized Signatory )</div><div className="x-sheet-line">Recipient&apos;s Signature</div></div>
        <dl className="x-sheet-totals">{rows.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>: {v}</dd></div>)}</dl>
      </section>
      {inv.amountInWords && <p className="x-sheet-words"><b>Amount in words: </b>{inv.amountInWords}</p>}
      {s(ag.invoiceDeclaration) && <p className="x-sheet-note"><b>Declaration: </b>{s(ag.invoiceDeclaration)}</p>}
      {s(ag.invoiceFooter) && <p className="x-sheet-note"><i>{s(ag.invoiceFooter)}</i></p>}
      <p className="x-sheet-gen">This is a Computer generated document</p>
    </article>
  );
}

const SHEET_PX = 794 + 2;   // A4 at 96 dpi plus the border

/** Shrinks the A4 sheet to fit a narrow screen (a phone) so the whole invoice is readable without sideways scrolling. Printing always uses the full size. */
export function FitSheet({ children }: { children: ReactNode }) {
  const box = useRef<HTMLDivElement>(null), [scale, setScale] = useState(1);
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const measure = () => setScale(Math.min(1, Math.max(0.3, (el.clientWidth || SHEET_PX) / SHEET_PX)));
    measure();
    if (typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver(measure); ro.observe(el);
    return () => ro.disconnect();
  }, []);
  return <div className="x-sheet-scroll" ref={box}><div className="x-sheet-fit" style={{ zoom: scale }}>{children}</div></div>;
}
