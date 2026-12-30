import { useEffect, useRef, useState, type ReactNode } from "react";
import type { InvoiceDetail } from "@inaivo/contracts";
import { SignedImage } from "../../components/ui.tsx";
import { derivedPieceRate, qtyText, rs } from "./shared.tsx";
import { describeProduct } from "../../lib/qty.ts";

type Party = Record<string, unknown>;
const BOLD_ROWS = new Set(["Current Invoice Amount", "Total Payable", "Remaining Balance"]);   // the same three rows the PDF prints in bold
const s = (v: unknown) => (typeof v === "string" ? v.trim() : "");
/** The date the PDF prints (India date, dd/mm/yyyy), so the screen and the PDF read the same. */
const dateText = (iso: string) => new Date(iso).toLocaleDateString("en-GB", { timeZone: "Asia/Kolkata", day: "2-digit", month: "2-digit", year: "numeric" });
/** The time the PDF prints in its top-left corner (India time, "01-04-15 AM"). */
const timeText = (iso: string) => new Date(iso).toLocaleTimeString("en-IN", { timeZone: "Asia/Kolkata", hour12: true, hour: "2-digit", minute: "2-digit", second: "2-digit" }).replace(/:/g, "-").toUpperCase();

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
  const gst = Number(inv.cgstTotal) + Number(inv.sgstTotal) + Number(inv.igstTotal);
  if (tax && gst > 0) {                                                                      // prices include GST: show the taxable value and the GST inside the price (same rows as the PDF)
    rows.push(["Taxable Value", rs((Number(inv.subtotal) - disc - gst).toFixed(2))]);
    if (Number(inv.igstTotal) > 0) rows.push(["IGST (incl.)", rs(inv.igstTotal)]);
    else rows.push(["CGST (incl.)", rs(inv.cgstTotal)], ["SGST (incl.)", rs(inv.sgstTotal)]);
  }
  const bank = ([["Account Number", s(ag.bankAccountNumber)], ["Bank Name", s(ag.bankName)], ["IFSC Code", s(ag.bankIfsc)]] as [string, string][]).filter(([, v]) => v);
  const received = inv.receivedOnInvoice ?? "0.00", payable = inv.totalPayable ?? inv.amountPayable;
  rows.push(["Round Off", `(${roundOff < 0 ? "-" : "+"} ${Math.abs(roundOff).toFixed(2)})`], ["Current Invoice Amount", rs(inv.grandTotal)], ["Previous Outstanding", rs(inv.previousOutstanding ?? inv.balancePayable)],
    ["Total Payable", rs(payable)], ["Payment Received", `- ${rs(received)}`], ...(Number(inv.returnCredit ?? 0) > 0 ? [["Return Credit", `- ${rs(inv.returnCredit!)}`] as [string, string]] : []), ["Remaining Balance", rs(inv.remainingBalance ?? (Number(payable) - Number(received)).toFixed(2))]);
  const name = s(ag.displayName) || s(ag.legalName);
  return (
    <article className="x-sheet" aria-label={`Invoice ${inv.invoiceNumber ?? "draft"}`} data-testid="invoice-sheet">
      {mark && <div className="x-sheet-mark" aria-hidden="true">{mark}</div>}
      <div className="x-sheet-top"><span>Time: {timeText(date)}</span><span>Date: {dateText(date)}</span></div>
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
          <div>Invoice Date: {dateText(date)}</div>
          {mark && <div className="x-sheet-status">STATUS: {mark}{mark === "DRAFT" ? " - NOT A TAX INVOICE" : ""}</div>}
          {!mark && tax && <div className="x-sheet-taxinv" data-testid="tax-invoice-label">TAX INVOICE</div>}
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
            <tr className="x-sheet-fill" aria-hidden="true">{Array.from({ length: 7 }, (_, i) => <td key={i} />)}</tr>
          </tbody>
        </table>
      </div>
      <section className="x-sheet-foot">
        <div className="x-sheet-left">
          {bank.length > 0 && <div className="x-sheet-bank" data-testid="invoice-bank"><b>Bank Details</b><dl>{bank.map(([k, v]) => <div key={k}><dt>{k}</dt><dd className={k === "Account Number" ? "acct" : undefined}>{v}</dd></div>)}</dl></div>}
          <div className="x-sheet-sigblock" data-testid="sign-authorized"><div className="x-sheet-rule" /><div className="x-sheet-for">For <b>{name}</b></div><div>( Authorized Signatory )</div></div>
        </div>
        <div className="x-sheet-mid"><div className="x-sheet-sigblock" data-testid="sign-recipient"><div className="x-sheet-rule" /><div>Recipient&apos;s Signature</div></div></div>
        <div className="x-sheet-totals-wrap"><div className="x-sheet-incl"><i>Prices Inclusive of GST</i></div><dl className="x-sheet-totals">{rows.map(([k, v]) => { const b = BOLD_ROWS.has(k) ? "b" : undefined; return <div key={k} className={b}><dt>{k}</dt><dd>: {v}</dd></div>; })}</dl></div>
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
