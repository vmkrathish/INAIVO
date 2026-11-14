# Architecture (v1.6)

```
Flutter app ─┐                                   ┌─ Supabase PostgreSQL (RLS, ledgers, approvals)
             ├─ HTTPS REST /api/v1 ──► FastAPI ──┤
React web  ──┘                          │        └─ Supabase Storage (private buckets)
   │  PUT file straight to storage      └─ signed upload/download URLs (service key stays here)
   └──────────────► signed URL
```
- **Single agency, four roles.** No tenants, platform admin or registration. The first Administrator is created by a one-time command; they create everyone else.
- **Backend layers:** `api/v1` routes → `schemas` (Pydantic v2, camelCase JSON, money as strings) → `services` (use cases) → SQLAlchemy models (generated from the migrated schema) → PostgreSQL. `domain` holds packaging/price rules (Decimal); `security` holds hashing, tokens, permissions; `storage` the Supabase Storage client; `audit`, `core` (config, db session, logging, rate limit).
- **Authority:** the backend and the database are authoritative. Neither frontend computes stock, prices, billing or wallet amounts; the web only displays server amounts.
- **Authentication:** FastAPI-managed (Argon2id, 15-minute JWT, rotating refresh tokens in `refresh_tokens` with a family id). Supabase Auth is not used.
- **File flow:** client asks `POST /files/upload-url` → API validates and returns a signed URL → client `PUT`s to storage → `POST /files/{id}/confirm` → API checks size and type against storage metadata → record is linked (for example `PUT /agency/logo`) → downloads use short-lived signed URLs after an ownership check.
- **Not rebuilt yet:** orders/invoices/stock/delivery/collections/returns APIs, notifications (outbox, FCM, WebSocket), reports, PDF generation.
- **Deployment:** untested. The API is stateless (rate limiter is per instance), so it can run on a container host such as Render; hosting and pricing are unverified. Nothing is deployed.
