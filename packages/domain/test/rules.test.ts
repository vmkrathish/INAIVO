import { test } from "node:test";
import assert from "node:assert/strict";
import {
  toPieces, normalize, formatQuantity, validatePackaging, assertWithinStock,
  InsufficientStockError, PackagingError, lineAmount, displayPieceRate, snapshotLine, sumLines,
  parseRupees, formatINR, divRoundHalfUp, missingOnboardingSteps, hasGstinShape,
  type Packaging, type AgencyProfile,
} from "../src/index.ts";
import { mockProducts } from "../../mock-data/src/products.fixture.ts";

const nine: Packaging = { piecesPerCase: 9, halfCasePieces: 5, quarterCasePieces: 3 };
const twentyFour: Packaging = { piecesPerCase: 24, halfCasePieces: 12, quarterCasePieces: 6 };
const R300 = parseRupees("300");

test("9 per case: 18 pieces shows 2 cases 0 pieces", () => {
  assert.deepEqual(normalize(nine, 18), { cases: 2, pieces: 0 });
  assert.equal(formatQuantity(nine, 18), "2 cases 0 pieces");
});
test("9 per case: 19 pieces shows 2 cases 1 piece", () => {
  assert.deepEqual(normalize(nine, 19), { cases: 2, pieces: 1 });
  assert.equal(formatQuantity(nine, 19), "2 cases 1 piece");
});
test("9 per case: 18 cases is 162 pieces", () => {
  assert.equal(toPieces(nine, { cases: 18 }), 162);
});
test("configured units: full 9, half 5, quarter 3, piece 1", () => {
  assert.equal(toPieces(nine, { cases: 1 }), 9);
  assert.equal(toPieces(nine, { halfCases: 1 }), 5);
  assert.equal(toPieces(nine, { quarterCases: 1 }), 3);
  assert.equal(toPieces(nine, { pieces: 1 }), 1);
});
test("half case is the configured count, not 50 percent: two half cases of 5 are 10 pieces = 1 case 1 piece", () => {
  assert.equal(toPieces(nine, { halfCases: 2 }), 10);
  assert.deepEqual(normalize(nine, 10), { cases: 1, pieces: 1 });
});
test("mixed entry is summed in pieces", () => {
  assert.equal(toPieces(nine, { cases: 2, halfCases: 1, quarterCases: 1, pieces: 2 }), 28);
});
test("24 per case product", () => {
  assert.equal(toPieces(twentyFour, { cases: 3, halfCases: 1, pieces: 5 }), 89);
  assert.deepEqual(normalize(twentyFour, 89), { cases: 3, pieces: 17 });
});
test("pricing at Rs 300 per 9-piece case matches the owner's figures", () => {
  assert.equal(formatINR(lineAmount(R300, nine, 9)), "₹300.00");
  assert.equal(formatINR(lineAmount(R300, nine, 5)), "₹166.67");
  assert.equal(formatINR(lineAmount(R300, nine, 3)), "₹100.00");
  assert.equal(formatINR(lineAmount(R300, nine, 1)), "₹33.33");
  assert.equal(formatINR(displayPieceRate(R300, nine)), "₹33.33");
});
test("line amount is computed on total pieces, never from the rounded piece rate", () => {
  assert.equal(lineAmount(R300, nine, 9), 30000n);
  assert.notEqual(displayPieceRate(R300, nine) * 9n, 30000n); // 299.97
  assert.equal(formatINR(lineAmount(R300, nine, 162)), "₹5,400.00");
  assert.equal(formatINR(lineAmount(R300, nine, 10)), "₹333.33");
});
test("pricing for a 24-piece case at Rs 720", () => {
  const p = parseRupees("720");
  assert.equal(formatINR(lineAmount(p, twentyFour, 12)), "₹360.00");
  assert.equal(formatINR(lineAmount(p, twentyFour, 6)), "₹180.00");
  assert.equal(formatINR(lineAmount(p, twentyFour, 1)), "₹30.00");
});
test("rounding is half up to the paisa", () => {
  assert.equal(divRoundHalfUp(5n, 2n), 3n);
  assert.equal(divRoundHalfUp(4n, 3n), 1n);
  assert.equal(divRoundHalfUp(5n, 3n), 2n);
  assert.equal(lineAmount(100n, { piecesPerCase: 8 }, 1), 13n); // 12.5 paise -> 13
});
test("rupee parsing and Indian formatting use no floats", () => {
  assert.equal(parseRupees("166.67"), 16667n);
  assert.equal(parseRupees("₹1,84,500.5"), 18450050n);
  assert.equal(formatINR(18450000n), "₹1,84,500.00");
  assert.equal(formatINR(12345678900n), "₹12,34,56,789.00");
  assert.equal(formatINR(5n), "₹0.05");
  assert.throws(() => parseRupees("12.345"));
  assert.throws(() => parseRupees("abc"));
});
test("fractional or negative quantities are rejected", () => {
  assert.throws(() => toPieces(nine, { pieces: 1.5 }), PackagingError);
  assert.throws(() => toPieces(nine, { cases: -1 }), PackagingError);
  assert.throws(() => normalize(nine, 2.5), PackagingError);
  assert.throws(() => lineAmount(R300, nine, 0.5), RangeError);
});
test("packaging configuration is validated", () => {
  assert.throws(() => validatePackaging({ piecesPerCase: 0 }), PackagingError);
  assert.throws(() => validatePackaging({ piecesPerCase: 9, halfCasePieces: 4.5 }), PackagingError);
  assert.throws(() => validatePackaging({ piecesPerCase: 9, halfCasePieces: 9 }), PackagingError);
  assert.throws(() => validatePackaging({ piecesPerCase: 9, halfCasePieces: 3, quarterCasePieces: 5 }), PackagingError);
  assert.doesNotThrow(() => validatePackaging({ piecesPerCase: 12 }));
});
test("a product without half or quarter cases refuses them", () => {
  assert.throws(() => toPieces({ piecesPerCase: 12 }, { halfCases: 1 }), PackagingError);
  assert.throws(() => toPieces({ piecesPerCase: 12 }, { quarterCases: 1 }), PackagingError);
});
test("quantities above available stock are refused", () => {
  assert.doesNotThrow(() => assertWithinStock(162, 162));
  assert.throws(() => assertWithinStock(163, 162), InsufficientStockError);
  assert.throws(() => assertWithinStock(1, 0), InsufficientStockError);
});
test("a line snapshot keeps product identity and price after the product changes", () => {
  const product = { id: "p1", name: "Sample product A", packaging: { ...nine }, casePrice: R300 };
  const line = snapshotLine(product, 19);
  product.name = "Renamed";
  product.casePrice = parseRupees("360");
  product.packaging.piecesPerCase = 10;
  assert.equal(line.productName, "Sample product A");
  assert.equal(line.casePrice, 30000n);
  assert.equal(line.packaging.piecesPerCase, 9);
  assert.equal(formatINR(line.amount), "₹633.33");
  assert.equal(sumLines([line, snapshotLine({ id: "p2", name: "B", packaging: twentyFour, casePrice: 72000n }, 6)]), 63333n + 18000n);
});
test("mock fixtures are valid packaging", () => {
  for (const p of mockProducts) assert.doesNotThrow(() => validatePackaging(p.packaging));
});
test("agency onboarding reports missing steps; logo never blocks", () => {
  const empty: AgencyProfile = { agencyId: "a", legalName: "", displayName: "", gstin: null, address: null, phones: [], email: null, logoAssetId: null };
  assert.deepEqual(missingOnboardingSteps(empty, null), ["business", "tax", "address", "contact", "invoice"]);
  const done: AgencyProfile = { ...empty, legalName: "Test Legal Name", displayName: "Test", gstin: "33ABCDE1234F1Z5",
    address: { line1: "1 Test Street", line2: null, city: "Test City", state: "Tamil Nadu", pincode: "600001" }, phones: ["0000000000"] };
  assert.deepEqual(missingOnboardingSteps(done, { agencyId: "a", invoicePrefix: "INV", nextInvoiceNumber: 1, showLogoOnInvoice: true, termsText: null, taxMode: "unset" }), []);
  assert.equal(hasGstinShape("33ABCDE1234F1Z5"), true);
  assert.equal(hasGstinShape("33ABCDE1234"), false);
});
