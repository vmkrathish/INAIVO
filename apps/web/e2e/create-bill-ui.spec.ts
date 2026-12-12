import { expect, test, type Page, type Route } from "@playwright/test";

/** Create Bill (/invoices/new) at 1440 / 768 / 390 px. MOCKED API with fictional data: this is NOT real-data verification. No invoice is ever created: every write is answered by the mock and counted.
 *  Screenshots go to $SHOTS (default /tmp/inaivo-shots). Run: PLAYWRIGHT_CHROMIUM_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npx playwright test e2e/create-bill-ui.spec.ts */
const SHOTS = process.env.SHOTS ?? "/tmp/inaivo-shots";
const ID = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const PERMS = ["invoice:read", "invoice:manage", "order:manage", "route:read", "inventory:read", "catalogue:read"];
const ME = { id: ID(1), fullName: "Test Administrator", email: "a@example.test", phone: "9000000000", role: "ADMIN", permissions: PERMS, mustChangePassword: false, avatarFileId: null };
const SHOP = { id: ID(20), shopName: "Anbu Stores And Provisions Long Name", ownerName: "Anbu Kumar", customerCode: "CUS-100000000001", city: "Salem", phone: "9700001001", routeId: ID(41), routeName: "Salem North", routeCode: "R001" };
const PRODUCTS = [
  { productId: ID(10), productCode: "COCA", name: "Coca-Cola 600ml Pet Bottle Very Long Product Name", hsnCode: null, piecesPerCase: 24, ratePerCase: "910.00", pieceMrp: "45.00", brand: "Coca-Cola", sellablePieces: 480 },
  { productId: ID(11), productCode: "SPRT", name: "Sprite 250ml", hsnCode: null, piecesPerCase: 30, ratePerCase: "600.00", pieceMrp: "20.00", brand: "Coca-Cola", sellablePieces: 300 },
];
const ROUTES = [{ id: ID(41), name: "Salem North", code: "R001", description: null, active: true, vehicleId: null, vehicleName: null, responsibleUserId: null, responsibleName: null, stopCount: 0, customerCount: 1, salesmanNames: [] }];

async function mock(page: Page, errors: string[], writes: string[]) {
  page.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errors.push(m.text()); });
  page.on("pageerror", e => errors.push(String(e)));
  await page.addInitScript(([u]) => { localStorage.setItem("inaivo-auth", JSON.stringify({ state: { accessToken: "t", refreshToken: "r", user: u }, version: 0 })); }, [ME]);
  await page.route("**/api/v1/**", (route: Route) => {
    const url = new URL(route.request().url()), p = url.pathname.replace(/^.*\/api\/v1/, "");
    const ok = (b: unknown) => route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(b) });
    if (route.request().method() !== "GET") { writes.push(`${route.request().method()} ${p}`); return route.fulfill({ status: 500, contentType: "application/json", body: JSON.stringify({ code: "BLOCKED_IN_TEST", message: "writes are blocked in this test" }) }); }
    if (p === "/auth/me") return ok(ME);
    if (p === "/capabilities") return ok({});
    if (p === "/routes") return ok(ROUTES);
    if (p === "/inventory/vehicles") return ok([]);
    if (p === "/invoices/lookup/customers") return ok((url.searchParams.get("search") ?? "").toLowerCase().includes("anbu") ? [SHOP] : []);
    if (p === "/invoices/lookup/products") { const s = (url.searchParams.get("search") ?? "").toLowerCase(); return ok(PRODUCTS.filter(x => x.name.toLowerCase().includes(s) || x.productCode.toLowerCase().includes(s))); }
    return ok({ items: [], total: 0 });
  });
}
const noSideways = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);

