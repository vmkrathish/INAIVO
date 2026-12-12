import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { SignInPage, signInMessage, WAKING_MESSAGE, SLOW_SIGN_IN_MS } from "../SignInPage.tsx";
import { PasswordResetRequestPage, validateResetRequest } from "../PasswordResetRequestPage.tsx";
import { ResetPasswordPage } from "../ResetPasswordPage.tsx";
import { PasswordResetRequestsPage } from "../PasswordResetRequestsPage.tsx";
import { ChangePasswordPage } from "../ChangePasswordPage.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { ToastProvider } from "../../../components/ui.tsx";
import { ApiError, NETWORK_MESSAGE, networkError } from "../../../lib/api.ts";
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
    expect(signInMessage(new ApiError(503, "x"))).toMatch(/starting up or temporarily unavailable/);
    expect(signInMessage(new ApiError(502, "x"))).toMatch(/starting up/);
    expect(signInMessage(new ApiError(504, "x"))).toMatch(/starting up/);
    expect(signInMessage(new ApiError(500, "x"))).toMatch(/ran into a problem and could not sign you in/);
  });
});

describe("SignInPage cold start", () => {
  const fill = () => {
    fireEvent.change(screen.getByLabelText("Phone number or email"), { target: { value: "9865882977" } });
    fireEvent.change(screen.getByLabelText("Password"), { target: { value: "pw-not-real" } });
  };
  it("tells a waiting person the server is waking up after ~5 s, never before, and submits only once", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: false });
    try {
      let resolve!: (r: Response) => void;
      const f = vi.spyOn(globalThis, "fetch").mockImplementation(() => new Promise<Response>(r => { resolve = r; }));
      wrap(<SignInPage />);
      fill();
      fireEvent.submit(document.querySelector("form")!);
      fireEvent.submit(document.querySelector("form")!);          // a second submit while waiting is ignored
      await vi.advanceTimersByTimeAsync(SLOW_SIGN_IN_MS - 100);
      expect(screen.queryByText(WAKING_MESSAGE)).toBeNull();
      await vi.advanceTimersByTimeAsync(200);
      expect(screen.getByText(WAKING_MESSAGE)).toBeTruthy();
      expect(f).toHaveBeenCalledTimes(1);
      resolve(new Response(JSON.stringify({ code: "UNAUTHORIZED", message: "Invalid" }), { status: 401, headers: { "Content-Type": "application/json" } }));
      await vi.advanceTimersByTimeAsync(10);
      expect(screen.queryByText(WAKING_MESSAGE)).toBeNull();      // gone once the answer is in
      expect(screen.getByText(/not correct/)).toBeTruthy();
      expect(f).toHaveBeenCalledTimes(1);                         // no automatic retry
    } finally { vi.useRealTimers(); }
  });
  it("shows the clearer message for a 500 and does not retry the login by itself", async () => {
    const f = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(JSON.stringify({ code: "INTERNAL", message: "boom" }), { status: 500, headers: { "Content-Type": "application/json" } }));
    wrap(<SignInPage />);
    fill();
    fireEvent.submit(document.querySelector("form")!);
    expect(await screen.findByText(/ran into a problem and could not sign you in/)).toBeTruthy();
    await new Promise(r => setTimeout(r, 50));
    expect(f).toHaveBeenCalledTimes(1);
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
  it("has no Google sign-in anywhere, and offers Request Password Reset instead of Forgot password", () => {
    wrap(<SignInPage />);
    expect(screen.queryByText(/google/i)).toBeNull();
    expect(screen.queryByText(/forgot password/i)).toBeNull();
    expect(screen.queryByRole("button", { name: /continue with/i })).toBeNull();
    expect(screen.getByRole("link", { name: "Request Password Reset" }).getAttribute("href")).toBe("/request-password-reset");
  });
});

const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fetched = (f: { mock: { calls: unknown[][] } }) => (f.mock.calls as [RequestInfo, RequestInit | undefined][]).map(([u, i]) => ({ url: String(u), method: i?.method ?? "GET", body: i?.body ? JSON.parse(i.body as string) : undefined }));

