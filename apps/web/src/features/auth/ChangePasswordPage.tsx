import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation } from "@tanstack/react-query";
import { useNavigate } from "react-router-dom";
import { z } from "zod";
import { ChangePasswordRequest, UserOut } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { Banner, Button, Card, errorText, Field, PageHeader, useToast } from "../../components/ui.tsx";

const Form = ChangePasswordRequest.extend({ confirm: z.string() }).refine(v => v.newPassword === v.confirm, { message: "The two passwords do not match", path: ["confirm"] });
type Values = z.infer<typeof Form>;

export function ChangePasswordPage({ forced = false }: { forced?: boolean }) {
  const { register, handleSubmit, formState: { errors } } = useForm<Values>({ resolver: zodResolver(Form) });
  const setUser = useAuth(s => s.setUser), user = useAuth(s => s.user)!, nav = useNavigate(), toast = useToast();
  const mut = useMutation({
    mutationFn: async (v: Values) => { await apiVoid("/auth/change-password", { method: "POST", body: JSON.stringify({ currentPassword: v.currentPassword, newPassword: v.newPassword }) }); return api("/auth/me", {}, UserOut); },
    onSuccess: (me) => { setUser(me); toast.success("Password changed. Your other sessions were signed out."); nav("/", { replace: true }); },
  });
  const form = (
    <Card>
      <form onSubmit={handleSubmit(v => mut.mutate(v))} noValidate>
        <div className="x-form-section" style={{ display: "grid", gap: 16 }}>
          {forced && <Banner tone="warn"><b>Choose your own password to continue.</b> The password you signed in with was set for you and is only temporary.</Banner>}
          <Field label="Current password" type="password" autoComplete="current-password" {...register("currentPassword")} error={errors.currentPassword?.message} />
          <Field label="New password" type="password" autoComplete="new-password" help="At least 12 characters. Do not use your phone number or email." {...register("newPassword")} error={errors.newPassword?.message} />
          <Field label="Repeat new password" type="password" autoComplete="new-password" {...register("confirm")} error={errors.confirm?.message} />
          {mut.error && <Banner tone="danger">{errorText(mut.error)}</Banner>}
        </div>
        <div className="x-form-foot"><Button type="submit" loading={mut.isPending}>Change password</Button></div>
      </form>
    </Card>
  );
  if (!forced) return <div style={{ maxWidth: 560 }}><PageHeader title="Change password" subtitle="Changing it signs you out of every other device." />{form}</div>;
  return (
    <div className="x-auth-pane" style={{ minHeight: "100vh", alignContent: "center" }}>
      <div style={{ width: "100%", maxWidth: 480, display: "grid", gap: 20 }}>
        <div className="x-auth-logo"><img src="/brand/inaivo-logo-128.png" alt="INAIVO logo" width={52} height={52} /><b style={{ color: "var(--ink)" }}>INAIVO</b></div>
        <div><h1 style={{ fontSize: 26 }}>Welcome, {user.fullName}</h1><p className="muted" style={{ margin: "6px 0 0" }}>One more step before you start.</p></div>
        {form}
        <button className="x-btn ghost sm" style={{ justifySelf: "start" }} onClick={() => { useAuth.getState().clear(); nav("/sign-in", { replace: true }); }}>Sign out</button>
      </div>
    </div>
  );
}
