import { z } from "zod";
import { GstinSchema, MoneySchema } from "./common.ts";
import { Role } from "./auth.ts";

export const UserStatus = z.enum(["ACTIVE", "INACTIVE", "SUSPENDED"]);
export const UserListItem = z.object({
  id: z.string().uuid(), fullName: z.string(), phone: z.string(), email: z.string().nullable(), role: Role, status: UserStatus, lastLoginAt: z.string().nullable(),
  createdAt: z.string(), mustChangePassword: z.boolean(), shopName: z.string().nullable().optional(), routeName: z.string().nullable().optional(),
});
export const UserPage = z.object({ items: z.array(UserListItem), total: z.number().int(), limit: z.number().int(), offset: z.number().int(), countsByRole: z.record(z.string(), z.number()) });
export const CustomerProfile = z.object({
  shopName: z.string(), ownerName: z.string(), gstin: z.string().nullable(), address: z.string(), city: z.string(), postalCode: z.string(), phone: z.string(),
  routeId: z.string().uuid().nullable(), routeName: z.string().nullable(), creditLimit: MoneySchema, status: z.string(),
});
export const SalesmanAssignment = z.object({ routeId: z.string().uuid().nullable(), routeName: z.string().nullable(), vehicleId: z.string().uuid().nullable(), vehicleRegistration: z.string().nullable(), vehicleName: z.string().nullable() });
export const UserDetail = UserListItem.extend({ passwordChangedAt: z.string().nullable(), customer: CustomerProfile.nullable(), salesman: SalesmanAssignment.nullable() });

const phone = z.string().regex(/^[0-9+]{8,20}$/, "Digits only, 8 to 20 characters");
export const UserForm = z.object({
  role: Role, fullName: z.string().min(1, "Enter the full name").max(150), phone, email: z.string().email("Enter a valid email").or(z.literal("")).optional(),
  password: z.string().min(10, "Use at least 10 characters").max(128).optional().or(z.literal("")),
  shopName: z.string().optional(), ownerName: z.string().optional(), address: z.string().optional(), city: z.string().optional(), postalCode: z.string().optional(),
  gstin: GstinSchema.or(z.literal("")).optional(), creditLimit: z.string().regex(/^\d+(\.\d{1,2})?$/, "Enter an amount such as 25000").or(z.literal("")).optional(),
  routeId: z.string().optional(), vehicleId: z.string().optional(),
});
