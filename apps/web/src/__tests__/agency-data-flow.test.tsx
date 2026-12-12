import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { AgencyPage } from "../features/agency/AgencyPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** The complete data path for the agency profile: stored record -> API response -> form -> input -> PUT body -> stored record -> reopened form.
 *  The fake server keeps its own record and records every request, so each step is observed, not assumed. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const PRODUCTION_LIKE = { legalName: "", displayName: "SRS Agency", gstin: "33BBUPK9981Q1ZC", addressLine1: "Vayakkadhu, Mavelipalayam, Sankagiri", addressLine2: null, locality: null, city: "Sankari", district: "Salem", state: "Tamil Nadu", postalCode: "637301",
  countryCode: "IN", phone: "9865882977", email: "srsagenciesandco@gmail.com", invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", ownerName: "M Kumar", logoFileId: null, updatedAt: "2026-11-15T00:00:00Z" };

let stored: Record<string, unknown>; let requests: { method: string; url: string; body?: Record<string, unknown> }[];
let serverKnowsDistrict: boolean; let capabilities: "yes" | "missing"; let failWith: number | null;
const asAdmin = () => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: "00000000-0000-4000-8000-000000000001", fullName: "M Kumar", email: null, phone: "9865882977", role: "ADMIN", permissions: ["agency:read", "agency:write"], mustChangePassword: false } });
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><AgencyPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const input = (label: RegExp) => screen.getByLabelText(label) as HTMLInputElement;
const type = (label: RegExp, value: string) => fireEvent.change(input(label), { target: { value } });
const puts = () => requests.filter(r => r.method === "PUT" && r.url.includes("/agency/profile"));

