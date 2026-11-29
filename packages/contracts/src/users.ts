import { z } from "zod";
import { GstinSchema, MoneySchema, PHONE_MESSAGE } from "./common.ts";
import { PASSWORD_MAX_LENGTH, PASSWORD_MIN_LENGTH, PASSWORD_MIN_MESSAGE, Role } from "./auth.ts";

export const UserStatus = z.enum(["ACTIVE", "INACTIVE", "SUSPENDED"]);
export const UserListItem = z.object({
  id: z.string().uuid(), fullName: z.string(), phone: z.string(), email: z.string().nullable(), role: Role, status: UserStatus, lastLoginAt: z.string().nullable(),
  createdAt: z.string(), mustChangePassword: z.boolean(), shopName: z.string().nullable().optional(), routeName: z.string().nullable().optional(),
  /** The person's own profile photo (the same file /auth/me returns). Optional so an older server simply shows initials. */
  avatarFileId: z.string().uuid().nullable().optional(),
});
export const UserPage = z.object({ items: z.array(UserListItem), total: z.number().int(), limit: z.number().int(), offset: z.number().int(), countsByRole: z.record(z.string(), z.number()) });
export const CustomerProfile = z.object({
  shopName: z.string(), ownerName: z.string(), gstin: z.string().nullable(), address: z.string(), city: z.string(), postalCode: z.string(), state: z.string().nullable().optional(), phone: z.string(),
  routeId: z.string().uuid().nullable(), routeName: z.string().nullable(), creditLimit: MoneySchema, status: z.string(),
  /** Optional shop location, six decimal places in the database; both are null when nobody has set a pin. */
  latitude: z.number().min(-90).max(90).nullable().optional(), longitude: z.number().min(-180).max(180).nullable().optional(),
});
/** ALL = every active route (now and in future); SPECIFIC = the one route in routeId; NONE = nothing assigned yet. */
export const RouteMode = z.enum(["ALL", "SPECIFIC", "NONE"]);
export const SalesmanAssignment = z.object({ routeMode: RouteMode.optional().default("NONE"), activeRouteCount: z.number().int().nullable().optional(), routeId: z.string().uuid().nullable(), routeName: z.string().nullable(), vehicleId: z.string().uuid().nullable(), vehicleRegistration: z.string().nullable(), vehicleName: z.string().nullable() });
export const UserDetail = UserListItem.extend({ passwordChangedAt: z.string().nullable(), customer: CustomerProfile.nullable(), salesman: SalesmanAssignment.nullable() });

const phone = z.string().trim().regex(/^[0-9]{10}$/, PHONE_MESSAGE);
export const UserForm = z.object({
  role: Role, fullName: z.string().min(1, "Enter the full name").max(150), phone, email: z.string().email("Enter a valid email").or(z.literal("")).optional(),
  password: z.string().min(PASSWORD_MIN_LENGTH, PASSWORD_MIN_MESSAGE).max(PASSWORD_MAX_LENGTH).optional().or(z.literal("")),
  shopName: z.string().optional(), ownerName: z.string().optional(), address: z.string().optional(), city: z.string().optional(), postalCode: z.string().optional(), state: z.string().optional(),
  gstin: GstinSchema.or(z.literal("")).optional(), creditLimit: z.string().regex(/^\d+(\.\d{1,2})?$/, "Enter an amount such as 25000").or(z.literal("")).optional(),
  routeId: z.string().optional(), vehicleId: z.string().optional(),
  latitude: z.string().optional(), longitude: z.string().optional(),
});

/** Shop-location text from the form: both empty (no location) or both valid numbers in range. Returns an error message, or null when fine. */
export function shopLocationError(lat: string, lng: string): string | null {
  const a = lat.trim(), b = lng.trim();
  if (!a && !b) return null;
  if (!a || !b) return "Enter both latitude and longitude, or leave both empty.";
  const x = Number(a), y = Number(b);
  if (!Number.isFinite(x) || x < -90 || x > 90) return "Latitude must be a number between -90 and 90.";
  if (!Number.isFinite(y) || y < -180 || y > 180) return "Longitude must be a number between -180 and 180.";
  return null;
}

/** The signed-in customer's own shop profile (GET / PATCH /customers/me). */
export const MyShop = z.object({
  customerId: z.string().uuid(), customerCode: z.string().nullable().optional(), shopName: z.string(), ownerName: z.string().nullable(), contactPerson: z.string().nullable(), phone: z.string().nullable(),
  email: z.string().nullable(), address: z.string().nullable(), city: z.string().nullable(), postalCode: z.string().nullable(), state: z.string().nullable(), gstin: z.string().nullable(),
  latitude: z.number().nullable(), longitude: z.number().nullable(), routeName: z.string().nullable().optional(),
});
export type MyShop = z.infer<typeof MyShop>;
export const DiscountPolicy = z.object({ type: z.enum(["FIXED", "PERCENT", "NONE"]), value: z.string().nullable().optional() });
export type DiscountPolicy = z.infer<typeof DiscountPolicy>;
