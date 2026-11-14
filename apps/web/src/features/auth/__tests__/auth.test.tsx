import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { SignInPage, signInMessage } from "../SignInPage.tsx";
import { ForgotPasswordPage } from "../ForgotPasswordPage.tsx";
import { ToastProvider } from "../../../components/ui.tsx";
import { ApiError, NETWORK_MESSAGE, networkError } from "../../../lib/api.ts";
import { validateIdentifier } from "../../../lib/identifier.ts";

const wrap = (ui: React.ReactNode) => render(
  <QueryClientProvider client={new QueryClient({ defaultOptions: { mutations: { retry: false } } })}><ToastProvider><MemoryRouter>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { cleanup(); vi.restoreAllMocks(); localStorage.clear(); });

describe("identifier validation", () => {
  it("accepts phone and email, rejects junk", () => {
    expect(validateIdentifier("9865882977")).toBeNull();
    expect(validateIdentifier("+91 98658-82977")).toBeNull();
    expect(validateIdentifier("a@b.co")).toBeNull();
    expect(validateIdentifier("")).toMatch(/Enter/);
    expect(validateIdentifier("12345")).toMatch(/10-digit/);
    expect(validateIdentifier("a@b")).toMatch(/valid email/);
  });
});

describe("sign-in messages", () => {
  it("distinguishes wrong password from an unreachable server", () => {
    expect(signInMessage(new ApiError(401, "x"))).toMatch(/not correct/);
    expect(signInMessage(networkError())).toBe(NETWORK_MESSAGE);
    expect(signInMessage(new ApiError(503, "x"))).toMatch(/server had a problem/);
  });
});

describe("SignInPage", () => {
  it("shows the tagline under the brand, masks the password and toggles it", () => {
    wrap(<SignInPage />);
    expect(screen.getByText("Trade Smarter. Grow Together.")).toBeTruthy();
    const pw = screen.getByLabelText("Password") as HTMLInputElement;
    expect(pw.type).toBe("password");
    fireEvent.click(screen.getByRole("button", { name: "Show password" }));
    expect(pw.type).toBe("text");
    fireEvent.click(screen.getByRole("button", { name: "Hide password" }));
    expect(pw.type).toBe("password");
  });
  it("validates before calling the server", async () => {
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<SignInPage />);
    fireEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByText("Enter your phone number or email")).toBeTruthy();
    expect(screen.getByText("Enter your password")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
  it("shows the unreachable message with Retry, and keeps what was typed", async () => {
    vi.spyOn(globalThis, "fetch").mockRejectedValue(new TypeError("Failed to fetch"));
    wrap(<SignInPage />);
    fireEvent.change(screen.getByLabelText("Phone number or email"), { target: { value: "9865882977" } });
    fireEvent.change(screen.getByLabelText("Password"), { target: { value: "secret-x" } });
    fireEvent.click(screen.getByRole("button", { name: "Sign in" }));
    expect(await screen.findByText(new RegExp(NETWORK_MESSAGE.slice(0, 30)))).toBeTruthy();
    expect(screen.getByRole("button", { name: "Retry" })).toBeTruthy();
    expect((screen.getByLabelText("Phone number or email") as HTMLInputElement).value).toBe("9865882977");
  });
  it("Google button only says it is coming soon and calls no server", async () => {
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<SignInPage />);
    fireEvent.click(screen.getByRole("button", { name: /Continue with Google/ }));
    expect(await screen.findByText("Google sign-in is coming soon.")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
});

describe("ForgotPasswordPage", () => {
  it("validates, then honestly reports it is not activated without calling the server", async () => {
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<ForgotPasswordPage />);
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    expect(await screen.findByText("Enter your phone number or email")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Phone number or email"), { target: { value: "9865882977" } });
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    await waitFor(() => expect(screen.getByText(/not activated yet/)).toBeTruthy());
    expect(f).not.toHaveBeenCalled();
  });
});
