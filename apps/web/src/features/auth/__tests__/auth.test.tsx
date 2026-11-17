import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { SignInPage, signInMessage } from "../SignInPage.tsx";
import { ForgotPasswordPage } from "../ForgotPasswordPage.tsx";
import { ChangePasswordPage } from "../ChangePasswordPage.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { ToastProvider } from "../../../components/ui.tsx";
import { ApiError, NETWORK_MESSAGE, networkError } from "../../../lib/api.ts";
import * as firebase from "../../../lib/firebase.ts";
import { validateIdentifier } from "../../../lib/identifier.ts";

const wrap = (ui: React.ReactNode) => render(
  <QueryClientProvider client={new QueryClient({ defaultOptions: { mutations: { retry: false } } })}><ToastProvider><MemoryRouter>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { cleanup(); vi.restoreAllMocks(); localStorage.clear(); useAuth.getState().clear(); });

describe("identifier validation", () => {
  it("accepts exactly ten digits or an email, and nothing else", () => {
    expect(validateIdentifier("9865882977")).toBeNull();
    expect(validateIdentifier("  9865882977 ")).toBeNull();
    expect(validateIdentifier("a@b.co")).toBeNull();
    expect(validateIdentifier("")).toMatch(/Enter/);
    expect(validateIdentifier("a@b")).toMatch(/valid email/);
    for (const short of ["1", "12345", "986588297"]) expect(validateIdentifier(short)).toMatch(/exactly 10 digits/);
    for (const long of ["98658829771", "986588297712", "9865882977123", "98658829771234567890"]) expect(validateIdentifier(long)).toMatch(/exactly 10 digits/);
    for (const junk of ["+919865882977", "+91 98658-82977", "98658 82977", "98658-82977", "98658abcde", "abcdefghij", "9865882977!", "(986)5882977", "٩٨٦٥٨٨٢٩٧٧", "9865882977\n9"])
      expect(validateIdentifier(junk), junk).not.toBeNull();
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
    expect((screen.getByRole("button", { name: "Sign in" }) as HTMLButtonElement).disabled).toBe(true);   // nothing valid typed yet
    fireEvent.submit(document.querySelector("form")!);                                                       // even a forced submit is checked
    expect(await screen.findByText("Enter your phone number or email")).toBeTruthy();
    expect(screen.getByText("Enter your password")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
  it("keeps Sign in disabled and explains why until the phone number is exactly ten digits", async () => {
    const f = vi.spyOn(globalThis, "fetch").mockRejectedValue(new TypeError("Failed to fetch"));
    wrap(<SignInPage />);
    const id = screen.getByLabelText("Phone number or email") as HTMLInputElement, btn = () => screen.getByRole("button", { name: "Sign in" }) as HTMLButtonElement;
    fireEvent.change(screen.getByLabelText("Password"), { target: { value: "secret-x" } });
    fireEvent.change(id, { target: { value: "98658" } });
    expect(btn().disabled).toBe(true);
    fireEvent.blur(id);
    expect(await screen.findByText("A phone number must be exactly 10 digits")).toBeTruthy();
    fireEvent.change(id, { target: { value: "98658abcde" } });
    expect(await screen.findByText(/digits only/)).toBeTruthy();
    expect(btn().disabled).toBe(true);
    fireEvent.change(id, { target: { value: "98658829771234" } });          // typing or pasting more than ten digits is cut at ten
    expect(id.value).toBe("9865882977");
    expect(btn().disabled).toBe(false);
    expect(screen.queryByText("A phone number must be exactly 10 digits")).toBeNull();
    fireEvent.change(id, { target: { value: "a@b.co" } });                  // an email address is still allowed
    expect(btn().disabled).toBe(false);
    fireEvent.submit(document.querySelector("form")!);
    fireEvent.change(id, { target: { value: "+919865882977" } });
    fireEvent.submit(document.querySelector("form")!);
    await waitFor(() => expect(f).toHaveBeenCalledTimes(1));                // only the valid email submission reached the network
    await new Promise(r => setTimeout(r, 30)); expect(f).toHaveBeenCalledTimes(1);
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
  it("Google sign-in says so when this app has no Firebase configuration, and calls no server", async () => {
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<SignInPage />);
    fireEvent.click(screen.getByRole("button", { name: /Continue with Google/ }));
    expect(await screen.findByText("Google sign-in is not set up for this app yet.")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
});

describe("Continue with Google", () => {
  const user = { id: "3f2b8c1e-5a4d-4e7b-9c6a-1d2e3f4a5b6c", fullName: "Office User", email: "o@example.com", phone: "9000000001", role: "OFFICE_STAFF", permissions: [], mustChangePassword: false };
  const ok = () => vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(JSON.stringify({ accessToken: "a".repeat(30), refreshToken: "r".repeat(40), user }), { status: 200, headers: { "Content-Type": "application/json" } }));
  const asGoogle = (impl: () => Promise<string>) => vi.spyOn(firebase, "getGoogleIdToken").mockImplementation(impl);

  it("sends the Google token to the INAIVO backend and starts an INAIVO session", async () => {
    asGoogle(async () => "firebase-id-token");
    const f = ok();
    wrap(<SignInPage />);
    fireEvent.click(screen.getByRole("button", { name: /Continue with Google/ }));
    await waitFor(() => expect(useAuth.getState().user?.role).toBe("OFFICE_STAFF"));
    const [url, init] = f.mock.calls[0]!;
    expect(String(url)).toMatch(/\/auth\/google$/);
    expect(JSON.parse((init as RequestInit).body as string)).toEqual({ idToken: "firebase-id-token" });
  });
  it("a cancelled Google window is a quiet note, not an error banner, and calls no server", async () => {
    asGoogle(async () => { throw new firebase.GoogleSignInError("cancelled", "Google sign-in was cancelled."); });
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<SignInPage />);
    fireEvent.click(screen.getByRole("button", { name: /Continue with Google/ }));
    expect(await screen.findByText("Google sign-in was cancelled.")).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
    expect(f).not.toHaveBeenCalled();
  });
  it("shows the server's reason when the Google account is not an INAIVO user, and starts no session", async () => {
    asGoogle(async () => "firebase-id-token");
    vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(JSON.stringify({ code: "GOOGLE_ACCOUNT_NOT_AUTHORIZED", message: "No INAIVO account is registered for this Google email. Ask your administrator to add it." }), { status: 403, headers: { "Content-Type": "application/json" } }));
    wrap(<SignInPage />);
    fireEvent.click(screen.getByRole("button", { name: /Continue with Google/ }));
    expect(await screen.findByText(/No INAIVO account is registered/)).toBeTruthy();
    expect(useAuth.getState().user).toBeNull();
  });
  it("maps Firebase error codes to plain messages", () => {
    expect(firebase.mapFirebaseCode("auth/popup-closed-by-user").kind).toBe("cancelled");
    expect(firebase.mapFirebaseCode("auth/popup-blocked").kind).toBe("popup_blocked");
    expect(firebase.mapFirebaseCode("auth/network-request-failed").kind).toBe("network");
    expect(firebase.mapFirebaseCode("auth/internal-error").kind).toBe("failed");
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

describe("ChangePasswordPage (first-login forced change and normal change)", () => {
  const user = { id: "00000000-0000-4000-8000-000000000001", fullName: "M Kumar", email: null, phone: "9865882977", role: "ADMIN" as const, permissions: [], mustChangePassword: true };
  const fill = (next: string) => {
    fireEvent.change(screen.getByLabelText("Current password"), { target: { value: "srs@2006" } });
    fireEvent.change(screen.getByLabelText("New password"), { target: { value: next } });
    fireEvent.change(screen.getByLabelText("Repeat new password"), { target: { value: next } });
    fireEvent.click(screen.getByRole("button", { name: "Change password" }));
  };
  const refuse = (status: number, body: object) => vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } }));
  it("a server 422 is shown on the field that failed, never as the generic message", async () => {
    useAuth.setState({ user, accessToken: "t", refreshToken: "r" });
    refuse(422, { code: "VALIDATION_ERROR", message: "Some fields are not valid", fields: [{ field: "newPassword", message: "Password must contain at least 6 characters." }] });
    wrap(<ChangePasswordPage forced />);
    fill("srs@2006");
    expect(await screen.findByText("Password must contain at least 6 characters.")).toBeTruthy();
    expect(screen.queryByText("Some fields are not valid")).toBeNull();
  });
  it("a wrong current password is shown under the current-password field", async () => {
    useAuth.setState({ user, accessToken: "t", refreshToken: "r" });
    refuse(400, { code: "WRONG_PASSWORD", message: "The current password is not correct" });
    wrap(<ChangePasswordPage forced />);
    fill("srs@2007");
    expect(await screen.findByText("The current password is not correct.")).toBeTruthy();
  });
  it("srs@2006 is accepted as the new password and sent", async () => {
    useAuth.setState({ user, accessToken: "t", refreshToken: "r" });
    const f = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 204 }));
    wrap(<ChangePasswordPage forced />);
    fireEvent.change(screen.getByLabelText("Current password"), { target: { value: "temp-pass" } });
    fireEvent.change(screen.getByLabelText("New password"), { target: { value: "srs@2006" } });
    fireEvent.change(screen.getByLabelText("Repeat new password"), { target: { value: "srs@2006" } });
    fireEvent.click(screen.getByRole("button", { name: "Change password" }));
    await waitFor(() => expect(f).toHaveBeenCalled());
    expect(JSON.parse(String((f.mock.calls[0][1] as RequestInit).body))).toEqual({ currentPassword: "temp-pass", newPassword: "srs@2006" });
  });
  it("a mismatched confirmation is shown under the confirmation field and nothing is sent", async () => {
    useAuth.setState({ user, accessToken: "t", refreshToken: "r" });
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<ChangePasswordPage forced />);
    fireEvent.change(screen.getByLabelText("Current password"), { target: { value: "temp-pass" } });
    fireEvent.change(screen.getByLabelText("New password"), { target: { value: "srs@2006" } });
    fireEvent.change(screen.getByLabelText("Repeat new password"), { target: { value: "srs@2007" } });
    fireEvent.click(screen.getByRole("button", { name: "Change password" }));
    expect(await screen.findByText("The two passwords do not match")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
  for (const forced of [true, false]) {
    it(`${forced ? "forced" : "normal"}: five characters show the agreed message and nothing is sent`, async () => {
      useAuth.setState({ user, accessToken: "t", refreshToken: "r" });
      const f = vi.spyOn(globalThis, "fetch");
      wrap(<ChangePasswordPage forced={forced} />);
      expect(screen.getByText(/At least 6 characters/)).toBeTruthy();
      fill("12345");
      expect(await screen.findByText("Password must contain at least 6 characters.")).toBeTruthy();
      expect(f).not.toHaveBeenCalled();
    });
    it(`${forced ? "forced" : "normal"}: six characters pass validation and are sent`, async () => {
      useAuth.setState({ user, accessToken: "t", refreshToken: "r" });
      const f = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 204 }));
      wrap(<ChangePasswordPage forced={forced} />);
      fill("abc123");
      await waitFor(() => expect(f).toHaveBeenCalled());
      expect(screen.queryByText("Password must contain at least 6 characters.")).toBeNull();
    });
  }
});
