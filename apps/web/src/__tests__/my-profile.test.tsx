import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MyProfilePage } from "../features/auth/MyProfilePage.tsx";
import { AgencyPage } from "../features/agency/AgencyPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const me = { id: "00000000-0000-4000-8000-000000000001", fullName: "M Kumar", email: "kumar@example.com", phone: "9865882977", role: "ADMIN" as const, permissions: ["agency:write"], mustChangePassword: false };
const mount = (ui: JSX.Element) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { cleanup(); useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: me }); });
afterEach(() => vi.restoreAllMocks());

describe("My profile", () => {
  it("loads the saved values, saves a name change and refreshes the header user", async () => {
    const patches: Record<string, unknown>[] = [];
    let current = { ...me };
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      if (init?.method === "PATCH") { const b = JSON.parse(String(init.body)); patches.push(b); current = { ...current, fullName: b.fullName }; return json(current); }
      return json(current);
    });
    mount(<MyProfilePage />);
    const name = (await screen.findByLabelText(/Full name/)) as HTMLInputElement;
    await waitFor(() => expect((screen.getByLabelText(/Email address/) as HTMLInputElement).value).toBe("kumar@example.com"));
    await new Promise(r => setTimeout(r, 50));                                    // the saved values have replaced the cached ones
    expect((screen.getByLabelText(/Phone number/) as HTMLInputElement).value).toBe("9865882977");
    expect((screen.getByLabelText(/Email address/) as HTMLInputElement).value).toBe("kumar@example.com");
    expect(screen.queryByLabelText(/Current password/)).toBeNull();               // not needed for a name change
    fireEvent.change(name, { target: { value: "Kumar M" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(patches.length).toBe(1));
    expect(patches[0]).toMatchObject({ fullName: "Kumar M", phone: "9865882977", email: "kumar@example.com" });
    expect(patches[0]).not.toHaveProperty("role");
    await waitFor(() => expect(useAuth.getState().user?.fullName).toBe("Kumar M"));
  });

  it("changing the phone asks for the current password and validates 10 digits", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json(me));
    mount(<MyProfilePage />);
    const phone = (await screen.findByLabelText(/Phone number/)) as HTMLInputElement;
    await waitFor(() => expect(phone.value).toBe("9865882977"));
    await new Promise(r => setTimeout(r, 50));
    fireEvent.change(phone, { target: { value: "12345" } });
    expect(await screen.findByLabelText(/Current password/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    expect(await screen.findByText(/10-digit/)).toBeTruthy();
  });

  it("shows a server error on the field it belongs to", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async (_i, init) => init?.method === "PATCH" ? json({ code: "WRONG_PASSWORD", message: "The current password is not correct" }, 400) : json(me));
    mount(<MyProfilePage />);
    const phone = (await screen.findByLabelText(/Phone number/)) as HTMLInputElement;
    await waitFor(() => expect(phone.value).toBe("9865882977"));
    // the form can still be resetting from the profile it just loaded, which would discard this edit: repeat it until the Current password field (shown for a changed phone) appears
    await waitFor(() => { fireEvent.change(phone, { target: { value: "9000000001" } }); expect(screen.getByLabelText(/Current password/)).toBeTruthy(); }, { timeout: 4000 });
    fireEvent.change(screen.getByLabelText(/Current password/), { target: { value: "nope-nope" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    expect(await screen.findByText("The current password is not correct", {}, { timeout: 4000 })).toBeTruthy();
  });
});

describe("Agency profile placeholders", () => {
  it("has no fake GSTIN example or 'pending database update' wording", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => String(input).includes("capabilities") ? json({ agencyAddressDetail: false }) : json({ legalName: "", displayName: "SRS Agency", gstin: null, addressLine1: "", addressLine2: null, locality: null, city: "", district: null, state: "", postalCode: "", countryCode: "IN", phone: "", email: "", invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, ownerName: "M Kumar", logoFileId: null, updatedAt: "2026-11-14T00:00:00Z" }));
    const { container } = mount(<AgencyPage />);
    await screen.findByDisplayValue("SRS Agency");
    const gstin = screen.getByLabelText(/GSTIN/) as HTMLInputElement;
    expect(gstin.placeholder).toBe("Enter GSTIN");
    expect(container.innerHTML).not.toContain("33ABCDE1234F1Z5");
    expect(container.textContent).not.toMatch(/pending database update|one-time database update|Available after/i);
  });
});
