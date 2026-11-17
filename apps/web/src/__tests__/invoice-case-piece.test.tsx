import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { render, within } from "@testing-library/react";
import type { InvoiceDetail } from "@inaivo/contracts";
import { describeProduct, formatQty, lineAmountPaise, parseQty, pieceRatePaise } from "../lib/qty.ts";
import { fromPaise, toPaise } from "../lib/format.ts";
import { InvoiceSheet } from "../features/invoices/InvoiceSheet.tsx";
import { derivedPieceRate, qtyText } from "../features/invoices/shared.tsx";

/** The same vectors drive the Python backend test and the Flutter test: React, Flutter and the server must agree on every row. */
const V = JSON.parse(readFileSync(resolve(process.cwd(), "../../packages/contracts/qty-vectors.json"), "utf8")) as {
  parse: { text: string; perCase: number; cases: number; loose: number; total: number }[]; reject: { text: string; perCase: number; message: string }[];
  format: { total: number; perCase: number; text: string }[]; amount: { text: string; perCase: number; caseRate: string; pieceRate: string; amount: string }[];
};

describe("Qty notation: parser", () => {
  it.each(V.parse)("$text at $perCase per case = $cases cases + $loose loose = $total pieces", v => {
    expect(parseQty(v.text, v.perCase)).toEqual({ ok: true, cases: v.cases, loose: v.loose, total: v.total });
  });
  it("the digits after the point are loose pieces, not a fraction: 5.02 at 12 is 62 pieces and 3.05 at 9 is 32 pieces", () => {
    expect(parseQty("5.02", 12)).toMatchObject({ total: 62 }); expect(parseQty("3.05", 9)).toMatchObject({ total: 32 });
    expect(parseQty("5.02", 12)).not.toMatchObject({ total: 5.02 * 12 });
  });
  it.each(V.reject)("rejects $text at $perCase per case: $message", v => {
    const r = parseQty(v.text, v.perCase);
    expect(r.ok).toBe(false); expect(!r.ok && r.message).toContain(v.message);
  });
  it("a product sold only in whole cases takes no loose pieces", () => { const r = parseQty("0.01", 1); expect(r.ok).toBe(false); expect(!r.ok && r.message).toContain("whole cases"); });
});

describe("Qty notation: formatter", () => {
  it.each(V.format)("$total pieces at $perCase per case prints $text", v => { expect(formatQty(v.total, v.perCase)).toBe(v.text); expect(qtyText(v.total, v.perCase)).toBe(v.text); });
  it("round-trips every split exactly (editing a draft rebuilds the same notation)", () => {
    for (const per of [1, 6, 9, 12, 24, 40]) for (const cases of [0, 1, 5, 10, 99]) for (let loose = 0; loose < per; loose++) {
      const total = cases * per + loose; if (total === 0) continue;
      expect(parseQty(formatQty(total, per), per)).toEqual({ ok: true, cases, loose, total });
    }
  });
});

describe("Qty notation: price and amount", () => {
  it.each(V.amount)("$text at $perCase per case, case rate $caseRate = $amount", v => {
    const q = parseQty(v.text, v.perCase); if (!q.ok) throw new Error(q.message);
    const rate = toPaise(v.caseRate)!;
    expect(fromPaise(pieceRatePaise(rate, v.perCase))).toBe(v.pieceRate);
    expect(fromPaise(lineAmountPaise(rate, q.cases, q.loose, v.perCase))).toBe(v.amount);
  });
  it("sums several products with different pack sizes into the subtotal", () => {
    const lines = [["3", 12, "150.00"], ["0.03", 9, "810.00"], ["5.02", 12, "150.00"], ["3.05", 9, "810.00"]] as const;
    const sum = lines.reduce((a, [t, per, rate]) => { const q = parseQty(t, per); if (!q.ok) throw new Error(q.message); return a + lineAmountPaise(toPaise(rate)!, q.cases, q.loose, per); }, 0n);
    expect(fromPaise(sum)).toBe("4375.00");           // 450 + 270 + 775 + 2880
  });
  it("derives a piece rate for older lines without storing anything", () => { expect(derivedPieceRate("910.00", 24)).toBe("37.92"); expect(derivedPieceRate(null, 24)).toBeNull(); });
});

