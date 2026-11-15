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
  const on = new Date(2025, 6, 5);   // 5 July 2025
  it("follows the prefix and the PREFIX-DD-MM-YYYY-NNN pattern", () => {
    expect(invoiceNumberExample("INV", 1, on)).toBe("INV-05-07-2025-001");
    expect(invoiceNumberExample("SRS", 12, on)).toBe("SRS-05-07-2025-012");
    expect(invoiceNumberExample("srs", 1, on)).toBe("SRS-05-07-2025-001");
    expect(invoiceNumberExample("  SRS/24 ", 1, on)).toBe("SRS/24-05-07-2025-001");
    expect(invoiceNumberExample("", 1, on)).toBe("…-05-07-2025-001");
  });
});
