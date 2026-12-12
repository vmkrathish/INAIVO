import { render, screen, within } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import type { InvoiceDetail } from "@inaivo/contracts";
import { InvoiceSheet } from "../features/invoices/InvoiceSheet.tsx";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const AGENCY = { displayName: "SRS Agencies", addressLine1: "Vayakkadu", city: "Sankagiri", postalCode: "637301", phone: "9865882977", email: "a@example.test", gstin: "33BBUPK9981Q1ZC" };
const make = (over: object = {}, agency: object = {}): InvoiceDetail => ({
  id: id(50), invoiceNumber: "INV-1", status: "ISSUED", displayStatus: "ISSUED", customerId: id(20), shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-1", orderId: null, orderNumber: null, sourceType: "MANUAL",
  invoiceDate: "2026-11-29", issuedAt: "2026-11-29T08:30:15Z", createdAt: "2026-11-29T08:00:00Z", updatedAt: "2026-11-29T08:30:15Z", vehicleNumber: null, notes: null, cancelledAt: null, cancelReason: null, replacesInvoiceId: null,
  replacesNumber: null, replacedById: null, versionId: id(60), versionNumber: 1, subtotal: "1885.00", cgstTotal: "44.88", sgstTotal: "44.88", igstTotal: "0", roundOff: "0.00", grandTotal: "1885.00", balancePayable: "0.00",
  creditAvailable: "0.00", amountPayable: "1885.00", paymentStatus: "UNPAID", paidTotal: "0.00", outstanding: "1885.00", payments: [], amountInWords: "One Thousand Eight Hundred And Eighty Five Rupees Only", isSnapshot: true,
  lines: [{ lineNo: 1, productId: id(10), productCode: "B", productName: "Bisleri 1L", hsnCode: null, quantityPieces: 12, piecesPerCase: 12, ratePerCase: "150.00", unitPrice: "12.5", lineTotal: "150.00", taxRate: "0", cgstAmount: "0", sgstAmount: "0", igstAmount: "0", lineType: "ORDERED", orderItemId: null }],
  agency: { ...AGENCY, ...agency }, buyer: { shopName: "Anbu Stores" }, taxEnabled: true, ...over,
}) as unknown as InvoiceDetail;

describe("the on-screen invoice mirrors the PDF", () => {
  it("says prices are inclusive of GST and shows the taxable value and the GST inside the price", () => {
    render(<InvoiceSheet inv={make()} />);
    expect(screen.getByText("Prices Inclusive of GST")).toBeTruthy();
    for (const l of ["Taxable Value", "CGST (incl.)", "SGST (incl.)"]) expect(screen.getByText(l)).toBeTruthy();
    expect(screen.getByText(": ₹1,795.24")).toBeTruthy();                       // 1885.00 - 44.88 - 44.88, never added on top
    expect(screen.getByText("Current Invoice Amount").nextSibling?.textContent).toBe(": ₹1,885.00");
  });

  it("marks an issued GST invoice as a TAX INVOICE and never marks a draft that way", () => {
    const { unmount } = render(<InvoiceSheet inv={make()} />);
    expect(screen.getByTestId("tax-invoice-label").textContent).toBe("TAX INVOICE");
    unmount();
    render(<InvoiceSheet inv={make({ displayStatus: "DRAFT", status: "DRAFT", invoiceNumber: null, issuedAt: null })} />);
    expect(screen.queryByTestId("tax-invoice-label")).toBeNull();
    expect(screen.getByText(/NOT A TAX INVOICE/)).toBeTruthy();
  });

  it("lists the bank details as Account Number, then Bank Name, then IFSC Code, with the whole account number", () => {
    render(<InvoiceSheet inv={make({}, { bankName: "Sample Bank", bankAccountNumber: "1684135000009216", bankIfsc: "ABCD0123456" })} />);
    const box = screen.getByTestId("invoice-bank");
    expect(Array.from(box.querySelectorAll("dt")).map((e) => e.textContent)).toEqual(["Account Number", "Bank Name", "IFSC Code"]);
    expect(within(box).getByText("1684135000009216")).toBeTruthy();
  });

  it("prints only the bank fields the agency has saved, and no block at all when none are saved", () => {
    const { unmount } = render(<InvoiceSheet inv={make({}, { bankName: "Sample Bank", bankAccountNumber: "000012345678" })} />);
    const box = within(screen.getByTestId("invoice-bank"));
    expect(box.getByText("Bank Name")).toBeTruthy(); expect(box.getByText("Sample Bank")).toBeTruthy();
    expect(box.getByText("Account Number")).toBeTruthy(); expect(box.getByText("000012345678")).toBeTruthy();
    expect(box.queryByText("IFSC Code")).toBeNull();
    unmount();
    render(<InvoiceSheet inv={make()} />);
    expect(screen.queryByTestId("invoice-bank")).toBeNull();
  });

  it("uses the PDF's date and time format and keeps both signatures on the same footer row", () => {
    render(<InvoiceSheet inv={make()} />);
    expect(screen.getAllByText(/29\/11\/2026/).length).toBeGreaterThan(0);
    expect(screen.getByText(/02-00-15 PM/)).toBeTruthy();
    expect(screen.getByText("( Authorized Signatory )")).toBeTruthy(); expect(screen.getByText("Recipient's Signature")).toBeTruthy();
  });
});
