import { useState } from "react";
import { Link } from "react-router-dom";
import { useMutation } from "@tanstack/react-query";
import { apiVoid, ApiError, NETWORK_MESSAGE } from "../../lib/api.ts";
import { validateIdentifier } from "../../lib/identifier.ts";
import { Button, Field, PasswordField } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { AuthShell } from "./AuthShell.tsx";

/** The person enters the one-time code their Admin gave them (after approving the request) and chooses their OWN new password. */
export function ResetPasswordPage() {
  const [identifier, setIdentifier] = useState(""), [code, setCode] = useState(""), [pw, setPw] = useState(""), [pw2, setPw2] = useState("");
  const [errors, setErrors] = useState<Record<string, string | undefined>>({});
  const mut = useMutation({ mutationFn: () => apiVoid("/auth/password-reset/complete", { method: "POST", body: JSON.stringify({ identifier: identifier.trim(), code: code.trim(), newPassword: pw }) }) });
  const submit = (e: React.FormEvent) => {
    e.preventDefault();
    if (mut.isPending) return;
    const next = {
      identifier: validateIdentifier(identifier) ?? undefined,
      code: code.replace(/[^A-Za-z0-9]/g, "").length < 6 ? "Enter the reset code from your Admin" : undefined,
      pw: pw.length < 6 ? "Use at least 6 characters" : undefined,
      pw2: pw2 !== pw ? "The two passwords do not match" : undefined,
    };
    setErrors(next);
    if (!Object.values(next).some(Boolean)) mut.mutate();
  };
  const message = (err: unknown) => err instanceof ApiError ? (err.isNetwork ? NETWORK_MESSAGE : err.status === 429 ? err.message : err.status >= 500 ? "The INAIVO server had a problem. Please try again in a moment." : err.message) : "Something went wrong. Please try again.";
  if (mut.isSuccess) {
    return (
      <AuthShell>
        <h1>Password changed</h1>
        <div className="x-banner success x-auth-banner" role="status"><Icon name="check" /><div>Your password has been changed. Sign in with your new password.</div></div>
        <Link to="/sign-in" className="x-auth-back"><Icon name="chevron" />Go to sign in</Link>
      </AuthShell>
    );
  }
  return (
    <AuthShell>
      <form onSubmit={submit} noValidate aria-busy={mut.isPending}>
        <h1>Set a new password</h1>
        <p className="x-auth-sub">Enter the reset code your Admin gave you, then choose your own new password. The code works once and expires after 30 minutes.</p>
        <div className="x-auth-fields">
          <Field label="Phone number or email" autoComplete="username" autoFocus value={identifier} disabled={mut.isPending} onChange={e => { setIdentifier(e.target.value); setErrors(s => ({ ...s, identifier: undefined })); }} error={errors.identifier} />
          <Field label="Reset code" autoComplete="one-time-code" autoCapitalize="characters" value={code} disabled={mut.isPending} onChange={e => { setCode(e.target.value.toUpperCase().slice(0, 12)); setErrors(s => ({ ...s, code: undefined })); }} error={errors.code} />
          <PasswordField label="New password" autoComplete="new-password" value={pw} disabled={mut.isPending} onChange={e => { setPw(e.target.value); setErrors(s => ({ ...s, pw: undefined })); }} error={errors.pw} />
          <PasswordField label="Confirm new password" autoComplete="new-password" value={pw2} disabled={mut.isPending} onChange={e => { setPw2(e.target.value); setErrors(s => ({ ...s, pw2: undefined })); }} error={errors.pw2} />
        </div>
        {mut.isError && <div className="x-banner danger x-auth-banner" role="alert"><Icon name="alert" /><div>{message(mut.error)}</div></div>}
        <Button type="submit" loading={mut.isPending} block>Change password</Button>
        <div className="x-auth-or"><span /></div>
        <Link to="/sign-in" className="x-auth-back"><Icon name="chevron" />Back to sign in</Link>
      </form>
    </AuthShell>
  );
}
