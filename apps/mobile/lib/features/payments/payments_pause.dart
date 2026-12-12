/// Payments (Phase 1) is built and tested but deliberately switched off in the app: the navigation item is shown as "Paused" and cannot be opened, the /payments routes
/// redirect home and the salesman collection entry is hidden. Nothing was removed (code, API, migration 0043 and tests stay); set to false to switch it back on.
const bool kPaymentsPaused = true;
