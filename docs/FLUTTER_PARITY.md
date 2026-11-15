# React vs Flutter parity (admin application)

Scope decision: Inventory, Business Operations (orders, invoices, deliveries, payments, returns) and Settings do not exist in the React app or the backend yet.
Flutter matches React exactly: they appear greyed out with a "Soon" tag, with no demo data. Everything React really has is built in Flutter.

Legend: ✅ done and checked in a browser against a scratch database · 🟡 built, not exercised end to end · ⛔ not available in React or backend either

| Module | Page | Load | Create | Edit | Activate/deactivate | Search/filter | Validation | Authorization | Errors | Responsive |
|---|---|---|---|---|---|---|---|---|---|---|
| Sign-in / session restore | ✅ | – | – | – | – | – | ✅ | ✅ | ✅ | ✅ |
| Dashboard | ✅ | ✅ | – | – | – | – | – | ✅ | ✅ | ✅ |
| Products | ✅ | ✅ | ✅ | 🟡 | ✅ (admin) | ✅ search, status, category | ✅ | ✅ | ✅ | ✅ |
| Product image upload | ✅ | ✅ | 🟡 | 🟡 | – | – | – | ✅ | ✅ | ✅ |
| Categories / Brands / Manufacturers | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Pricing, price history, propose price | ✅ | ✅ | ✅ dialog | – | – | ✅ | ✅ | ✅ | ✅ | ✅ |
| Approvals (products, prices, edits) | ✅ | ✅ | – | – | ✅ approve / reject with reason | – | ✅ | ✅ | ✅ | ✅ |
| Users / Office staff / Salesmen / Customers | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Salesman All Routes / specific route / vehicle | ✅ | ✅ | ✅ | ✅ | – | – | ✅ | ✅ | ✅ | ✅ |
| Customer shop details + optional map pin | ✅ | ✅ | ✅ | ✅ | – | ✅ | ✅ | ✅ | ✅ | ✅ |
| Agency profile + agency logo | ✅ | ✅ | ✅ (first save) | ✅ | – | – | ✅ | ✅ admin only | ✅ | ✅ |
| Change password | ✅ | – | – | ✅ | – | – | ✅ | ✅ | ✅ | ✅ |
| Inventory (godown, inward, movements, vehicles) | Soon | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | – |
| Orders, invoices, deliveries, payments, returns | Soon | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | – |
| Settings | Soon | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ | – |

## Known gaps
- Image upload goes straight from the browser to Supabase storage (same as React). It was built and analysed but could not be run end to end here, because the test browser blocks cross-origin requests.
- Product edit and the salesman/customer forms were exercised for rendering; every field combination was not clicked through.
- Temporary-password accounts are still signed out of the Flutter app with a message to change the password in the web app first (existing behaviour). The in-app Change password screen is for voluntary changes.
- Notifications and activity feed: the dashboard shows recent activity only if the backend returns it; there is no separate notifications API.
- **Route scope and shop map locations depend on migration 0008 (proposed, not applied).** The app asks `GET /api/v1/capabilities` after sign-in. When the server answers `routeScope` / `shopLocation` as true the features appear; when it answers false, returns 404 (an older backend that has no such endpoint), or has not answered yet, they are hidden and never sent:
  - Salesman form: the "All Routes" option is not offered and `routeMode` is never submitted (a salesman already stored as All Routes is saved without touching the route). A note says only specific routes are available.
  - Customer form: the map picker is replaced by a note that shop locations are not available on this server yet; `latitude`, `longitude` and `clearLocation` are never submitted.
  - Customer detail: the "Shop location" card is not shown unless the server supports it or a location already exists.
  - Network, 5xx and expired-session errors from the capabilities call are shown as errors, not treated as "unsupported".
  - Covered by `test/capabilities_test.dart`.
- **Deployment order.** The new backend reads the 0008 columns and function, so apply migration 0008 first, deploy the backend second, and release the clients last. With the new backend and no migration, `/capabilities` reports both features off, but other customer and salesman endpoints that read those columns will fail. The React app has no capability check: it sends `routeMode` and coordinates only when the user chooses them, and an older backend rejects those fields.

## Running it
`apps/mobile/tool/run_web.sh [backend-url]` builds a release web app and serves it on http://localhost:5174 with `/api` forwarded to the backend (default http://localhost:8000).
`apps/mobile/tool/screenshots.mjs` signs in and saves desktop, tablet and phone screenshots to `docs/screenshots/flutter-web`.
