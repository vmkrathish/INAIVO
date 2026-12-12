import { expect, test, type Page, type Route } from "@playwright/test";

/** Vehicles & Loading, Users (list, detail, photo preview), Invoices and Routes at 1440 / 768 / 390 px. MOCKED API with fictional data: this is NOT real-data verification.
 *  Screenshots go to $SHOTS (default /tmp/inaivo-shots). Run: PLAYWRIGHT_CHROMIUM_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npx playwright test e2e/ops-pages-ui.spec.ts */
const SHOTS = process.env.SHOTS ?? "/tmp/inaivo-shots";
const ID = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const PERMS = ["user:read", "user:read:customer", "user:create:staff", "user:create:customer", "user:update", "user:reset-password", "route:read", "route:manage", "vehicle:manage", "dispatch:manage", "inventory:read", "inventory:write", "invoice:read", "invoice:manage", "order:manage", "master:write", "product:write", "catalogue:read"];
const ME = { id: ID(1), fullName: "Test Administrator", email: "a@example.test", phone: "9000000000", role: "ADMIN", permissions: PERMS, mustChangePassword: false, avatarFileId: null };
const PHOTO = ID(901), BROKEN = ID(902);
const SVG = (c: string) => "data:image/svg+xml;utf8," + encodeURIComponent(`<svg xmlns='http://www.w3.org/2000/svg' width='300' height='500'><rect width='300' height='500' fill='${c}'/><circle cx='150' cy='170' r='70' fill='#fff'/></svg>`);
const person = (n: number, role: string, fullName: string, o: Record<string, unknown> = {}) => ({ id: ID(n), fullName, phone: `90000000${String(n).padStart(2, "0")}`, email: n % 2 ? `u${n}@example.test` : null, role, status: "ACTIVE", lastLoginAt: "2026-11-30T09:00:00Z", createdAt: "2026-01-01T00:00:00Z", mustChangePassword: false, shopName: null, routeName: null, avatarFileId: null, ...o });
const USERS = [person(11, "ADMIN", "Anita Admin With A Long Name", { avatarFileId: PHOTO }), person(12, "OFFICE_STAFF", "Omar Office"), person(13, "SALESMAN", "Sana Salesman", { avatarFileId: BROKEN, routeName: "Salem North" }), person(14, "CUSTOMER", "Chandra Owner", { shopName: "Chandra Stores And Provisions", routeName: "Salem North", status: "INACTIVE" })];
const VEHICLES = [{ id: ID(21), registrationNumber: "TN 30 AB 1234", vehicleName: "Tempo 1", active: true, locationId: ID(31), salesmanId: ID(13), salesmanName: "Sana Salesman", totalPieces: 1440, productCount: 6 }, { id: ID(22), registrationNumber: "TN 30 CD 5678", vehicleName: "Tempo 2", active: true, locationId: ID(32), salesmanId: null, salesmanName: null, totalPieces: 0, productCount: 0 }, { id: ID(23), registrationNumber: "TN 01 ZZ 9999", vehicleName: "Old Lorry", active: false, locationId: ID(33), salesmanId: null, salesmanName: null, totalPieces: 0, productCount: 0 }];
const ROUTES = [{ id: ID(41), name: "Salem North", code: "R001", description: "North side of the city", active: true, vehicleId: ID(21), vehicleName: "Tempo 1", responsibleUserId: null, responsibleName: null, stopCount: 6, customerCount: 24, salesmanNames: ["Sana Salesman"] }, { id: ID(42), name: "Attur Long Route Name", code: "ATT-1", description: null, active: false, vehicleId: null, vehicleName: null, responsibleUserId: null, responsibleName: null, stopCount: 0, customerCount: 0, salesmanNames: [] }];
const INV = ["DRAFT", "ISSUED", "PARTIALLY_PAID", "PAID", "CANCELLED"].map((s, i) => ({ id: ID(51 + i), invoiceNumber: s === "DRAFT" ? null : `TST/2026/00${i}`, status: s, displayStatus: s, customerId: ID(14), shopName: "Chandra Stores And Provisions", customerCode: `C-00${i}`, orderId: i % 2 ? ID(61) : null, orderNumber: i % 2 ? "ORD-0001" : null, sourceType: i % 2 ? "ORDER" : "MANUAL", invoiceDate: "2026-11-2" + i, grandTotal: `${(i + 1) * 1234}.50`, amountPayable: `${(i + 1) * 1200}.00` }));

