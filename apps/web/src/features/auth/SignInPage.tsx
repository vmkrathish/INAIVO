import { useEffect, useState } from "react";
import { Link, Navigate, useNavigate } from "react-router-dom";
import { useMutation } from "@tanstack/react-query";
import { LoginResponse } from "@inaivo/contracts";
import { api, ApiError, NETWORK_MESSAGE } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { markSessionVerified } from "../../lib/session.ts";
import { validateIdentifier } from "../../lib/identifier.ts";
import { Button, Field, PasswordField } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { AuthShell } from "./AuthShell.tsx";

export function signInMessage(err: unknown): string {
  if (err instanceof ApiError) {
    if (err.isNetwork) return NETWORK_MESSAGE;
    if (err.status === 401) return "That phone number, email or password is not correct.";
    if (err.status === 429) return err.message;
    if (err.status === 502 || err.status === 503 || err.status === 504) return "The INAIVO server is starting up or temporarily unavailable. Please wait about a minute and try again.";
    if (err.status >= 500) return "The INAIVO server ran into a problem and could not sign you in. Your details were not the cause. Please try again in a minute; if it keeps happening, tell your administrator.";
    return err.message;
  }
  return "Something went wrong. Please try again.";
}

/** How long a sign-in may wait before the person is told the free-plan server is probably waking up. */
export const SLOW_SIGN_IN_MS = 5_000;
export const WAKING_MESSAGE = "Server is waking up. This may take up to a minute.";

export function SignInPage() {
  const [identifier, setIdentifier] = useState(""), [password, setPassword] = useState("");
  const [errors, setErrors] = useState<{ identifier?: string; password?: string }>({}), [touched, setTouched] = useState(false);
  const idProblem = identifier.trim() ? validateIdentifier(identifier) : null;
  const token = useAuth(s => s.accessToken), setSession = useAuth(s => s.setSession), navigate = useNavigate();
  const mut = useMutation({
    mutationFn: () => api("/auth/login", { method: "POST", body: JSON.stringify({ identifier: identifier.trim(), password }) }, LoginResponse),
    onSuccess: (data) => { setPassword(""); markSessionVerified(); setSession(data); navigate(data.user.mustChangePassword ? "/change-password" : "/", { replace: true }); },
  });
  const [slow, setSlow] = useState(false);
  useEffect(() => {
    if (!mut.isPending) { setSlow(false); return; }
    const t = setTimeout(() => setSlow(true), SLOW_SIGN_IN_MS);
    return () => clearTimeout(t);
  }, [mut.isPending]);
  if (token && useAuth.getState().user) return <Navigate to="/" replace />;
  const submit = (e: React.FormEvent) => {
    e.preventDefault();
    if (mut.isPending) return;  // no duplicate submissions
    const next = { identifier: validateIdentifier(identifier) ?? undefined, password: password ? undefined : "Enter your password" };
    setErrors(next);
    if (!next.identifier && !next.password) mut.mutate();
  };
  const offline = mut.error instanceof ApiError && mut.error.isNetwork;
  return (
    <AuthShell>
      <form onSubmit={submit} noValidate aria-busy={mut.isPending}>
        <h1>Sign in</h1>
        <p className="x-auth-sub">Use the phone number or email your administrator registered.</p>
        <div className="x-auth-fields">
          <Field label="Phone number or email" autoComplete="username" inputMode="text" autoFocus value={identifier} disabled={mut.isPending} onBlur={() => setTouched(true)}
            onChange={e => { const v = e.target.value; setIdentifier(/^[0-9]+$/.test(v) ? v.slice(0, 10) : v); if (errors.identifier) setErrors(s => ({ ...s, identifier: undefined })); }} error={errors.identifier ?? (touched || /[^0-9@\s]/.test(identifier) ? idProblem ?? undefined : undefined)} />
          <PasswordField label="Password" autoComplete="current-password" value={password} disabled={mut.isPending}
            onChange={e => { setPassword(e.target.value); if (errors.password) setErrors(s => ({ ...s, password: undefined })); }} error={errors.password} />
          <div className="x-auth-row"><Link to="/request-password-reset">Request Password Reset</Link></div>
        </div>
        {mut.isPending && slow && (
          <div className="x-banner info x-auth-banner" role="status"><Icon name="refresh" /><div>{WAKING_MESSAGE}</div></div>
        )}
        {mut.isError && (
          <div className="x-banner danger x-auth-banner" role="alert"><Icon name={offline ? "refresh" : "alert"} /><div>{signInMessage(mut.error)}{offline && <> <button type="button" className="x-linkbtn" onClick={() => mut.mutate()}>Retry</button></>}</div></div>
        )}
        <Button type="submit" loading={mut.isPending} disabled={validateIdentifier(identifier) !== null} block>{mut.isPending ? "Signing in" : "Sign in"}</Button>
        <div className="x-auth-legal"><Link to="/privacy-policy">Privacy Policy</Link></div>
      </form>
    </AuthShell>
  );
}
