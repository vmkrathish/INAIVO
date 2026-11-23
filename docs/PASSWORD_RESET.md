# Password reset requests (admin-managed)

INAIVO has its own sign-in (phone or email + password, Argon2id). There is no Google sign-in, no public password change and no default password in this flow.

1. **Request.** On the sign-in page the person chooses *Request Password Reset* and enters their registered phone number and/or email (`POST /auth/password-reset-requests`). The answer is always the same generic confirmation: it never says whether an account exists. Both fields, when given, must belong to the same active account. Only one active request per account; the endpoint is rate limited (5 per 15 minutes per address).
2. **Notify.** Administrators see a badge on *Password Reset Requests* in the menu and a notice on the dashboard (React and Flutter, refreshed every 30 seconds). Only administrators (`user:reset-password`) can list or decide requests; nobody can decide their own request.
3. **Verify and decide.** The administrator confirms who the person is (for example by calling the registered number), then approves or rejects, with optional notes. Approving **does not change the password**. It issues a one-time code (8 characters, valid 30 minutes) that is shown once and stored only as a keyed hash. Approving again issues a new code and retires the old one.
4. **Complete.** The person enters their phone/email, the code and their own new password (`POST /auth/password-reset/complete`). Five wrong tries burn the code. On success the password changes, all their sessions end and the request becomes COMPLETED. A used or expired code never works again.

Data: tables `password_reset_requests` and `password_reset_codes` (migration 0035), row-level security enabled. Audit entries: `auth.reset_requested`, `auth.reset_approved`, `auth.reset_rejected`, `auth.reset_code_failed`, `auth.reset_completed`.

Separate from this: an administrator can still use *Reset password* on a user's page, which sets the standard temporary password and forces a change at next sign-in (the existing agreed rule). The request flow above never uses it.
