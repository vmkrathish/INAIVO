import { useEffect, useRef, useState } from "react";
import { useForm } from "react-hook-form";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { MyProfileIn, UserOut, optionalEmailError, phoneError, requiredError } from "@inaivo/contracts";
import { api, ApiError, apiUpload } from "../../lib/api.ts";
import { ImagePicker } from "../../components/ImagePicker.tsx";
import { MyShopCard } from "./MyShopCard.tsx";
import { useAuth } from "../../lib/auth-store.ts";
import { Banner, Button, Card, CardHead, errorText, ErrorState, Field, forgetPictureLinks, PageHeader, PageLoader, SignedImage, useToast, Viewable } from "../../components/ui.tsx";

type Values = { fullName: string; phone: string; email: string; currentPassword: string };
const ROLE_LABEL: Record<string, string> = { ADMIN: "Administrator", OFFICE_STAFF: "Office staff", SALESMAN: "Salesman", CUSTOMER: "Customer" };

/** The signed-in person's OWN account (name, phone, email). Not the agency's business profile, which is under Agency Profile.
 *  The values are read from the server (/auth/me), saved with PATCH /auth/me, and the header updates from the saved result. */
export function MyProfilePage() {
  const stored = useAuth(s => s.user), setUser = useAuth(s => s.setUser), toast = useToast();
  const q = useQuery({ queryKey: ["me"], queryFn: () => api("/auth/me", {}, UserOut), staleTime: 0, gcTime: 0 });
  const me = q.data ?? null;
  const { register, handleSubmit, reset, setError, watch, formState: { errors, isDirty } } = useForm<Values>({ mode: "onTouched", defaultValues: { fullName: stored?.fullName ?? "", phone: stored?.phone ?? "", email: stored?.email ?? "", currentPassword: "" } });
  const dirtyRef = useRef(false); dirtyRef.current = isDirty;   // never overwrite what the person is typing with a late response
  useEffect(() => { if (me && !dirtyRef.current) reset({ fullName: me.fullName, phone: me.phone, email: me.email ?? "", currentPassword: "" }); }, [me, reset]);

  const signinChanged = !!me && (watch("phone").trim() !== me.phone || watch("email").trim().toLowerCase() !== (me.email ?? "").toLowerCase());
  const mut = useMutation({
    mutationFn: (v: Values) => {
      const body = MyProfileIn.parse({ fullName: v.fullName, phone: v.phone, email: v.email.trim() === "" ? null : v.email, currentPassword: v.currentPassword === "" ? undefined : v.currentPassword });
      return api("/auth/me", { method: "PATCH", body: JSON.stringify(body) }, UserOut);
    },
    onSuccess: (saved) => { setUser(saved); q.refetch(); reset({ fullName: saved.fullName, phone: saved.phone, email: saved.email ?? "", currentPassword: "" }); toast.success("Your profile was updated."); },
    onError: (e) => {
      if (!(e instanceof ApiError)) return;
      if (e.code === "WRONG_PASSWORD" || e.code === "PASSWORD_REQUIRED") setError("currentPassword", { type: "server", message: e.message });
      else if (e.code === "PHONE_IN_USE") setError("phone", { type: "server", message: e.message });
      else if (e.code === "EMAIL_IN_USE") setError("email", { type: "server", message: e.message });
      else if (e.code === "VALIDATION_ERROR" && Array.isArray(e.details)) (e.details as { field?: string; message?: string }[]).forEach(d => { if (d.field && d.message && ["fullName", "phone", "email"].includes(d.field)) setError(d.field as "phone", { type: "server", message: d.message }); });
    },
  });

  const [photo, setPhoto] = useState<File | null>(null), qc = useQueryClient();
  const photoId = (me ?? stored)?.avatarFileId ?? null;
  const swap = (saved: ReturnType<typeof UserOut.parse>) => {
    if (photoId && photoId !== saved.avatarFileId) { qc.removeQueries({ queryKey: ["signed-url", photoId] }); forgetPictureLinks([photoId]); }   // never show the replaced picture again
    setUser(saved); qc.setQueryData(["me"], saved);
  };
  const upload = useMutation({
    mutationFn: async () => { const id = await apiUpload(photo!, "user_avatar"); return api("/auth/me/photo", { method: "PUT", body: JSON.stringify({ fileId: id }) }, UserOut); },
    onSuccess: saved => { swap(saved); setPhoto(null); toast.success("Your photo was updated."); },
    onError: e => toast.error(`Your photo was not changed. ${errorText(e)}`),
  });
  const removePhoto = useMutation({
    mutationFn: () => api("/auth/me/photo", { method: "DELETE" }, UserOut),
    onSuccess: saved => { swap(saved); toast.success("Your photo was removed."); },
    onError: e => toast.error(`Your photo was not removed. ${errorText(e)}`),
  });
  if (q.isLoading && !stored) return <PageLoader label="Loading your profile" />;
  if (q.isError && !me) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const role = (me ?? stored)?.role ?? "";
  const generalError = mut.error instanceof ApiError && !["WRONG_PASSWORD", "PASSWORD_REQUIRED", "PHONE_IN_USE", "EMAIL_IN_USE", "VALIDATION_ERROR"].includes(mut.error.code ?? "") ? errorText(mut.error) : null;
  return (
    <div style={{ maxWidth: 720 }}>
      <PageHeader title="My profile" subtitle="Your own sign-in details." />
      <Card className="x-mb">
        <CardHead title="Profile photo" sub="Shown next to your name in the header. Only you and agency staff can see it." />
        <div className="x-form-section" style={{ display: "grid", gap: 12 }}>
          <div style={{ display: "flex", gap: 16, alignItems: "center", flexWrap: "wrap" }}>
            <Viewable fileId={photoId} label="Your profile photo"><span className="x-avatar x-avatar-lg" aria-label="Your current photo"><SignedImage fileId={photoId} alt="Your profile photo" fallback={<>{(me ?? stored)?.fullName.split(/\s+/).map(w => w[0]).slice(0, 2).join("").toUpperCase()}</>} /></span></Viewable>
            <div style={{ flex: 1, minWidth: 220 }}>
              <ImagePicker file={photo} onFile={setPhoto} currentFileId={null} name="profile photo" maxMb={1} label="Choose photo" hint="PNG, JPEG or WebP, up to 1 MB. On a phone you can take a selfie or pick from the gallery." />
            </div>
          </div>
          <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
            <Button disabled={!photo} loading={upload.isPending} icon="upload" onClick={() => upload.mutate()}>Save photo</Button>
            {photoId && <Button variant="ghost" loading={removePhoto.isPending} onClick={() => removePhoto.mutate()}>Remove photo</Button>}
          </div>
        </div>
      </Card>
      <Card>
        <CardHead title="Personal details" sub={`${ROLE_LABEL[role] ?? role} account. Your role and permissions are managed by an administrator.`} />
        <form noValidate onSubmit={handleSubmit(v => mut.mutate(v))}>
          <div className="x-form-section" style={{ display: "grid", gap: 16 }}>
            <Field label="Full name" required autoComplete="name" {...register("fullName", { validate: v => requiredError(v, "Enter your full name") ?? true })} error={errors.fullName?.message} />
            <Field label="Phone number" required inputMode="numeric" maxLength={10} autoComplete="tel" help="10 digits. This is also your sign-in." {...register("phone", { validate: v => phoneError(v) ?? true })} error={errors.phone?.message} />
            <Field label="Email address" type="email" autoComplete="email" help="Optional. You can also sign in with it." {...register("email", { validate: v => optionalEmailError(v) ?? true })} error={errors.email?.message} />
            {signinChanged && <Field label="Current password" required type="password" autoComplete="current-password" help="Needed to change your phone number or email, because they are how you sign in." {...register("currentPassword", { validate: v => (v.trim() === "" ? "Enter your current password to confirm this change" : true) })} error={errors.currentPassword?.message} />}
            {generalError && <Banner tone="danger">{generalError}</Banner>}
          </div>
          <div className="x-form-foot"><Button type="submit" loading={mut.isPending} disabled={!isDirty}>Save changes</Button></div>
        </form>
      </Card>
      {role === "CUSTOMER" && <div style={{ marginTop: 16 }}><MyShopCard /></div>}
    </div>
  );
}
