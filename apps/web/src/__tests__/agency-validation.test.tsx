import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { AgencyProfileIn, invoiceNumberExample, invoicePrefixError, optionalEmailError, optionalGstinError, optionalPhoneError, phoneError, pinError, requiredError, UserForm } from "@inaivo/contracts";
import { AgencyPage } from "../features/agency/AgencyPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

describe("shared input rules", () => {
  it.each(["9876543210", " 9876543210 "])("accepts a 10-digit phone: %s", v => expect(phoneError(v)).toBeNull());
  it.each(["", "   ", "987654321", "98765432101", "98765abcde", "+919876543210", "9876 543210"])("rejects the phone %j", v => expect(phoneError(v)).toMatch(/10-digit/));
  it("optional phone: empty is fine, a wrong one is not", () => { expect(optionalPhoneError("  ")).toBeNull(); expect(optionalPhoneError("123")).toMatch(/10-digit/); });
  it.each(["600001", " 600001"])("accepts the PIN %j", v => expect(pinError(v)).toBeNull());
  it.each(["", "60001", "6000011", "60000A", "600 001"])("rejects the PIN %j", v => expect(pinError(v)).toMatch(/6-digit/));
  it("GSTIN: empty or valid (any case); anything else is refused", () => {
    expect(optionalGstinError("")).toBeNull(); expect(optionalGstinError("33ABCDE1234F1Z5")).toBeNull(); expect(optionalGstinError(" 33abcde1234f1z5 ")).toBeNull();
    for (const bad of ["33ABCDE1234F1Z", "AAABCDE1234F1Z5", "33ABCDE1234F1X5", "12345"]) expect(optionalGstinError(bad)).toMatch(/GSTIN/);
  });
  it("email syntax", () => {
    expect(optionalEmailError("")).toBeNull(); expect(optionalEmailError("name@example.com")).toBeNull();
    for (const bad of ["name", "name@", "name@example", "a b@example.com", "@example.com"]) expect(optionalEmailError(bad)).toMatch(/valid email/);
  });
  it("whitespace-only is not a value", () => expect(requiredError("   ", "Enter the name")).toBe("Enter the name"));
  it("invoice prefix rules", () => {
    for (const ok of ["INV", "SRS", "SRS/24", "A-1", "inv"]) expect(invoicePrefixError(ok)).toBeNull();
    for (const bad of ["", "  ", "IN V", "INV_", "TOOLONGPREFIX", "-INV", "INV#"]) expect(invoicePrefixError(bad)).toMatch(/1 to 10/);
  });
});

describe("invoice number example", () => {
  it("follows the prefix exactly", () => {
    expect(invoiceNumberExample("INV")).toBe("INV-000123");
    expect(invoiceNumberExample("SRS")).toBe("SRS-000123");
    expect(invoiceNumberExample("srs")).toBe("SRS-000123");
    expect(invoiceNumberExample("  SRS/24 ")).toBe("SRS/24-000123");
    expect(invoiceNumberExample("")).toBe("…-000123");
  });
});

describe("form contracts", () => {
  it("agency profile: mandatory fields are named when empty or invalid", () => {
    const bad = AgencyProfileIn.safeParse({ displayName: "  ", phone: "123", email: "x", gstin: "bad", postalCode: "12", invoicePrefix: "" });
    expect(bad.success).toBe(false);
    if (!bad.success) expect(new Set(bad.error.issues.map(i => i.path[0]))).toEqual(new Set(["displayName", "ownerName", "addressLine1", "district", "state", "phone", "email", "gstin", "postalCode", "invoicePrefix"]));
  });
  it("user form: phone must be exactly 10 digits", () => {
    const base = { role: "OFFICE_STAFF", fullName: "A Person" } as const;
    expect(UserForm.safeParse({ ...base, phone: "9876543210" }).success).toBe(true);
    for (const phone of ["987654321", "98765432101", "98765x3210"]) expect(UserForm.safeParse({ ...base, phone }).success).toBe(false);
  });
});

