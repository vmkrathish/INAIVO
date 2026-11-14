import { z } from "zod";
export const Role = z.enum(["ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"]);
export type Role = z.infer<typeof Role>;
export const LoginRequest = z.object({
  identifier: z.string().min(3, "Enter your phone number or email").max(255),
  password: z.string().min(1, "Enter your password").max(128),
  deviceLabel: z.string().max(100).optional(),
});
export const UserOut = z.object({
  id: z.string().uuid(), fullName: z.string(), email: z.string().nullable(), phone: z.string(),
  role: Role, permissions: z.array(z.string()), mustChangePassword: z.boolean(),
});
export const LoginResponse = z.object({ accessToken: z.string(), refreshToken: z.string(), user: UserOut });
export const RefreshRequest = z.object({ refreshToken: z.string() });
export const ChangePasswordRequest = z.object({
  currentPassword: z.string().min(1, "Enter your current password").max(128),
  newPassword: z.string().min(12, "Use at least 12 characters").max(128),
});
