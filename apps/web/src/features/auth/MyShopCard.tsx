import { useEffect, useRef } from "react";
import { useForm } from "react-hook-form";
import { useMutation, useQuery } from "@tanstack/react-query";
import { MyShop, optionalGstinError, requiredError, shopLocationError } from "@inaivo/contracts";
import { api, ApiError } from "../../lib/api.ts";
import { Banner, Button, Card, CardHead, errorText, ErrorState, Field, PageLoader, useToast } from "../../components/ui.tsx";

type Values = { shopName: string; ownerName: string; address: string; city: string; postalCode: string; state: string; gstin: string; latitude: string; longitude: string };
const toValues = (s: MyShop): Values => ({ shopName: s.shopName, ownerName: s.ownerName ?? "", address: s.address ?? "", city: s.city ?? "", postalCode: s.postalCode ?? "", state: s.state ?? "",
  gstin: s.gstin ?? "", latitude: s.latitude == null ? "" : String(s.latitude), longitude: s.longitude == null ? "" : String(s.longitude) });

/** The customer's OWN shop details (shown to the CUSTOMER role only). Saved with PATCH /customers/me: only the fields that changed are sent, the address and the map location are
 *  independent (changing one never changes the other), and the server decides what the signed-in customer may edit. Name, phone and email are in "Personal details" above. */
export function MyShopCard() {
  const toast = useToast();
  const q = useQuery({ queryKey: ["my-shop"], queryFn: () => api("/customers/me", {}, MyShop), staleTime: 0, gcTime: 0 });
  const shop = q.data ?? null;
  const { register, handleSubmit, reset, setError, formState: { errors, dirtyFields, isDirty } } = useForm<Values>({ mode: "onTouched",
    defaultValues: { shopName: "", ownerName: "", address: "", city: "", postalCode: "", state: "", gstin: "", latitude: "", longitude: "" } });
  const dirtyRef = useRef(false); dirtyRef.current = isDirty;
  useEffect(() => { if (shop && !dirtyRef.current) reset(toValues(shop)); }, [shop, reset]);

  const mut = useMutation({
    mutationFn: (v: Values) => {
      const body: Record<string, unknown> = {};
      for (const k of ["shopName", "ownerName", "address", "city", "postalCode", "state"] as const) if (dirtyFields[k]) body[k] = v[k].trim();
      if (dirtyFields.gstin) { if (v.gstin.trim() === "") body.clearGstin = true; else body.gstin = v.gstin.trim().toUpperCase(); }
      if (dirtyFields.latitude || dirtyFields.longitude) {
        if (v.latitude.trim() === "" && v.longitude.trim() === "") body.clearLocation = true;
        else { body.latitude = v.latitude.trim(); body.longitude = v.longitude.trim(); }
      }
      return api("/customers/me", { method: "PATCH", body: JSON.stringify(body) }, MyShop);
    },
    onSuccess: saved => { q.refetch(); reset(toValues(saved)); toast.success("Your shop details were saved."); },
    onError: e => {
      if (e instanceof ApiError && e.code === "VALIDATION_ERROR" && Array.isArray(e.details)) {
        (e.details as { field?: string; message?: string }[]).forEach(d => { if (d.field && d.message && d.field in toValues({} as MyShop)) setError(d.field as keyof Values, { type: "server", message: d.message }); });
      }
    },
  });
  if (q.isLoading) return <PageLoader label="Loading your shop details" />;
  if (q.isError && !shop) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const generalError = mut.error && !(mut.error instanceof ApiError && mut.error.code === "VALIDATION_ERROR") ? errorText(mut.error) : null;
  return (
    <Card className="x-mb" data-testid="my-shop">
      <CardHead title="Shop details" sub="Correct your shop's details if they were entered wrongly. Your name (contact person), phone and email are above in Personal details." />
      <form noValidate onSubmit={handleSubmit(v => mut.mutate(v))}>
        <div className="x-form-section" style={{ display: "grid", gap: 16 }}>
          <Field label="Shop name" required autoComplete="organization" {...register("shopName", { validate: v => requiredError(v, "Enter the shop name") ?? true })} error={errors.shopName?.message} />
          <Field label="Shop owner's name" required {...register("ownerName", { validate: v => requiredError(v, "Enter the owner's name") ?? true })} error={errors.ownerName?.message} />
          <Field label="Shop address" required autoComplete="street-address" help="Typed address. Changing it never moves the map pin." {...register("address", { validate: v => requiredError(v, "Enter the shop address") ?? true })} error={errors.address?.message} />
          <div className="x-form-grid">
            <Field label="City" required {...register("city", { validate: v => requiredError(v, "Enter the city") ?? true })} error={errors.city?.message} />
            <Field label="State" {...register("state")} error={errors.state?.message} />
            <Field label="PIN code" required inputMode="numeric" maxLength={6} {...register("postalCode", { validate: v => (/^\d{6}$/.test(v.trim()) ? true : "Enter the 6-digit PIN code") })} error={errors.postalCode?.message} />
          </div>
          <Field label="GST number" help="Optional. It is printed on your invoices automatically." maxLength={15} autoCapitalize="characters" {...register("gstin", { validate: v => optionalGstinError(v) ?? true })} error={errors.gstin?.message} />
          <div className="x-form-grid">
            <Field label="Latitude" inputMode="decimal" help="Shop location. Changing it never changes the address." {...register("latitude", { validate: (_v, all) => shopLocationError(all.latitude, all.longitude) ?? true })} error={errors.latitude?.message} />
            <Field label="Longitude" inputMode="decimal" {...register("longitude")} error={errors.longitude?.message} />
          </div>
          {generalError && <Banner tone="danger">{generalError}</Banner>}
        </div>
        <div className="x-form-foot"><Button type="submit" loading={mut.isPending} disabled={!isDirty}>Save shop details</Button></div>
      </form>
    </Card>
  );
}
