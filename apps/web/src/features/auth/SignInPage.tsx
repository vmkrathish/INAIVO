import { useState } from "react";
import { Link, Navigate, useNavigate } from "react-router-dom";
import { useMutation } from "@tanstack/react-query";
import { LoginResponse } from "@inaivo/contracts";
import { api, ApiError, NETWORK_MESSAGE } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { markSessionVerified } from "../../lib/session.ts";
import { validateIdentifier } from "../../lib/identifier.ts";
import { Button, Field, PasswordField } from "../../components/ui.tsx";
import { getGoogleIdToken, GoogleSignInError } from "../../lib/firebase.ts";
import { GoogleButton } from "../../components/GoogleButton.tsx";
import { Icon } from "../../components/Icon.tsx";
import { AuthShell } from "./AuthShell.tsx";

export function signInMessage(err: unknown): string {
  if (err instanceof ApiError) {
    if (err.isNetwork) return NETWORK_MESSAGE;
    if (err.status === 401) return "That phone number, email or password is not correct.";
    if (err.status === 429) return err.message;
    if (err.status >= 500) return "The INAIVO server had a problem. Please try again in a moment.";
    return err.message;
  }
  return "Something went wrong. Please try again.";
}

export function googleMessage(err: unknown): string {
  if (err instanceof GoogleSignInError) return err.message;
  if (err instanceof ApiError) {
    if (err.isNetwork) return NETWORK_MESSAGE;
    if (err.status === 503) return err.message;                  // not set up / Google unreachable: the server says which
    if (err.status === 401) return "The Google sign-in could not be verified. Please try again.";
    if (err.status >= 500) return "The INAIVO server had a problem. Please try again in a moment.";
    return err.message;                                          // not authorized, inactive, linked to another Google account...
  }
  return "Google sign-in did not complete. Please try again.";
}

export function SignInPage() {
  const [identifier, setIdentifier] = useState(""), [password, setPassword] = useState("");
  const [errors, setErrors] = useState<{ identifier?: string; password?: string }>({}), [touched, setTouched] = useState(false);
  const idProblem = identifier.trim() ? validateIdentifier(identifier) : null;
  const token = useAuth(s => s.accessToken), setSession = useAuth(s => s.setSession), navigate = useNavigate();
  const mut = useMutation({
    mutationFn: () => api("/auth/login", { method: "POST", body: JSON.stringify({ identifier: identifier.trim(), password }) }, LoginResponse),
    onSuccess: (data) => { setPassword(""); markSessionVerified(); setSession(data); navigate(data.user.mustChangePassword ? "/change-password" : "/", { replace: true }); },
  });
  const google = useMutation({
    mutationFn: async () => {
      const idToken = await getGoogleIdToken();
      return api("/auth/google", { method: "POST", body: JSON.stringify({ idToken }) }, LoginResponse);
    },
    onSuccess: (data) => { markSessionVerified(); setSession(data); navigate(data.user.mustChangePassword ? "/change-password" : "/", { replace: true }); },
  });
  const cancelled = google.error instanceof GoogleSignInError && google.error.kind === "cancelled";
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
          <div className="x-auth-row"><Link to="/forgot-password">Forgot password?</Link></div>
        </div>
        {mut.isError && (
          <div className="x-banner danger x-auth-banner" role="alert"><Icon name={offline ? "refresh" : "alert"} /><div>{signInMessage(mut.error)}{offline && <> <button type="button" className="x-linkbtn" onClick={() => mut.mutate()}>Retry</button></>}</div></div>
        )}
        {google.isError && !cancelled && <div className="x-banner danger x-auth-banner" role="alert"><Icon name="alert" /><div>{googleMessage(google.error)}</div></div>}
        {cancelled && <p className="x-auth-sub" role="status">{googleMessage(google.error)}</p>}
        <Button type="submit" loading={mut.isPending} disabled={google.isPending || validateIdentifier(identifier) !== null} block>{mut.isPending ? "Signing in" : "Sign in"}</Button>
        <div className="x-auth-or"><span>or</span></div>
        <GoogleButton onClick={() => { if (!google.isPending && !mut.isPending) google.mutate(); }} loading={google.isPending} disabled={mut.isPending} />
      </form>
    </AuthShell>
  );
}