beforeEach(() => {
  cleanup(); asAdmin(); stored = { ...PRODUCTION_LIKE }; requests = []; serverKnowsDistrict = true; capabilities = "yes"; failWith = null;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (rawInput, init) => {
    const url = String(rawInput), method = init?.method ?? "GET", body = init?.body ? JSON.parse(String(init.body)) : undefined;
    requests.push({ method, url, body });
    if (url.includes("/capabilities")) return capabilities === "yes" ? json({ routeScope: true, shopLocation: true, agencyAddressDetail: true }) : json({ code: "NOT_FOUND", message: "Not found" }, 404);
    if (url.includes("/agency/profile")) {
      if (method === "PUT") {
        if (failWith) return json({ code: "BOOM", message: "The server had a problem" }, failWith);
        const { district, city, locality, ...rest } = body;                      // an older server ignores fields it does not know
        stored = { ...stored, ...rest, ...(serverKnowsDistrict ? { district } : {}) };
        return json({ ...stored, ...(serverKnowsDistrict ? {} : { district: undefined }) });
      }
      return json(serverKnowsDistrict ? stored : { ...stored, district: undefined, locality: undefined });
    }
    return json({}, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

describe("agency profile data flow (React)", () => {
  it("hydrates every saved value, including District, from the API response", async () => {
    mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    expect(input(/Agency name/).value).toBe("SRS Agency"); expect(input(/Proprietor name/).value).toBe("M Kumar"); expect(input(/GSTIN/).value).toBe("33BBUPK9981Q1ZC");
    expect(input(/Phone number/).value).toBe("9865882977"); expect(input(/Email address/).value).toBe("srsagenciesandco@gmail.com");
    expect(input(/Address line 1/).value).toBe("Vayakkadhu, Mavelipalayam, Sankagiri"); expect(input(/Address line 2/).value).toBe("");
    expect(input(/^State/).value).toBe("Tamil Nadu"); expect(input(/PIN code/).value).toBe("637301");
    expect(input(/Invoice number prefix/).value).toBe("INV"); expect(input(/Invoice footer/).value).toBe("");
    expect(screen.getByTestId("invoice-preview").querySelector("code")!.textContent).toMatch(/^INV-\d{2}-\d{2}-\d{4}-001$/);
  });

  it("still shows the saved District when the capabilities check is unavailable", async () => {
    capabilities = "missing";
    mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
  });

  it("editing District updates the field, saves with PUT /agency/profile, and a reopened page shows it", async () => {
    const first = mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    type(/District/, "Namakkal");
    expect(input(/District/).value).toBe("Namakkal");                              // the form state follows the input
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText("Agency profile saved.")).toBeTruthy();
    expect(puts()).toHaveLength(1);
    expect(puts()[0].body).toMatchObject({ district: "Namakkal", addressLine1: "Vayakkadhu, Mavelipalayam, Sankagiri", state: "Tamil Nadu" });
    expect(puts()[0].body).not.toHaveProperty("city"); expect(puts()[0].body).not.toHaveProperty("locality");
    expect(stored.district).toBe("Namakkal"); expect(stored.city).toBe("Sankari");  // the stored city and address are untouched
    first.unmount(); mount();                                                      // "refresh the app"
    await waitFor(() => expect(input(/District/).value).toBe("Namakkal"));
    expect(input(/Address line 1/).value).toBe("Vayakkadhu, Mavelipalayam, Sankagiri");
  });

  it("saving with nothing changed keeps District and Address line 1 exactly as stored", async () => {
    mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    type(/Address line 2/, "Near the bus stand");                                  // a different field changes; the rest must not move
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText("Agency profile saved.")).toBeTruthy();
    expect(stored).toMatchObject({ district: "Salem", addressLine1: "Vayakkadhu, Mavelipalayam, Sankagiri", city: "Sankari", addressLine2: "Near the bus stand" });
  });

  it("every other field is sent, stored and shown again after a reload (incl. invoice settings)", async () => {
    const first = mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    type(/Agency name/, "SRS Agencies"); type(/Proprietor name/, "M Kumar Sr"); type(/GSTIN/, "33abcde1234f1z5"); type(/Phone number/, "9000000002"); type(/Email address/, "new@example.com");
    type(/Address line 1/, "D.No. 101, Vayakkadhu"); type(/Address line 2/, "Aiveli Village"); type(/^State/, "Tamil Nadu"); type(/PIN code/, "637302");
    type(/Invoice number prefix/, "srs"); type(/Invoice footer/, "Payment within 7 days");
    expect(screen.getByTestId("invoice-preview").querySelector("code")!.textContent).toMatch(/^SRS-\d{2}-\d{2}-\d{4}-001$/);   // live while typing
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText("Agency profile saved.")).toBeTruthy();
    expect(puts()[0].body).toMatchObject({ displayName: "SRS Agencies", ownerName: "M Kumar Sr", gstin: "33ABCDE1234F1Z5", phone: "9000000002", email: "new@example.com", addressLine1: "D.No. 101, Vayakkadhu",
      addressLine2: "Aiveli Village", state: "Tamil Nadu", postalCode: "637302", invoicePrefix: "SRS", invoiceFooter: "Payment within 7 days", currencyCode: "INR", countryCode: "IN" });
    first.unmount(); mount();
    await waitFor(() => expect(input(/Agency name/).value).toBe("SRS Agencies"));
    expect(input(/GSTIN/).value).toBe("33ABCDE1234F1Z5"); expect(input(/Phone number/).value).toBe("9000000002"); expect(input(/Address line 2/).value).toBe("Aiveli Village");
    expect(input(/Invoice number prefix/).value).toBe("SRS"); expect(input(/Invoice footer/).value).toBe("Payment within 7 days");
    expect(screen.getByTestId("invoice-preview").querySelector("code")!.textContent).toMatch(/^SRS-\d{2}-\d{2}-\d{4}-001$/);
  });

  it("UPI ID: loaded from the saved profile, edited and saved on its own, kept when other fields change, and shown again after a refresh", async () => {
    stored = { ...stored, upiId: "kumarsrs2977@oksbi" };
    const first = mount();
    await waitFor(() => expect(input(/UPI ID/).value).toBe("kumarsrs2977@oksbi"));
    type(/UPI ID/, "newname@okicici");
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText("Agency profile saved.")).toBeTruthy();
    expect(puts()).toHaveLength(1); expect(puts()[0].body).toMatchObject({ upiId: "newname@okicici", gstin: "33BBUPK9981Q1ZC", phone: "9865882977" });
    expect(stored.upiId).toBe("newname@okicici"); expect(stored.gstin).toBe("33BBUPK9981Q1ZC"); expect(stored.phone).toBe("9865882977");
    first.unmount(); mount();                                                      // "refresh the app"
    await waitFor(() => expect(input(/UPI ID/).value).toBe("newname@okicici"));
    type(/Invoice footer/, "Pay within 7 days");                                   // editing something else must not touch the UPI ID
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    await waitFor(() => expect(puts()).toHaveLength(2));
    expect(puts()[1].body).toMatchObject({ upiId: "newname@okicici", invoiceFooter: "Pay within 7 days" }); expect(stored.upiId).toBe("newname@okicici");
  });

  it("UPI payee name: loaded, saved with the UPI ID, kept when other fields change", async () => {
    stored = { ...stored, upiId: "kumarsrs2977@oksbi", upiPayeeName: "Kumar" };
    const first = mount();
    await waitFor(() => expect(input(/UPI payee name/).value).toBe("Kumar"));
    type(/UPI payee name/, "Kumar S.");
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText("Agency profile saved.")).toBeTruthy();
    expect(puts()[0].body).toMatchObject({ upiPayeeName: "Kumar S.", upiId: "kumarsrs2977@oksbi" }); expect(stored.upiPayeeName).toBe("Kumar S.");
    first.unmount(); mount();
    await waitFor(() => expect(input(/UPI payee name/).value).toBe("Kumar S."));
    type(/Invoice footer/, "Thanks"); fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    await waitFor(() => expect(puts()).toHaveLength(2)); expect(stored.upiPayeeName).toBe("Kumar S."); expect(stored.upiId).toBe("kumarsrs2977@oksbi");
  });

  it("UPI payee name: an invalid name is refused with a message and nothing is sent", async () => {
    mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    type(/UPI payee name/, "<b>");
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText(/payee name using letters/i)).toBeTruthy();
    expect(puts()).toHaveLength(0);
  });

  it("UPI ID: an invalid value is refused with a message and nothing is sent", async () => {
    mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    type(/UPI ID/, "not a upi");
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText(/valid UPI id/i)).toBeTruthy();
    expect(puts()).toHaveLength(0);
  });

  it("a failed request shows the error and NEVER the success message", async () => {
    mount();
    await waitFor(() => expect(input(/District/).value).toBe("Salem"));
    failWith = 500; type(/District/, "Namakkal");
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText(/server had a problem/i)).toBeTruthy();
    expect(screen.queryByText("Agency profile saved.")).toBeNull();
    expect(input(/District/).value).toBe("Namakkal");                              // what was typed is kept
  });

  it("a server that silently ignores District is reported as NOT saved, not as success", async () => {
    serverKnowsDistrict = false;
    mount();
    await screen.findByLabelText(/Agency name/);
    await waitFor(() => expect((screen.getByLabelText(/Agency name/) as HTMLInputElement).value).toBe("SRS Agency"));
    expect(input(/District/).value).toBe("");                                      // this is exactly what an older server makes the form show
    type(/District/, "Salem");
    type(/Address line 2/, "x");
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    expect(await screen.findByText(/District was NOT saved/)).toBeTruthy();
    expect(screen.queryByText("Agency profile saved.")).toBeNull();
  });
});

describe("agency profile shares the server record with the app header", () => {
  it("shows the whole saved profile even when the header has already loaded the same endpoint (no stripped copy is reused)", async () => {
    const { useQuery } = await import("@tanstack/react-query");
    const { api } = await import("../lib/api.ts");
    const { AgencyHeader } = await import("@inaivo/contracts");
    const client = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });   // data counts as fresh, exactly like the app after the header has loaded
    const Header = () => { useQuery({ queryKey: ["agency", "header"], queryFn: () => api("/agency/profile", {}, AgencyHeader) }); return null; };
    render(<QueryClientProvider client={client}><ToastProvider><MemoryRouter><Header /><AgencyPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
    await waitFor(() => expect(input(/GSTIN/).value).toBe("33BBUPK9981Q1ZC"));
    expect(input(/Phone number/).value).toBe("9865882977"); expect(input(/Address line 1/).value).toBe("Vayakkadhu, Mavelipalayam, Sankagiri");
  });
});