describe("Product Description", () => {
  it("is the catalogue name followed by the pieces per case, and never repeats it", () => {
    expect(describeProduct("Bisleri 1L", 12)).toBe("Bisleri 1L 12qty");
    expect(describeProduct("Coca-Cola Original 2.25L", 9)).toBe("Coca-Cola Original 2.25L 9qty");
    expect(describeProduct("Tilo Citrus Lemon 200ml", 24)).toBe("Tilo Citrus Lemon 200ml 24qty");
    expect(describeProduct("Bisleri Club Soda 300ml", 24)).toBe("Bisleri Club Soda 300ml 24qty");
    expect(describeProduct("Bisleri 1L 12qty", 12)).toBe("Bisleri 1L 12qty");
    expect(describeProduct("Bisleri 1L", 12, true)).toBe("Bisleri 1L 12qty (Complementary)");
  });
});

describe("Invoice sheet: the seven columns", () => {
  const line = (over: object) => ({ lineNo: 1, productId: "00000000-0000-4000-8000-000000000001", productCode: "BIS-1L", productName: "Bisleri 1L", hsnCode: null, quantityPieces: 62, piecesPerCase: 12, ratePerCase: "150.00",
    unitPrice: "12.5000", pieceMrp: "20.00", pieceRate: "12.50", lineTotal: "775.00", taxRate: "0", cgstAmount: "0", sgstAmount: "0", igstAmount: "0", lineType: "ORDERED", orderItemId: null, ...over });
  const inv = { invoiceNumber: "INV-1", displayStatus: "ISSUED", status: "ISSUED", taxEnabled: false, createdAt: "2026-11-17T10:00:00Z", issuedAt: "2026-11-17T10:00:00Z", agency: { displayName: "SRS" }, buyer: { shopName: "Anbu" },
    subtotal: "1045.00", cgstTotal: "0", sgstTotal: "0", igstTotal: "0", roundOff: "0.00", grandTotal: "1045.00", creditAvailable: "0", balancePayable: "0", amountPayable: "1045.00", vehicleNumber: null, amountInWords: null,
    lines: [line({}), line({ lineNo: 2, productName: "Coca-Cola Original 2.25L", quantityPieces: 3, piecesPerCase: 9, ratePerCase: "810.00", unitPrice: "90.0000", pieceMrp: "100.00", pieceRate: "90.00", lineTotal: "270.00" }),
      line({ lineNo: 3, productName: "Old line", quantityPieces: 54, piecesPerCase: 24, ratePerCase: "910.00", pieceMrp: null, pieceRate: null, lineTotal: "2047.50" })] } as unknown as InvoiceDetail;

  it("prints Sno. | Product Description | Qty | Piece MRP | Piece Rate | Case Rate | Amount in that order, right-aligned numbers, and the stored amounts", () => {
    const { getByTestId } = render(<InvoiceSheet inv={inv} />);
    const table = within(getByTestId("invoice-sheet")).getByRole("table", { name: "Invoice items" });
    expect(Array.from(table.querySelectorAll("th")).map(h => h.textContent)).toEqual(["Sno.", "Product Description", "Qty", "Piece MRP", "Piece Rate", "Case Rate", "Amount"]);
    const rows = Array.from(table.querySelectorAll("tbody tr")).map(r => Array.from(r.querySelectorAll("td")).map(c => c.textContent));
    expect(rows[0]).toEqual(["1", "Bisleri 1L 12qty", "5.02", "Rs.20.00", "Rs.12.50", "Rs.150.00", "Rs.775.00"]);
    expect(rows[1]).toEqual(["2", "Coca-Cola Original 2.25L 9qty", "0.03", "Rs.100.00", "Rs.90.00", "Rs.810.00", "Rs.270.00"]);
    expect(rows[2]).toEqual(["3", "Old line 24qty", "2.06", "—", "Rs.37.92", "Rs.910.00", "Rs.2,047.50"]);   // an older issued line keeps its stored amount
    for (const td of Array.from(table.querySelectorAll("tbody tr")[0]!.querySelectorAll("td")).slice(2)) expect(td.className).toBe("r");
  });
});