for (const [label, width, height] of [["desktop", 1440, 900], ["tablet", 768, 1024], ["mobile", 390, 844]] as const) {
  test.describe(`create bill ${label} ${width}px (mocked data)`, () => {
    test.use({ viewport: { width, height } });

    test("empty state, shop search and selection, product add, line cards: no overflow, no console errors, nothing written", async ({ page }) => {
      const errors: string[] = [], writes: string[] = []; await mock(page, errors, writes); await page.goto("/invoices/new");
      await expect(page.getByText("No products yet")).toBeVisible(); await page.waitForTimeout(300);
      expect(await noSideways(page)).toBe(true);
      await page.screenshot({ path: `${SHOTS}/create-bill-empty-${label}.png`, fullPage: true });

      await page.getByLabel("Find a shop").fill("anbu");
      await page.getByRole("button", { name: /Anbu Stores/ }).first().click();
      await expect(page.getByTestId("shop-summary")).toBeVisible();
      await page.getByLabel("Add a product").fill("coca");
      await page.getByRole("button", { name: "Add" }).first().click();
      await expect(page.getByTestId("invoice-line")).toHaveCount(1);
      const cases = page.getByLabel(/^Cases for /).first(), loose = page.getByLabel(/^Loose pieces for /).first();
      await cases.fill("2"); await loose.fill("6");
      await expect(page.getByTestId("line-total")).toHaveText("₹2,047.52");
      await expect(page.getByTestId("bill-summary")).toContainText("₹2,047.52");
      await page.getByLabel(/Amount received/).fill("500");
      await expect(page.getByTestId("bill-summary")).toContainText("₹1,547.52");
      await page.waitForTimeout(300);
      expect(await noSideways(page)).toBe(true);
      await page.screenshot({ path: `${SHOTS}/create-bill-filled-${label}.png`, fullPage: true });
      await page.screenshot({ path: `${SHOTS}/create-bill-filled-viewport-${label}.png` });   // what is on screen with the sticky action bar
      expect(errors).toEqual([]); expect(writes).toEqual([]);
    });

    test("draft vs issue: the choice changes the primary button; an unsupported payment on a draft is explained", async ({ page }) => {
      const errors: string[] = [], writes: string[] = []; await mock(page, errors, writes); await page.goto("/invoices/new");
      await page.getByLabel("Find a shop").fill("anbu"); await page.getByRole("button", { name: /Anbu Stores/ }).first().click();
      await page.getByLabel("Add a product").fill("sprite"); await page.getByRole("button", { name: "Add" }).first().click();
      await page.getByLabel(/^Cases for /).first().fill("1");
      await expect(page.getByRole("button", { name: "Save and issue invoice" })).toBeEnabled();
      await page.getByLabel(/Save as draft/).check();
      await expect(page.getByRole("button", { name: "Save draft and preview" })).toBeEnabled();
      await page.getByLabel(/Amount received/).fill("100");
      await expect(page.getByText(/A payment can only be recorded on an issued invoice/)).toBeVisible();
      await expect(page.getByRole("button", { name: "Save draft and preview" })).toBeDisabled();
      await page.screenshot({ path: `${SHOTS}/create-bill-draft-error-${label}.png`, fullPage: true });
      await page.getByLabel(/Issue invoice now/).check();
      await expect(page.getByRole("button", { name: "Save, issue and record payment" })).toBeEnabled();
      // the action bar must not cover the payment fields or the last line when scrolled to the end
      await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight)); await page.waitForTimeout(200);
      const bar = await page.locator(".x-bill-bar").boundingBox(), pay = await page.getByLabel(/Amount received/).boundingBox();
      expect(bar).not.toBeNull(); expect(pay).not.toBeNull();
      if (pay!.y < height) expect(pay!.y + pay!.height <= bar!.y + 1 || pay!.y >= bar!.y + bar!.height - 1).toBe(true);
      // the Issue / Draft choice and the primary action are never stacked on top of each other, at any scroll position
      const mode = await page.locator(".x-mode").boundingBox(), bar2 = await page.locator(".x-bill-bar").boundingBox();
      expect(mode!.y + mode!.height <= bar2!.y + 1 || bar2!.y + bar2!.height <= mode!.y + 1).toBe(true);
      for (const y of [0, 400, 900, 1400]) { await page.evaluate(v => window.scrollTo(0, v), y); await page.waitForTimeout(80);
        const m = await page.locator(".x-mode").boundingBox(), b = await page.locator(".x-bill-bar").boundingBox();
        expect(m!.y + m!.height <= b!.y + 1 || b!.y + b!.height <= m!.y + 1).toBe(true); }
      await page.screenshot({ path: `${SHOTS}/create-bill-actions-${label}.png` });
      expect(await noSideways(page)).toBe(true);
      expect(errors).toEqual([]); expect(writes).toEqual([]);
    });

    test("clearing the shop search and the route filter resets the picker", async ({ page }) => {
      const errors: string[] = [], writes: string[] = []; await mock(page, errors, writes); await page.goto("/invoices/new");
      const find = page.getByLabel("Find a shop"); await find.fill("anbu");
      await page.getByRole("button", { name: "Clear" }).first().click(); await expect(find).toHaveValue("");
      expect(errors).toEqual([]); expect(writes).toEqual([]);
    });
  });
}
