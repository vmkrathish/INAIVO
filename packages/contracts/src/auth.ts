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
  role: Role, permissions: z.array(z.string()), mustChangePassword: z.boolean(), avatarFileId: z.string().uuid().nullable().optional(),
});
export const LoginResponse = z.object({ accessToken: z.string(), refreshToken: z.string(), user: UserOut });
export const RefreshRequest = z.object({ refreshToken: z.string() });
/** The one password-length policy for the web app. Must match backend/app/security/passwords.py and apps/mobile/lib/data/password_policy.dart. */
export const PASSWORD_MIN_LENGTH = 6;
export const PASSWORD_MAX_LENGTH = 128;
/** The standard first password every new account starts with. They must change it at their first sign-in. */
export const DEFAULT_TEMPORARY_PASSWORD = "srs2026";
export const PASSWORD_MIN_MESSAGE = `Password must contain at least ${PASSWORD_MIN_LENGTH} characters.`;
export const ChangePasswordRequest = z.object({
  currentPassword: z.string().min(1, "Enter your current password").max(128),
  newPassword: z.string().min(PASSWORD_MIN_LENGTH, PASSWORD_MIN_MESSAGE).max(PASSWORD_MAX_LENGTH),
});

/** Editing your own account: name, phone and email. The current password is needed when phone or email change (they are how you sign in). Role, status and permissions are not editable here. */
export const MyProfileIn = z.object({
  fullName: z.string().trim().min(1, "Enter your full name").max(150),
  phone: z.string().trim().regex(/^[0-9]{10}$/, "Enter a 10-digit mobile number (digits only)"),
  email: z.string().trim().email("Enter a valid email address").max(255).nullable().optional(),
  currentPassword: z.string().max(128).optional(),
}).strict();
