import { useState } from "react";
import { Link } from "react-router-dom";
import { useMutation } from "@tanstack/react-query";
import { z } from "zod";
import { api, ApiError, NETWORK_MESSAGE } from "../../lib/api.ts";
import { Button, Field } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { AuthShell } from "./AuthShell.tsx";

export const RESET_SUBMITTED = "Your password reset request has been submitted successfully. Please contact your Admin if you need further assistance.";
const Submitted = z.object({ message: z.string() });

/** Both optional, but at least one is needed; a value that is given must be well formed. Returns the problem per field. */
export function validateResetRequest(phone: string, email: string): { phone?: string; email?: string; form?: string } {
  const p = phone.trim(), e = email.trim(), out: { phone?: string; email?: string; form?: string } = {};
  if (!p && !e) return { form: "Enter your registered phone number or email address." };
  if (p && !/^[0-9]{10}$/.test(p)) out.phone = "Enter a 10-digit phone number (digits only)";
  if (e && !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(e)) out.email = "Enter a valid email address";
  return out;
}

/** Public. The answer is always the same generic confirmation: the page never says whether an account exists. It cannot change a password. */
export function PasswordResetRequestPage() {
  const [phone, setPhone] = useState(""), [email, setEmail] = useState("");
  const [errors, setErrors] = useState<{ phone?: string; email?: string; form?: string }>({});
  const mut = useMutation({
    mutationFn: () => api("/auth/password-reset-requests", { method: "POST", body: JSON.stringify({ ...(phone.trim() ? { phone: phone.trim() } : {}), ...(email.trim() ? { email: email.trim() } : {}) }) }, Submitted),
  });
  const submit = (e: React.FormEvent) => {
    e.preventDefault();
    if (mut.isPending) return;
    const next = validateResetRequest(phone, email);
    setErrors(next);
    if (!next.phone && !next.email && !next.form) mut.mutate();
  };
  const netErr = mut.error instanceof ApiError && mut.error.isNetwork;
  const rateLimited = mut.error instanceof ApiError && mut.error.status === 429;
  if (mut.isSuccess) {
    return (
      <AuthShell>
        <h1>Request Password Reset</h1>
        <div className="x-banner success x-auth-banner" role="status"><Icon name="check" /><div>{RESET_SUBMITTED}</div></div>
        <Link to="/sign-in" className="x-auth-back"><Icon name="chevron" />Back to sign in</Link>
      </AuthShell>
    );
  }
  return (
    <AuthShell>
      <form onSubmit={submit} noValidate aria-busy={mut.isPending}>
        <h1>Request Password Reset</h1>
        <p className="x-auth-sub">Enter your registered phone number or email address. Your request will be sent to the Admin for verification.</p>
        <div className="x-auth-fields">
          <Field label="Registered Phone Number" autoComplete="tel" inputMode="numeric" autoFocus value={phone} disabled={mut.isPending}
            onChange={e => { setPhone(e.target.value.replace(/[^0-9]/g, "").slice(0, 10)); setErrors(s => ({ ...s, phone: undefined, form: undefined })); }} error={errors.phone} />
          <Field label="Registered Email Address" type="email" autoComplete="email" value={email} disabled={mut.isPending}
            onChange={e => { setEmail(e.target.value); setErrors(s => ({ ...s, email: undefined, form: undefined })); }} error={errors.email} help="Either one is enough." />
        </div>
        {errors.form && <div className="x-banner danger x-auth-banner" role="alert"><Icon name="alert" /><div>{errors.form}</div></div>}
        {mut.isError && <div className="x-banner danger x-auth-banner" role="alert"><Icon name="alert" /><div>{netErr ? NETWORK_MESSAGE : rateLimited ? "Too many requests. Please wait a few minutes and try again." : "Something went wrong. Please try again."}</div></div>}
        <Button type="submit" loading={mut.isPending} block>Submit Reset Request</Button>
        <div className="x-auth-or"><span /></div>
        <Link to="/reset-password" className="x-auth-back">I have a reset code from my Admin</Link>
        <Link to="/sign-in" className="x-auth-back"><Icon name="chevron" />Back to sign in</Link>
      </form>
    </AuthShell>
  );
}
