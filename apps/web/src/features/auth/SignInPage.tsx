import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation } from "@tanstack/react-query";
import { Navigate, useNavigate } from "react-router-dom";
import { LoginRequest, LoginResponse } from "@inaivo/contracts";
import type { z } from "zod";
import { api, ApiError } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { Button, Field } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";

type FormValues = z.infer<typeof LoginRequest>;

export function SignInPage() {
  const { register, handleSubmit, formState: { errors } } = useForm<FormValues>({ resolver: zodResolver(LoginRequest) });
  const token = useAuth(s => s.accessToken), setSession = useAuth(s => s.setSession), navigate = useNavigate();
  const mut = useMutation({
    mutationFn: (v: FormValues) => api("/auth/login", { method: "POST", body: JSON.stringify(v) }, LoginResponse),
    onSuccess: (data) => { setSession(data); navigate(data.user.mustChangePassword ? "/change-password" : "/", { replace: true }); },
  });
  if (token && useAuth.getState().user) return <Navigate to="/" replace />;
  const err = mut.error as ApiError | null;
  return (
    <div className="x-auth">
      <section className="x-auth-pitch">
        <div className="x-auth-logo"><img src="/brand/inaivo-logo-128.png" alt="INAIVO logo" width={56} height={56} /><b>INAIVO</b></div>
        <div>
          <h1>Trade Smarter. Grow Together.</h1>
          <p style={{ marginTop: 18 }}>Distribution, billing and stock for your agency, your office, your salesmen and the shops you supply, in one place.</p>
          <ul><li><Icon name="shield" />Every action is checked by the server and the database</li><li><Icon name="package" />Approved catalogue with exact case and piece pricing</li><li><Icon name="users" />Office staff, salesmen and customers, each with their own access</li></ul>
        </div>
        <div style={{ fontSize: 12.5, color: "#86a98a" }}>Accounts are created by your agency's administrator.</div>
      </section>
      <section className="x-auth-pane">
        <form className="x-auth-form" onSubmit={handleSubmit(v => mut.mutate(v))} noValidate>
          <div><h2>Sign in</h2><p className="muted" style={{ margin: "6px 0 0" }}>Use the phone number or email your administrator registered.</p></div>
          <Field label="Phone number or email" autoComplete="username" autoFocus {...register("identifier")} error={errors.identifier?.message} />
          <Field label="Password" type="password" autoComplete="current-password" {...register("password")} error={errors.password?.message} />
          {err && <div className="x-banner danger" role="alert" style={{ margin: 0 }}><Icon name="alert" /><div>{err.status === 429 ? err.message : err.status === 401 ? "That phone number, email or password is not correct." : err.status >= 500 || !err.status ? "The server could not be reached. Please try again." : err.message}</div></div>}
          <Button type="submit" loading={mut.isPending} block>Sign in</Button>
        </form>
      </section>
    </div>
  );
}
