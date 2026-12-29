/* INAIVO web notifications. It only shows alerts and opens the right page; it caches nothing and handles no network requests. */
const PAGES = { order: "orders", invoice: "invoices", route_dispatch: "dispatches", product: "products", payment: "payments", delivery: "deliveries" };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** Only known screens with a well-formed id; anything else opens the dashboard. */
const LISTS = { return: "/returns", stock: "/inventory/stock" };
const pathFor = (d) => LISTS[d.referenceType] || (PAGES[d.referenceType] && UUID.test(d.referenceId || "") ? `/${PAGES[d.referenceType]}/${d.referenceId}` : "/");

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  let payload = {};
  try { payload = event.data ? event.data.json() : {}; } catch (_) { /* not JSON: show a plain alert */ }
  const note = payload.notification || {}, data = payload.data || {};
  event.waitUntil(Promise.all([
    self.registration.showNotification(note.title || "INAIVO", { body: note.body || "", icon: "/brand/inaivo-logo-128.png", badge: "/favicon.png", tag: data.notificationId || undefined, data: { path: pathFor(data) } }),
    self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((list) => list.forEach((c) => c.postMessage({ type: "inaivo-push" }))),
  ]));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const path = (event.notification.data && event.notification.data.path) || "/";
  event.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((list) => {
    const open = list[0];
    if (!open) return self.clients.openWindow(path);
    open.postMessage({ type: "inaivo-open", path });
    return open.focus();
  }));
});
