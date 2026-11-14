import { useState } from "react";
import { Link } from "react-router-dom";
import { useMutation } from "@tanstack/react-query";
import { ApiError, NETWORK_MESSAGE } from "../../lib/api.ts";
import { requestPasswordRecovery } from "../../lib/recovery.ts";
import { validateIdentifier } from "../../lib/identifier.ts";
import { Button, Field } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { AuthShell } from "./AuthShell.tsx";

export function ForgotPasswordPage() {
  const [identifier, setIdentifier] = useState(""), [error, setError] = useState<string | undefined>();
  const mut = useMutation({ mutationFn: () => requestPasswordRecovery(identifier.trim()) });
  const submit = (e: React.FormEvent) => {
    e.preventDefault();
    if (mut.isPending) return;
    const msg = validateIdentifier(identifier) ?? undefined; setError(msg);
    if (!msg) mut.mutate();
  };
  const netErr = mut.error instanceof ApiError && mut.error.isNetwork;
  return (
    <AuthShell>
      <form onSubmit={submit} noValidate>
        <h1>Reset your password</h1>
        <p className="x-auth-sub">Enter the phone number or email on your account.</p>
        <div className="x-auth-fields">
          <Field label="Phone number or email" autoComplete="username" autoFocus value={identifier} disabled={mut.isPending}
            onChange={e => { setIdentifier(e.target.value); setError(undefined); }} error={error} />
        </div>
        {mut.data?.status === "not_activated" && (
          <div className="x-banner warn x-auth-banner" role="status"><Icon name="alert" /><div><b>Self-service reset is not activated yet.</b> No reset has been done and nothing was sent. Please ask your agency's administrator to set a temporary password for you; you will choose your own at your next sign-in.</div></div>
        )}
        {mut.data?.status === "sent" && <div className="x-banner success x-auth-banner" role="status"><Icon name="check" /><div>If that account exists, recovery instructions have been sent.</div></div>}
        {mut.isError && <div className="x-banner danger x-auth-banner" role="alert"><Icon name="alert" /><div>{netErr ? NETWORK_MESSAGE : "Something went wrong. Please try again."}</div></div>}
        <Button type="submit" loading={mut.isPending} block>Continue</Button>
        <div className="x-auth-or"><span /></div>
        <Link to="/sign-in" className="x-auth-back"><Icon name="chevron" />Back to sign in</Link>
      </form>
    </AuthShell>
  );
}