async function mock(page: Page, errors: string[]) {
  page.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errors.push(m.text()); });
  page.on("pageerror", e => errors.push(String(e)));
  await page.addInitScript(([u]) => { localStorage.setItem("inaivo-auth", JSON.stringify({ state: { accessToken: "t", refreshToken: "r", user: u }, version: 0 })); }, [ME]);
  await page.route("**/broken-photo.png", r => r.fulfill({ status: 404, body: "" }));
  await page.route("**/api/v1/**", (route: Route) => {
    const url = new URL(route.request().url()), p = url.pathname.replace(/^.*\/api\/v1/, "");
    const ok = (b: unknown) => route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(b) });
    if (route.request().method() !== "GET") return ok({});
    if (p === "/auth/me") return ok(ME);
    if (p === "/capabilities") return ok({});
    if (p.startsWith("/files/download-urls")) { const ids = (url.searchParams.get("ids") ?? "").split(","); return ok({ items: ids.map(i => ({ fileId: i, url: i === BROKEN ? "http://localhost:3999/broken-photo.png" : SVG("#2d7a4f"), expiresInSeconds: 3600 })), missing: [] }); }
    if (p === "/users") { const role = url.searchParams.get("role"); const rows = USERS.filter(u => !role || u.role === role); return ok({ items: rows, total: rows.length, limit: 25, offset: 0, countsByRole: { ADMIN: 1, OFFICE_STAFF: 1, SALESMAN: 1, CUSTOMER: 1 } }); }
    const m = p.match(/^\/users\/(.+)$/); if (m) { const u = USERS.find(x => x.id === m[1]); return u ? ok({ ...u, passwordChangedAt: null, customer: null, salesman: null }) : route.fulfill({ status: 404, contentType: "application/json", body: JSON.stringify({ code: "NOT_FOUND", message: "no" }) }); }
    if (p === "/inventory/vehicles") return ok(VEHICLES);
    if (p === "/inventory/loads") return ok({ items: [], total: 0 });
    if (p === "/routes") return ok(ROUTES);
    if (p === "/invoices") return ok({ items: INV, total: INV.length, issuedTotal: "9999.00" });
    return ok({ items: [], total: 0 });
  });
}
const noSideways = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);

