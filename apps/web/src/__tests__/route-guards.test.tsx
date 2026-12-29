import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

// Every screen behind sign-in is guarded by the permission its menu entry and its API use, so a pasted URL shows the clear "not available" page, never an error shell.
const SRC = readFileSync(process.cwd() + "/src/app.tsx", "utf8");
const protectedBlock = SRC.slice(SRC.indexOf("<Route element={<Protected />}>"), SRC.indexOf('<Route path="*"'));
const routes = protectedBlock.split("\n").filter(l => l.includes("<Route ")).map(l => l.trim());
// open to every signed-in person by design (own profile, password); the dashboard (index) shows what the role may see
const OPEN = ["<Route element={<Protected", "<Route index", 'path="my-profile"', 'path="change-password"'];

describe("route guards", () => {
  it("every protected route is guarded, redirected, or explicitly open to all signed-in users", () => {
    expect(routes.length).toBeGreaterThan(40);
    const unguarded = routes.filter(r => !/<Guard|<Navigate|<ByRole|<NotSalesman/.test(r) && !OPEN.some(o => r.includes(o)));
    expect(unguarded, "unguarded routes: " + unguarded.join(" | ")).toEqual([]);
  });
  it("returns opens for return:read, or return:inspect for assigned returns", () => {
    expect(routes.find(r => r.includes('path="returns"'))).toContain('<Guard anyOf={["return:read", "return:inspect"]}>');
  });
  it.each([
    ["inventory/vehicles", "inventory:read"], ["inventory/inwards", "inventory:read"], ["inventory/movements", "inventory:read"], ["inventory/adjustments", "inventory:read"], ["inventory/reports", "inventory:read"],
    ["closing", "closing:read"], ["my-stock", "stock:mine"], ["approvals", "product:write"], ["orders", "order:read"],
  ])("%s needs %s", (path, perm) => {
    const line = routes.find(r => r.includes('path="' + path + '"'))!;
    expect(line, path).toContain('<Guard anyOf={["' + perm + '"]}>');
  });
});
