import { describe, expect, it } from "vitest";
import { AgencyProfile, AgencyProfileIn, ChangePasswordRequest, PASSWORD_MIN_LENGTH, PASSWORD_MIN_MESSAGE, Product, ProductForm, UserForm } from "@inaivo/contracts";

const blankProfile = { legalName: "", displayName: "SRS Agency", ownerName: "M Kumar", gstin: null, addressLine1: "", addressLine2: null, city: "", state: "", postalCode: "", countryCode: "IN",
  phone: "", email: "", invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, logoFileId: null, updatedAt: "2026-11-14T10:00:00Z" };

describe("agency profile contract", () => {
  it("can be READ while unknown fields are blank (nothing is invented)", () => { expect(AgencyProfile.safeParse(blankProfile).success).toBe(true); });
  const ok = { displayName: "SRS Agency", ownerName: "M Kumar", gstin: "33BBUPK9981Q1ZC", phone: "9865882977", email: "a@b.in", addressLine1: "1 Street", district: "Salem", state: "Tamil Nadu", postalCode: "637301", countryCode: "IN" };
  it("needs every mandatory field, and what is provided must be valid; optional fields may stay empty", () => {
    expect(AgencyProfileIn.safeParse(ok).success).toBe(true);
    expect(AgencyProfileIn.safeParse({ ...ok, legalName: "", addressLine2: null, invoiceFooter: null }).success).toBe(true);
    for (const k of ["displayName", "ownerName", "gstin", "phone", "email", "addressLine1", "district", "state", "postalCode"]) {
      expect(AgencyProfileIn.safeParse({ ...ok, [k]: "" }).success).toBe(false);
      expect(AgencyProfileIn.safeParse({ ...ok, [k]: "   " }).success).toBe(false);
    }
    expect(AgencyProfileIn.safeParse({ ...ok, countryCode: "" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ ...ok, phone: "123" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ ...ok, email: "nope" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ ...ok, gstin: "BAD" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ ...ok, gstin: "33BBUPK9981Q1Z" }).success).toBe(false);
    expect(AgencyProfileIn.safeParse({ ...ok, postalCode: "12" }).success).toBe(false);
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
  const f = { productCode: "BEV-001", name: "Demo Beverage", categoryId: "00000000-0000-4000-8000-000000000001", brandId: "00000000-0000-4000-8000-000000000002", piecesPerCase: 10, pieceMrp: "40", retailerCasePrice: "350" };
  it("needs a brand: it decides the category and manufacturer", () => { expect(ProductForm.safeParse({ ...f, brandId: undefined }).success).toBe(false); });
  it("accepts the agreed example and refuses bad amounts", () => {
    expect(ProductForm.safeParse(f).success).toBe(true);
    expect(ProductForm.safeParse({ ...f, pieceMrp: "40.123" }).success).toBe(false);
    expect(ProductForm.safeParse({ ...f, retailerCasePrice: "-5" }).success).toBe(false);
    expect(ProductForm.safeParse({ ...f, piecesPerCase: 0 }).success).toBe(false);
    expect(ProductForm.safeParse({ ...f, productCode: "bad code!" }).success).toBe(false);
  });
  it("the retailer price is optional and checked as an amount; there is no purchase-cost field", () => {
    const { retailerCasePrice: _omit, ...noRetail } = f;
    expect(ProductForm.safeParse(noRetail).success).toBe(true);
    expect(ProductForm.safeParse({ ...noRetail, retailerCasePrice: "" }).success).toBe(true);
    expect(ProductForm.safeParse({ ...f, retailerCasePrice: "300.123" }).success).toBe(false);
    expect("distributorCasePrice" in ProductForm.shape).toBe(false);
  });
  it("the HSN code is optional, typed by hand, and must be 4, 6 or 8 digits", () => {
    for (const ok of [undefined, "", "2202", "220299", "22029990", " 2202 "]) expect(ProductForm.safeParse({ ...f, hsnCode: ok }).success, String(ok)).toBe(true);
    for (const bad of ["22", "220", "22029", "2202999", "220299901", "22A2", "22.02", "HSN2202"]) expect(ProductForm.safeParse({ ...f, hsnCode: bad }).success, bad).toBe(false);
  });
  it("a product with no retailer price yet is valid, and no distributor price key exists", () => {
    const pending = { ...product, status: "PENDING", retailerCasePrice: null, pendingPrice: { id: "00000000-0000-4000-8000-000000000009", pieceMrp: "40.00", caseMrp: "400.00", retailerCasePrice: null, createdAt: "2026-01-01T00:00:00Z" } };
    expect(Product.safeParse(pending).success).toBe(true);
    expect("distributorCasePrice" in Product.parse(product)).toBe(false);
    expect("distributorCasePrice" in Product.shape).toBe(false);
  });
  it("user form: phone is the sign-in, so it is checked", () => {
    const u = { role: "OFFICE_STAFF", fullName: "A B", phone: "9865882977", password: "long-enough-1" };
    expect(UserForm.safeParse(u).success).toBe(true); expect(UserForm.safeParse({ ...u, phone: "12" }).success).toBe(false); expect(UserForm.safeParse({ ...u, role: "GOD" }).success).toBe(false);
  });
});

describe("password policy", () => {
  const change = (newPassword: string) => ChangePasswordRequest.safeParse({ currentPassword: "x", newPassword });
  const messages = (r: { success: boolean; error?: { issues: { message: string; path: (string | number)[] }[] } }) => (r.error?.issues ?? []).map(i => i.message);
  it("is six characters, with the agreed message", () => {
    expect(PASSWORD_MIN_LENGTH).toBe(6);
    expect(PASSWORD_MIN_MESSAGE).toBe("Password must contain at least 6 characters.");
  });
  it("allows srs@2006 and any six characters, with no class requirements", () => {
    for (const ok of ["srs@2006", "abcdef", "123456", "ALLCAPS"]) expect(change(ok).success).toBe(true);
  });
  it("refuses five characters with the agreed message, for a change and for a new user's temporary password", () => {
    expect(messages(change("12345"))).toContain(PASSWORD_MIN_MESSAGE);
    const user = UserForm.safeParse({ role: "ADMIN", fullName: "A", phone: "9000000001", password: "12345" });
    expect(messages(user as never)).toContain(PASSWORD_MIN_MESSAGE);
    expect(UserForm.safeParse({ role: "ADMIN", fullName: "A", phone: "9000000001", password: "srs@2006" }).success).toBe(true);
  });
});