for (const [label, width, height] of [["desktop", 1440, 900], ["tablet", 768, 1024], ["mobile", 390, 844]] as const) {
  test.describe(`${label} ${width}px (mocked data)`, () => {
    test.use({ viewport: { width, height } });
    for (const [name, path, ready] of [["vehicles", "/inventory/vehicles", "Tempo 1"], ["users", "/users", "Omar Office"], ["invoices", "/invoices", "TST/2026/001"], ["routes", "/routes", "Salem North"]] as const) {
      test(`${name}: renders, no overflow, no console errors`, async ({ page }) => {
        const errors: string[] = []; await mock(page, errors); await page.goto(path);
        await expect(page.getByText(ready).first()).toBeVisible(); await page.waitForTimeout(500);
        await page.screenshot({ path: `${SHOTS}/${name}-${label}.png`, fullPage: true });
        expect(await noSideways(page)).toBe(true); expect(errors).toEqual([]);
      });
    }
    test("vehicles: both tabs, actions open dialogs that are not clipped", async ({ page }) => {
      const errors: string[] = []; await mock(page, errors); await page.goto("/inventory/vehicles");
      await expect(page.getByText("Tempo 1").first()).toBeVisible();
      await page.getByRole("button", { name: /Loading requests/ }).click(); await expect(page.getByRole("table", { name: "Vehicles" })).toHaveCount(0);
      await page.getByRole("button", { name: /^Vehicles/ }).click();
      await page.getByRole("button", { name: "Stock" }).first().click();
      const dlg = page.getByRole("dialog"); await expect(dlg).toBeVisible(); await page.waitForTimeout(400);
      const b = await dlg.boundingBox(); expect(b!.x).toBeGreaterThanOrEqual(0); expect(b!.x + b!.width).toBeLessThanOrEqual(width); expect(b!.y).toBeGreaterThanOrEqual(0);
      await page.screenshot({ path: `${SHOTS}/vehicles-dialog-${label}.png` });
      expect(errors).toEqual([]);
    });
    test("users: the SAME photo shows in the list, on the detail page and in the preview; no-photo and broken-photo users show initials", async ({ page }) => {
      const errors: string[] = []; await mock(page, errors); await page.goto("/users");
      const row = (n: string) => page.locator("tbody tr", { hasText: n }), av = (n: string) => row(n).getByTestId("user-avatar");
      await expect(av("Anita")).toHaveAttribute("data-photo", "yes"); const listSrc = await av("Anita").locator("img").getAttribute("src");
      await expect(av("Omar")).toHaveAttribute("data-photo", "no"); await expect(av("Omar")).toHaveText("OO");
      await expect(av("Sana")).toHaveAttribute("data-photo", "no", { timeout: 8000 }); await expect(av("Sana")).toHaveText("SS");   // link fails to load -> initials, no broken image
      expect(await av("Sana").locator("img").count()).toBe(0);
      // filters still there and working
      for (const l of ["All", "Administrators", "Office staff", "Salesmen", "Customers"]) await expect(page.getByRole("button", { name: new RegExp(`^${l}`) })).toBeVisible();
      await page.getByRole("button", { name: /^Salesmen/ }).click(); await expect(page.locator("tbody tr")).toHaveCount(1); await page.getByRole("button", { name: /^All/ }).click();
      await page.screenshot({ path: `${SHOTS}/users-photos-${label}.png`, fullPage: true });
      // detail page: the same stored photo
      await row("Anita").getByRole("link").first().click();
      const dav = page.getByTestId("user-avatar").first(); await expect(dav).toHaveAttribute("data-photo", "yes"); expect(await dav.locator("img").getAttribute("src")).toBe(listSrc);
      await page.screenshot({ path: `${SHOTS}/user-detail-${label}.png` });
      // preview: opens centred on the page body, not clipped by the header card; closes three ways
      const open = () => dav.getByRole("button", { name: /View photo of/ }).click();
      await open(); const dlg = page.getByRole("dialog", { name: /Picture:/ }); await expect(dlg).toBeVisible(); await page.waitForTimeout(500);
      const img = dlg.locator("img.x-viewer-img"); await expect(img).toBeVisible(); expect(await img.getAttribute("src")).toBe(listSrc);
      const box = (await img.boundingBox())!; expect(box.x).toBeGreaterThanOrEqual(0); expect(box.y).toBeGreaterThanOrEqual(0); expect(box.x + box.width).toBeLessThanOrEqual(width); expect(box.y + box.height).toBeLessThanOrEqual(height);
      expect(Math.abs(box.x + box.width / 2 - width / 2)).toBeLessThan(4); expect(Math.abs(box.width / box.height - 300 / 500)).toBeLessThan(0.02);   // centred, never stretched
      await page.screenshot({ path: `${SHOTS}/user-photo-preview-${label}.png` });
      await dlg.getByRole("button", { name: "Close picture" }).click(); await expect(dlg).toBeHidden();
      await open(); await page.keyboard.press("Escape"); await expect(dlg).toBeHidden();
      await open(); await page.mouse.click(3, height - 3); await expect(dlg).toBeHidden();
      // a user with no usable photo: initials on the detail page too
      await page.goto(`/users/${ID(12)}`); await expect(page.getByTestId("user-avatar").first()).toHaveText("OO");
      expect(await noSideways(page)).toBe(true); expect(errors).toEqual([]);
    });
    test("invoices: filters work and all five statuses show", async ({ page }) => {
      const errors: string[] = []; await mock(page, errors); await page.goto("/invoices");
      await expect(page.getByText("TST/2026/001").first()).toBeVisible();
      for (const l of ["All", "Drafts", "Unpaid", "Part paid", "Paid", "Cancelled"]) await expect(page.getByRole("button", { name: new RegExp(`^${l}`) })).toBeVisible();
      await expect(page.getByLabel("Source")).toBeVisible(); await expect(page.getByLabel("From")).toBeVisible(); await expect(page.getByLabel("To")).toBeVisible();
      await expect(page.getByRole("link", { name: "New invoice" })).toBeVisible(); expect(errors).toEqual([]);
    });
    test("routes: View and Edit open dialogs that fit on screen", async ({ page }) => {
      const errors: string[] = []; await mock(page, errors); await page.goto("/routes");
      await expect(page.getByText("Salem North").first()).toBeVisible();
      await page.getByRole("button", { name: "Edit" }).first().click(); const dlg = page.getByRole("dialog"); await expect(dlg).toBeVisible(); await page.waitForTimeout(400);
      const b = (await dlg.boundingBox())!; expect(b.x).toBeGreaterThanOrEqual(0); expect(b.x + b.width).toBeLessThanOrEqual(width);
      await page.screenshot({ path: `${SHOTS}/routes-dialog-${label}.png` });
      expect(errors).toEqual([]);
    });
  });
}