describe("PasswordResetRequestPage", () => {
  it("validates: one field is needed and each must be well formed", () => {
    expect(validateResetRequest("", "").form).toMatch(/registered phone number or email/);
    expect(validateResetRequest("12345", "").phone).toMatch(/10-digit/);
    expect(validateResetRequest("", "nope").email).toMatch(/valid email/);
    expect(validateResetRequest("9865882977", "")).toEqual({});
    expect(validateResetRequest("", "a@b.co")).toEqual({});
    expect(validateResetRequest("9865882977", "a@b.co")).toEqual({});
  });
  it("shows the title, description, both fields and the submit button", () => {
    wrap(<PasswordResetRequestPage />);
    expect(screen.getByRole("heading", { name: "Request Password Reset" })).toBeTruthy();
    expect(screen.getByText("Enter your registered phone number or email address. Your request will be sent to the Admin for verification.")).toBeTruthy();
    expect(screen.getByLabelText("Registered Phone Number")).toBeTruthy();
    expect(screen.getByLabelText("Registered Email Address")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Submit Reset Request" })).toBeTruthy();
  });
  it("sends nothing when empty or malformed", async () => {
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<PasswordResetRequestPage />);
    fireEvent.click(screen.getByRole("button", { name: "Submit Reset Request" }));
    expect(await screen.findByText("Enter your registered phone number or email address.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Registered Email Address"), { target: { value: "bad" } });
    fireEvent.click(screen.getByRole("button", { name: "Submit Reset Request" }));
    expect(await screen.findByText("Enter a valid email address")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
  it("submits a phone number and shows only the generic confirmation", async () => {
    const f = vi.spyOn(globalThis, "fetch").mockResolvedValue(json(202, { message: "Your password reset request has been submitted successfully. Please contact your Admin if you need further assistance." }));
    wrap(<PasswordResetRequestPage />);
    fireEvent.change(screen.getByLabelText("Registered Phone Number"), { target: { value: "9865882977" } });
    fireEvent.click(screen.getByRole("button", { name: "Submit Reset Request" }));
    expect(await screen.findByText("Your password reset request has been submitted successfully. Please contact your Admin if you need further assistance.")).toBeTruthy();
    const calls = fetched(f);
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toMatch(/\/auth\/password-reset-requests$/);
    expect(calls[0].method).toBe("POST");
    expect(calls[0].body).toEqual({ phone: "9865882977" });
  });
  it("submits an email, and both fields together", async () => {
    const f = vi.spyOn(globalThis, "fetch").mockResolvedValue(json(202, { message: "ok" }));
    wrap(<PasswordResetRequestPage />);
    fireEvent.change(screen.getByLabelText("Registered Phone Number"), { target: { value: "9865882977" } });
    fireEvent.change(screen.getByLabelText("Registered Email Address"), { target: { value: "a@b.co" } });
    fireEvent.click(screen.getByRole("button", { name: "Submit Reset Request" }));
    await waitFor(() => expect(fetched(f)).toHaveLength(1));
    expect(fetched(f)[0].body).toEqual({ phone: "9865882977", email: "a@b.co" });
  });
  it("tells the person to wait when rate limited, without any account information", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(json(429, { code: "RATE_LIMITED", message: "Too many requests. Please wait and try again." }));
    wrap(<PasswordResetRequestPage />);
    fireEvent.change(screen.getByLabelText("Registered Phone Number"), { target: { value: "9865882977" } });
    fireEvent.click(screen.getByRole("button", { name: "Submit Reset Request" }));
    expect(await screen.findByText(/Too many requests/)).toBeTruthy();
  });
});

describe("ResetPasswordPage", () => {
  const fillIn = (pw2 = "My-Own-Secret-77") => {
    fireEvent.change(screen.getByLabelText("Phone number or email"), { target: { value: "9865882977" } });
    fireEvent.change(screen.getByLabelText("Reset code"), { target: { value: "ABCD-EFGH" } });
    fireEvent.change(screen.getByLabelText("New password"), { target: { value: "My-Own-Secret-77" } });
    fireEvent.change(screen.getByLabelText("Confirm new password"), { target: { value: pw2 } });
    fireEvent.click(screen.getByRole("button", { name: "Change password" }));
  };
  it("refuses mismatched passwords without calling the server", async () => {
    const f = vi.spyOn(globalThis, "fetch");
    wrap(<ResetPasswordPage />);
    fillIn("different");
    expect(await screen.findByText("The two passwords do not match")).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
  it("completes the reset and sends the person to sign in", async () => {
    const f = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 204 }));
    wrap(<ResetPasswordPage />);
    fillIn();
    expect(await screen.findByText(/Your password has been changed/)).toBeTruthy();
    expect(fetched(f)[0].body).toEqual({ identifier: "9865882977", code: "ABCD-EFGH", newPassword: "My-Own-Secret-77" });
  });
  it("shows the server's message for a bad or expired code and stays on the form", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(json(400, { code: "INVALID_RESET_CODE", message: "That reset code is not valid or has expired. Ask your Admin for a new one." }));
    wrap(<ResetPasswordPage />);
    fillIn();
    expect(await screen.findByText(/not valid or has expired/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Change password" })).toBeTruthy();
  });
});

describe("PasswordResetRequestsPage (admin)", () => {
  const row = { id: "r1", status: "PENDING", requestedAt: "2026-11-23T10:00:00Z", requestedPhone: "9865882977", requestedEmail: null, userId: "u1", fullName: "Sales Person", role: "SALESMAN", phone: "9865882977", email: null, codeActive: false };
  const server = () => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
    const url = String(u), method = init?.method ?? "GET";
    if (url.includes("/password-reset-requests/r1/approve")) return json(200, { requestId: "r1", code: "ABCD-2345", expiresAt: "2026-11-23T10:30:00Z", validMinutes: 30 });
    if (url.includes("/password-reset-requests/r1/reject")) return new Response(null, { status: 204 });
    if (url.includes("/password-reset-requests") && method === "GET") return json(200, [row]);
    return json(404, { code: "NOT_FOUND", message: "x" });
  });
  it("lists pending requests with contact details, status and Approve / Reject", async () => {
    server();
    wrap(<PasswordResetRequestsPage />);
    expect(await screen.findByText("Sales Person")).toBeTruthy();
    expect(screen.getAllByText("9865882977").length).toBeGreaterThan(0);
    expect(screen.getAllByText("Pending").length).toBeGreaterThan(1);   // the filter button and the row's status badge
    expect(screen.getByRole("button", { name: "Approve" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Reject" })).toBeTruthy();
  });
  it("asks for confirmation before approving, then shows the one-time code (never a password)", async () => {
    const f = server();
    wrap(<PasswordResetRequestsPage />);
    fireEvent.click(await screen.findByRole("button", { name: "Approve" }));
    expect(fetched(f).some(c => c.url.includes("/approve"))).toBe(false);          // nothing is sent until confirmed
    expect(screen.getByText(/Their password is not changed until they use the code/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Admin notes (optional)"), { target: { value: "called back on the registered number" } });
    fireEvent.click(screen.getByRole("button", { name: "Approve and issue code" }));
    expect(await screen.findByText("ABCD-2345")).toBeTruthy();
    expect(screen.getByText(/shown only once/)).toBeTruthy();
    expect(fetched(f).find(c => c.url.includes("/approve"))!.body).toEqual({ adminNotes: "called back on the registered number" });
  });
  it("asks for confirmation before rejecting", async () => {
    const f = server();
    wrap(<PasswordResetRequestsPage />);
    fireEvent.click(await screen.findByRole("button", { name: "Reject" }));
    expect(fetched(f).some(c => c.url.includes("/reject"))).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "Reject request" }));
    await waitFor(() => expect(fetched(f).some(c => c.url.includes("/r1/reject") && c.method === "POST")).toBe(true));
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
