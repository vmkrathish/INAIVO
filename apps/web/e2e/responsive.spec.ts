import { expect, test, type Page, type Route } from "@playwright/test";

/** Responsive audit. The API is fully mocked (no backend, no real data, nothing is written anywhere): the app is signed in as a fictional administrator and every
 *  main route is opened at phone, tablet and desktop widths. For each one it checks that the page never scrolls sideways, that nothing is wider than the viewport, and that the
 *  mobile navigation opens as a drawer. Run:  PLAYWRIGHT_CHROMIUM_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npx playwright test e2e/responsive.spec.ts
 *  Pages whose data is not mocked show their empty state, which still exercises the header, filters, toolbar and form layouts. */
const WIDTHS = [320, 360, 390, 412, 768, 1280];
const PERMS = ["agency:read", "agency:write", "audit:read", "catalogue:read", "closing:read", "closing:review", "dashboard:read", "dispatch:cancel", "dispatch:manage", "dispatch:read", "file:upload:agency", "file:upload:announcement", "file:upload:avatar", "file:upload:evidence", "file:upload:invoice", "file:upload:product", "inventory:approve", "inventory:read", "inventory:write", "invoice:cancel", "invoice:manage", "invoice:read", "invoice:share", "master:write", "order:manage", "order:read", "product:approve", "product:write", "request:review", "return:manage", "return:read", "route:manage", "route:read", "sale:read", "user:create:customer", "user:create:staff", "user:read", "user:read:customer", "user:reset-password", "user:update", "user:update:customer", "vehicle:manage"];
const USER = { id: "11111111-1111-4111-8111-111111111111", fullName: "Test Administrator With A Fairly Long Name", email: "admin@example.test", phone: "9000000000", role: "ADMIN", permissions: PERMS, mustChangePassword: false, avatarFileId: null };
const AGENCY = { legalName: "Test Agency", displayName: "Test Agency With A Long Display Name", gstin: "33AAAAA0000A1Z5", addressLine1: "1 Test Street, A Rather Long Address Line To Wrap", addressLine2: null, locality: "Test", city: "Salem", district: "Salem", state: "Tamil Nadu", postalCode: "637301", countryCode: "IN", phone: "9000000000", email: "agency@example.test", invoicePrefix: "TST", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, ownerName: "Owner", upiId: null, upiPayeeName: null, fssaiNumber: null, invoiceDeclaration: null, bankName: "Karur Vysya Bank", bankAccountNumber: null, bankIfsc: null, logoFileId: null, updatedAt: "2026-11-29T00:00:00Z" };
const ID = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const STOCK = ["Coca-Cola Original 250 ml Returnable Glass Bottle", "Thums Up 300 ml (TIN Can) Value Pack Extra Long Name", "Kinley Club Soda 750 ml"].map((name, i) => ({
  productId: ID(100 + i), productCode: `CC-${i}`, productName: name, brand: "Coca-Cola India", imageFileId: null, categoryId: ID(900), category: "Soft drinks", locationId: ID(800), location: "Main Godown", piecesPerCase: 24 - i * 6,
  cases: 300, loosePieces: 10, totalPieces: 7210 + i, status: i === 1 ? "LOW" : "IN_STOCK", lowStockAt: 24, lastMovementAt: "2026-11-28T10:00:00Z", pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 1240, damagedPieces: 0,
  availablePieces: 5970 + i, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 7210, remainingPieces: 7210 }));

async function mock(page: Page) {
  await page.addInitScript(([u]) => { localStorage.setItem("inaivo-auth", JSON.stringify({ state: { accessToken: "t", refreshToken: "r", user: u }, version: 0 })); }, [USER]);
  await page.route("**/api/v1/**", (route: Route) => {
    const url = new URL(route.request().url()); const p = url.pathname.replace(/^.*\/api\/v1/, "");
    const ok = (b: unknown) => route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(b) });
    if (route.request().method() !== "GET") return ok({});
    if (p === "/auth/me") return ok(USER);
    if (p === "/agency/profile") return ok(AGENCY);
    if (p === "/capabilities") return ok({ agencyAddressDetail: true });
    if (p === "/inventory/stock") return ok({ items: STOCK, total: STOCK.length, summary: { products: 3, outOfStock: 0, low: 1, totalPieces: 21633 }, categories: [{ id: ID(900), name: "Soft drinks", products: 3, totalPieces: 21633, low: 1, outOfStock: 0 }] });
    if (p === "/products") return ok([]);
    if (/\/(summary|dashboard|stats)/.test(p)) return ok({});
    return ok({ items: [], total: 0, page: 1, pageSize: 20 });
  });
}

