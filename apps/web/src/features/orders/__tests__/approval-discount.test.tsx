import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { discountError, fixedPresets } from "../../../lib/discount.ts";
import { ApproveDialog } from "../PreparationPanel.tsx";

// The discount part of the approval dialog. The amounts come from the (stubbed) server preview, which the stub works out from the query it receives.
const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
let gross = 540;
const calls: { url: string; method: string; body: unknown }[] = [];
const stub = () => vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
  const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
  calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined });
  if (u.startsWith("/orders/flow")) return json({ enabled: true });
  if (!u.includes("/approval-preview")) return json({});
  const q = new URLSearchParams(u.split("?")[1]), type = q.get("type")!, v = Number(q.get("value") ?? 0);
  const off = type === "PERCENT" ? Math.round(gross * v) / 100 : type === "FIXED" ? v : 0;
  return json({ subtotal: gross.toFixed(2), discountType: type === "NONE" ? null : type, discountValue: type === "NONE" ? null : String(v), discountAmount: off.toFixed(2), finalAmount: String(Math.round(gross - off)),
    defaultDiscountType: null, defaultDiscountValue: null, stock: [{ productName: "Cola", orderedPieces: 27, availablePieces: 847, enough: true, unpriced: false }] });
});
const order = { id: U(50), orderNumber: "ORD-1", orderType: "CUSTOMER_ORDER", status: "SUBMITTED" } as never;
const open = async () => {
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><ApproveDialog order={order} onClose={() => {}} /></ToastProvider></QueryClientProvider>);
  await screen.findByTestId("approval-amounts");
};
const approve = () => screen.getByRole("button", { name: "Approve order" }) as HTMLButtonElement;
const summary = () => screen.getByTestId("approval-amounts").textContent!;
const pick = (name: string) => fireEvent.click(screen.getByRole("button", { name }));
const field = () => screen.getByLabelText(/^Discount (percentage|amount)/) as HTMLInputElement;
const type = (v: string) => fireEvent.change(field(), { target: { value: v } });

beforeEach(() => { vi.setConfig({ testTimeout: 30_000 }); gross = 540; calls.length = 0; stub();
  useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Admin", email: null, phone: "1", role: "ADMIN" as never, permissions: ["order:read", "order:manage", "discount:approve"], mustChangePassword: false } }); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("discount entry rules", () => {
  it("accepts more than zero up to the limit and explains everything else", () => {
    for (const ok of ["5", "12.50", "100", ".5", " 10 "]) expect(discountError("PERCENT", ok), ok).toBeNull();
    for (const bad of ["", "0", "-5", "101", "100.01", "abc", "1e2", "1,000", "5.555", "5%", "Infinity"]) expect(discountError("PERCENT", bad), bad).not.toBeNull();
    expect(discountError("FIXED", "540", 540)).toBeNull();
    expect(discountError("FIXED", "540.01", 540)).toContain("more than the gross bill");
    for (const bad of ["0", "-1", "x"]) expect(discountError("FIXED", bad, 540), bad).not.toBeNull();
  });
  it("offers only the fixed amounts that fit in the bill", () => {
    expect(fixedPresets(540)).toEqual([50, 100, 200, 500]);
    expect(fixedPresets(1000)).toEqual([50, 100, 200, 500, 1000]);
    expect(fixedPresets(49.99)).toEqual([]);
  });
});

describe("approval dialog discount", () => {
  it("approves with no discount and asks for no value, reason or note", async () => {
    await open();
    expect(screen.queryByLabelText(/^Discount (percentage|amount)/)).toBeNull();
    expect(screen.getByLabelText("Note")).toBeTruthy();
    expect(screen.queryByText(/optional/i)).toBeNull();
    await waitFor(() => expect(approve().disabled).toBe(false));
    fireEvent.click(approve());
    await waitFor(() => expect(calls.some(c => c.method === "POST")).toBe(true));
    expect(calls.find(c => c.method === "POST")!.body).toEqual({ discount: { mode: "NONE" } });
  });

  it("each percentage button fills the field, is highlighted and updates the summary", async () => {
    await open(); pick("Percent (%)");
    expect(approve().disabled).toBe(true);
    for (const n of [5, 10, 15, 20, 25]) {
      pick(`${n}%`);
      expect(field().value).toBe(String(n));
      expect(screen.getByRole("button", { name: `${n}%` }).getAttribute("aria-pressed")).toBe("true");
      await waitFor(() => expect(summary()).toContain(`Discount (${n}%)`));
    }
    await waitFor(() => expect(summary()).toContain("405"));      // 540 less 25 percent
  });

  it("a custom percentage clears the highlight; choosing a button twice does not add up", async () => {
    await open(); pick("Percent (%)"); pick("10%"); pick("10%");
    await waitFor(() => expect(summary()).toContain("486"));
    type("7.25");
    expect(within(screen.getByRole("group", { name: "Quick percentages" })).queryAllByRole("button", { pressed: true })).toHaveLength(0);
    type("20");
    expect(screen.getByRole("button", { name: "20%" }).getAttribute("aria-pressed")).toBe("true");
    type("100");
    await waitFor(() => expect(approve().disabled).toBe(false));
    expect(screen.getByRole("row", { name: /Final payable amount/ }).textContent).toContain("0.00");
  });

  it("invalid entries show a message, keep the text as typed and block approval", async () => {
    await open(); pick("Percent (%)");
    for (const bad of ["101", "0", "-5", "abc"]) {
      type(bad);
      expect(field().value).toBe(bad);
      expect(screen.getByRole("alert").textContent).not.toBe("");
      expect(approve().disabled).toBe(true);
    }
    expect(calls.filter(c => c.url.includes("value=101") || c.url.includes("value=-5"))).toHaveLength(0);
  });

  it("fixed amounts: presets within the bill, the bill itself, and no more than the bill", async () => {
    await open(); pick("Fixed amount (₹)");
    expect(screen.queryByRole("button", { name: "₹1,000" })).toBeNull();
    for (const n of [50, 100, 200, 500]) { pick(`₹${n}`); expect(field().value).toBe(String(n)); await waitFor(() => expect(approve().disabled).toBe(false)); }
    type("540");
    await waitFor(() => expect(approve().disabled).toBe(false));
    for (const bad of ["540.01", "0", "-1"]) { type(bad); expect(approve().disabled, bad).toBe(true); }
    type("12.50");
    await waitFor(() => expect(summary()).toContain("Round off"));      // 527.50 is payable as a whole rupee
    fireEvent.click(approve());
    await waitFor(() => expect(calls.some(c => c.method === "POST")).toBe(true));
    expect(calls.find(c => c.method === "POST")!.body).toEqual({ discount: { mode: "FIXED", value: "12.50" } });
  });

  it("changing the discount type clears the value", async () => {
    await open(); pick("Percent (%)"); pick("25%"); pick("Fixed amount (₹)");
    expect(field().value).toBe("");
    expect(approve().disabled).toBe(true);
  });
});
