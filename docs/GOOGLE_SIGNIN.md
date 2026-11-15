# Continue with Google (Firebase project `inaivo-2006`)

## How it works
1. The client (React, Flutter web, Flutter Android) opens Google sign-in **through Firebase Authentication** and receives a Firebase ID token. Firebase is used only to prove who the Google user is; the Firebase session is signed out immediately.
2. The client sends that token to `POST /api/v1/auth/google`.
3. The FastAPI backend verifies it with Google's official library (`google.oauth2.id_token.verify_firebase_token`: signature against Google's published certificates, expiry, audience = `FIREBASE_PROJECT_ID`) and also requires: issuer is this project, provider is `google.com`, email present and **verified**, token issued within the last 10 minutes.
4. The backend finds an **existing, active** INAIVO user and issues INAIVO's own access and refresh tokens. Roles and permissions are INAIVO's. Refresh, logout, session restore and secure storage work exactly as for password sign-in.

INAIVO's custom authentication is **not** replaced. Phone/email + password keeps working unchanged.

## Account rules
| Situation | Result |
|---|---|
| Google email matches an active INAIVO user's email, first time | Signs in; the Google account is linked to that user (one row in `user_identities`) |
| Already linked | Signs in by the stored Google subject (so a later email change does not create a second account) |
| No INAIVO user has that email | 403 `GOOGLE_ACCOUNT_NOT_AUTHORIZED`. **Nothing is created and no role is granted**; an administrator must add the user (with that email) first |
| User is inactive | 403, not linked |
| User is already linked to a different Google account | 409 `GOOGLE_ACCOUNT_CONFLICT` (no takeover) |
| One Google account, two INAIVO users | impossible (unique constraints) |
| Account still has an administrator-issued temporary password | 403 `GOOGLE_PASSWORD_SETUP_REQUIRED`: sign in once with the temporary password and set a new one first |
| Phone-only account (no email) | cannot use Google until an administrator adds an email |
| Google or Firebase unreachable / not configured | 503 with a clear message; password sign-in unaffected |
Audit events: `auth.google_linked`, `auth.google_login`, `auth.google_rejected`.

## What must be applied before it works (nothing has been applied yet)
1. **Migration 0009** `backend/alembic/proposed/0009_user_identities.up.sql` (one new table with row-level security; rollback in the `.down.sql`). Until it is applied the endpoint answers 503 `GOOGLE_NOT_READY` and nothing else is affected. Tested on a scratch database only.
2. **Backend environment**: `FIREBASE_PROJECT_ID=inaivo-2006` (a public identifier, not a secret; no service-account key is needed for token verification). Install `google-auth` and `requests` (`requirements.txt`).
3. **Firebase console** (project `inaivo-2006`, signed in as the Inaivo owner):
   - Authentication → Sign-in method → enable **Google**.
   - Authentication → Settings → **Authorized domains**: add `localhost`, the production web host (and the Render/Netlify host if any).
   - Project settings → add a **Web app** (React and Flutter web share it) and copy its config values.
   - Project settings → add an **Android app** with package `com.inaivo.app` and these fingerprints (SHA-1 is required for Google sign-in; add SHA-256 too):
     - release (local key `~/.inaivo/release/inaivo-release.jks`): SHA-1 `4F:5B:97:9A:6A:BE:84:4C:81:0F:FA:DA:94:C7:33:63:4B:B1:18:A7`, SHA-256 `00:3B:BE:CE:28:70:CE:27:6A:8D:10:C3:53:1D:4B:73:2E:AF:FD:27:22:09:5F:30:31:3F:7B:58:E0:F8:5E:A9`
     - debug (this Mac): SHA-1 `49:F4:9E:DB:C2:7E:6F:EE:82:AB:74:9B:3A:A3:4A:78:1C:6C:A2:F7`
     - If the app is later signed with a Play Store upload/app-signing key, add that key's fingerprints too.
   - Download `google-services.json` into `apps/mobile/android/app/` (git-ignored).
4. **Client configuration** (public identifiers, from the Web app's config; never committed):
   - React: `apps/web/.env.local` with `VITE_FIREBASE_API_KEY`, `VITE_FIREBASE_AUTH_DOMAIN`, `VITE_FIREBASE_PROJECT_ID`, `VITE_FIREBASE_APP_ID`.
   - Flutter web: `--dart-define=FIREBASE_API_KEY=... --dart-define=FIREBASE_AUTH_DOMAIN=... --dart-define=FIREBASE_PROJECT_ID=... --dart-define=FIREBASE_APP_ID=...` (optional `FIREBASE_MESSAGING_SENDER_ID`).
   - Flutter Android: only `google-services.json`; the Gradle plugin is applied automatically when the file exists.
5. The existing administrator must have the email address that will be used with Google (Users → edit).

Never commit service-account JSON files, `google-services.json` or `.env` files (all are git-ignored).

## Status
See `docs/IMPLEMENTATION_STATUS.md`. Live Google sign-in has to be exercised by a person with a real Google account once steps 1 to 4 are done; the automated tests cover the backend rules (real PostgreSQL, Google library mocked at its edge) and the client flows (Firebase mocked).