const ROUTES = ["/", "/inventory/stock", "/agency", "/products", "/customers", "/users", "/invoices", "/orders", "/inventory/inwards", "/inventory/movements", "/inventory/adjustments", "/routes", "/approvals", "/returns", "/closing", "/my-profile", "/bill-requests"];

for (const width of WIDTHS) {
  test.describe(`width ${width}`, () => {
    test.use({ viewport: { width, height: 800 } });
    for (const route of ROUTES) {
      test(`${route} has no sideways scroll`, async ({ page }) => {
        await mock(page);
        await page.goto(route);
        await page.waitForLoadState("networkidle");
        await page.waitForTimeout(400);
        expect(page.url(), "signed-in routes must not bounce to sign-in").not.toContain("/sign-in");
        await expect(page.locator("main.x-content"), "the page must actually render").toBeVisible();
        const m = await page.evaluate(() => {
          const vw = document.documentElement.clientWidth; const wide: string[] = [];
          document.querySelectorAll<HTMLElement>("body *").forEach(el => {
            const r = el.getBoundingClientRect(); if (r.width === 0 || r.height === 0) return;
            if (r.right > vw + 1 && !el.closest(".x-table-wrap, .x-seg--scroll, [data-scroll-ok], .x-modal-scroll, pre, svg, canvas")) { const cs = getComputedStyle(el); if (cs.position !== "fixed" && cs.visibility !== "hidden") wide.push(`${el.tagName.toLowerCase()}.${(el.className?.toString() ?? "").split(" ")[0]} right=${Math.round(r.right)}`); }
          });
          return { vw, scroll: document.documentElement.scrollWidth, wide: wide.slice(0, 6) };
        });
        if (width < 1024) {                                                                                                                   // comfortable touch targets on phones and tablets
          const small = await page.evaluate(() => [...document.querySelectorAll<HTMLElement>(".x-btn, .x-input, .x-select, .x-burger, .x-user > button, .x-seg button")]
            .filter(el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0 && r.height < 39.5; }).map(el => `${el.tagName.toLowerCase()}.${String(el.className).split(" ")[0]} h=${Math.round(el.getBoundingClientRect().height)}`).slice(0, 6));
          expect(small, `controls shorter than 40px: ${small.join(" | ")}`).toEqual([]);
        }
        expect(m.scroll, `scrollWidth ${m.scroll} > viewport ${m.vw}; wide elements: ${m.wide.join(" | ")}`).toBeLessThanOrEqual(m.vw);
        expect(m.wide, `elements wider than the viewport: ${m.wide.join(" | ")}`).toEqual([]);
      });
    }
  });
}

test.describe("mobile navigation", () => {
  test.use({ viewport: { width: 390, height: 800 } });
  test("the menu button opens a drawer with the navigation and closes it again", async ({ page }) => {
    await mock(page); await page.goto("/"); await page.waitForLoadState("networkidle");
    const menu = page.getByRole("button", { name: "Open navigation" });
    await expect(menu).toBeVisible();
    const box = await menu.boundingBox(); expect(box!.width).toBeGreaterThanOrEqual(40); expect(box!.height).toBeGreaterThanOrEqual(40);   // comfortable touch target
    await menu.click();
    await expect(page.locator("#main-nav")).toBeVisible();
    await expect(page.locator("#main-nav").getByRole("link", { name: /godown stock/i }).first()).toBeVisible();
    await page.screenshot({ path: "test-results/mobile-drawer-390.png" });
    await page.locator(".x-scrim").click({ position: { x: 360, y: 400 } });             // tapping outside the drawer closes it
    await expect(page.locator("#main-nav")).toBeHidden();
  });
});

test.describe("screenshots for visual review", () => {
  for (const [width, route] of [[360, "/inventory/stock"], [390, "/agency"], [768, "/inventory/stock"], [320, "/inventory/stock"]] as const) {
    test(`capture ${route} at ${width}`, async ({ page }) => {
      await page.setViewportSize({ width, height: 900 }); await mock(page); await page.goto(route); await page.waitForLoadState("networkidle"); await page.waitForTimeout(500);
      await page.screenshot({ path: `test-results/shot-${route.replace(/\//g, "_")}-${width}.png`, fullPage: true });
    });
  }
});