/* ---- the agency page: the example below the prefix follows what is typed, immediately ---- */
const profile = { legalName: "", displayName: "SRS Agency", gstin: null, addressLine1: "", addressLine2: null, locality: null, city: "", district: null, state: "", postalCode: "", countryCode: "IN", phone: "", email: "",
  invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, ownerName: "M Kumar", logoFileId: null, updatedAt: "2026-11-14T00:00:00Z" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
let puts: unknown[] = [];

beforeEach(() => {
  cleanup(); puts = [];
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: "00000000-0000-4000-8000-000000000001", fullName: "M Kumar", email: null, phone: "9865882977", role: "ADMIN", permissions: ["agency:read", "agency:write"], mustChangePassword: false } as never });
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = String(input);
    if (url.includes("/capabilities")) return json({ routeScope: true, shopLocation: true, agencyAddressDetail: true });
    if (url.includes("/agency/profile") && init?.method === "PUT") { puts.push(JSON.parse(String(init.body))); return json(profile); }
    if (url.includes("/agency/profile")) return json(profile);
    return json({}, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><AgencyPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const example = () => screen.getByTestId("invoice-preview").querySelector("code")!.textContent;

describe("agency profile page", () => {
  it("shows every business field, labels the example as an example, and keeps it in step with the prefix", async () => {
    mount();
    const prefix = await screen.findByLabelText(/Invoice number prefix/) as HTMLInputElement;
    for (const label of [/Agency name/, /Proprietor name/, /GSTIN/, /Phone number/, /Email address/, /Address line 1/, /Address line 2/, /District/, /^State/, /PIN code/, /Country/]) expect(screen.getByLabelText(label)).toBeTruthy();
    expect(screen.getByTestId("invoice-preview").textContent).toMatch(/not an issued invoice/i);
    expect(screen.queryByLabelText(/Village \/ locality/)).toBeNull(); expect(screen.queryByLabelText(/^City/)).toBeNull();
    expect(example()).toBe("INV-000123");
    fireEvent.change(prefix, { target: { value: "SRS" } }); expect(example()).toBe("SRS-000123");
    fireEvent.change(prefix, { target: { value: "" } }); expect(example()).toBe("…-000123");
    fireEvent.change(prefix, { target: { value: "abc/9" } }); expect(example()).toBe("ABC/9-000123");
  });

  it("blocks saving, shows each message next to its field, and keeps what was typed", async () => {
    mount();
    const name = await screen.findByLabelText(/Agency name/) as HTMLInputElement;
    fireEvent.change(name, { target: { value: "   " } });
    fireEvent.change(screen.getByLabelText(/Phone number/), { target: { value: "12345" } });
    fireEvent.change(screen.getByLabelText(/Email address/), { target: { value: "not-an-email" } });
    fireEvent.change(screen.getByLabelText(/GSTIN/), { target: { value: "BAD" } });
    fireEvent.change(screen.getByLabelText(/PIN code/), { target: { value: "60" } });
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    await waitFor(() => expect(screen.getByText(/Enter the agency name/)).toBeTruthy());
    expect(screen.getByText(/Enter a 10-digit mobile number/)).toBeTruthy();
    expect(screen.getByText(/valid email address/)).toBeTruthy();
    expect(screen.getByText(/valid 15-character GSTIN/)).toBeTruthy();
    expect(screen.getByText(/Enter a 6-digit PIN code/)).toBeTruthy();
    expect(puts).toHaveLength(0);                                                        // nothing was sent
    expect((screen.getByLabelText(/Phone number/) as HTMLInputElement).value).toBe("12345");   // and nothing typed was lost
  });

  it("saves valid values (GSTIN upper-cased, Address line 2 and footer sent as null)", async () => {
    mount();
    const name = await screen.findByLabelText(/Agency name/);
    await new Promise(r => setTimeout(r, 100));   // let the loaded profile finish filling the form before typing over it
    fireEvent.change(name, { target: { value: "SRS Agency" } });
    fireEvent.change(screen.getByLabelText(/Phone number/), { target: { value: "9865882977" } });
    fireEvent.change(screen.getByLabelText(/GSTIN/), { target: { value: "33abcde1234f1z5" } });
    fireEvent.change(screen.getByLabelText(/PIN code/), { target: { value: "606202" } });
    fireEvent.change(screen.getByLabelText(/Email address/), { target: { value: "a@b.in" } });
    fireEvent.change(screen.getByLabelText(/Address line 1/), { target: { value: "1 Street" } });
    fireEvent.change(screen.getByLabelText(/District/), { target: { value: "Salem" } });
    fireEvent.change(screen.getByLabelText(/^State/), { target: { value: "Tamil Nadu" } });
    fireEvent.change(screen.getByLabelText(/Invoice number prefix/), { target: { value: "srs" } });
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    await waitFor(() => expect(puts).toHaveLength(1));
    expect(puts[0]).toMatchObject({ displayName: "SRS Agency", phone: "9865882977", gstin: "33ABCDE1234F1Z5", postalCode: "606202", district: "Salem", addressLine2: null, invoiceFooter: null });
    expect(puts[0]).not.toHaveProperty("city"); expect(puts[0]).not.toHaveProperty("locality");   // not edited here: the server keeps what is stored
  });
});
