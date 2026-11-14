import { describe, expect, it } from "vitest";
import { AgencyProfile, AgencyProfileIn, Product, ProductForm, UserForm } from "@inaivo/contracts";

const blankProfile = { legalName: "", displayName: "SRS Agency", ownerName: "M Kumar", gstin: null, addressLine1: "", addressLine2: null, city: "", state: "", postalCode: "", countryCode: "IN",
  phone: "", email: "", invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, logoFileId: null, updatedAt: "2026-11-14T10:00:00Z" };

describe("agency profile contract", () => {
  it("can be READ while unknown fields are blank (nothing is invented)", () => { expect(AgencyProfile.safeParse(blankProfile).success).toBe(true); });
  it("can be SAVED with only the name, but whatever is provided must be valid", () => {
    expect(AgencyProfileIn.safeParse({ displayName: "SRS Agency" }).success).toBe(true);
    expect(AgencyProfileIn.safeParse({ displayName: "" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ displayName: "x", phone: "123" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ displayName: "x", email: "nope" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ displayName: "x", gstin: "BAD" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ displayName: "x", gstin: "33ABCDE1234F1Z5", phone: "9865882977", email: "a@b.in", postalCode: "600001" }).success).toBe(true);
  });
});

const product = { id: "00000000-0000-4000-8000-000000000001", productCode: "DEMO-001", name: "x", description: null, barcode: null, status: "APPROVED", categoryId: null, category: "Soft drinks", brandId: null,
  brand: "Sparkle", manufacturerId: null, manufacturer: null, imageFileId: null, piecesPerCase: 10, pieceMrp: "40.00", caseMrp: "400.00", retailerCasePrice: "350.00", priceEffectiveFrom: null, hsnCode: null,
  taxRate: "0.00", packaging: { piecesPerCase: 10, halfCasePieces: 5, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null };

describe("product contract", () => {
  it("carries the agreed pricing presentation: pieces per case, piece MRP, case MRP, retailer price per case", () => {
    const p = Product.parse(product);
    expect([p.piecesPerCase, p.pieceMrp, p.caseMrp, p.retailerCasePrice]).toEqual([10, "40.00", "400.00", "350.00"]);
  });
  it("has no retailer price per piece and no half or quarter case prices", () => {
    const keys = Object.keys(Product.shape);
    expect(keys.filter(k => /piece/i.test(k) && /price/i.test(k))).toEqual([]);
    expect(keys.some(k => /amount|packagingOptions|fullCase/i.test(k))).toBe(false);
  });
  it("rejects a server response with a missing field or a float", () => {
    expect(Product.safeParse({ ...product, brand: undefined }).success).toBe(false);
    expect(Product.safeParse({ ...product, retailerCasePrice: 350 }).success).toBe(false);
  });
});

describe("form contracts", () => {
  const f = { productCode: "BEV-001", name: "Demo Beverage", categoryId: "00000000-0000-4000-8000-000000000001", piecesPerCase: 10, pieceMrp: "40", retailerCasePrice: "350" };
  it("accepts the agreed example and refuses bad amounts", () => {
    expect(ProductForm.safeParse(f).success).toBe(true);
    expect(ProductForm.safeParse({ ...f, pieceMrp: "40.123" }).success).toBe(false);
    expect(ProductForm.safeParse({ ...f, retailerCasePrice: "-5" }).success).toBe(false);
    expect(ProductForm.safeParse({ ...f, piecesPerCase: 0 }).success).toBe(false);
    expect(ProductForm.safeParse({ ...f, productCode: "bad code!" }).success).toBe(false);
  });
  it("user form: phone is the sign-in, so it is checked", () => {
    const u = { role: "OFFICE_STAFF", fullName: "A B", phone: "9865882977", password: "long-enough-1" };
    expect(UserForm.safeParse(u).success).toBe(true); expect(UserForm.safeParse({ ...u, phone: "12" }).success).toBe(false); expect(UserForm.safeParse({ ...u, role: "GOD" }).success).toBe(false);
  });
});
