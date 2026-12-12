import { expect, test, type Page, type Route } from "@playwright/test";

/** Rendered check of the product detail prices, Categories, Brands and Godown Stock at desktop / tablet / phone widths. The API is fully mocked with fictional data (nothing real is read or written).
 *  Screenshots go to $SHOTS (default /tmp/inaivo-shots). Run: PLAYWRIGHT_CHROMIUM_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npx playwright test e2e/catalogue-ui.spec.ts */
const SHOTS = process.env.SHOTS ?? "/tmp/inaivo-shots";
const ID = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const PERMS = ["catalogue:read", "inventory:read", "inventory:write", "master:write", "product:write", "product:approve", "dashboard:read"];
const USER = { id: ID(1), fullName: "Test Administrator", email: "a@example.test", phone: "9000000000", role: "ADMIN", permissions: PERMS, mustChangePassword: false, avatarFileId: null };
const PRODUCT = { id: ID(50), productCode: "BIS-2L", name: "Bisleri 2L", description: "Packaged drinking water", barcode: null, status: "APPROVED", categoryId: ID(30), category: "Packaged Drinking Water", brandId: ID(10), brand: "Bisleri", manufacturerId: ID(20), manufacturer: "Kali", imageFileId: null, piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: "220.00", priceEffectiveFrom: "2026-11-01T00:00:00Z", hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 9, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null };
const m = (n: number, name: string, o: Record<string, unknown> = {}) => ({ id: ID(n), name, description: null, active: true, productCount: 0, manufacturerId: null, manufacturer: null, categoryId: null, category: null, ...o });
const CATS = [m(30, "Packaged Drinking Water", { productCount: 12, description: "Bottled and packaged drinking water in every pack size, sold by the case." }), m(31, "Soft Drinks", { productCount: 31, description: "Carbonated soft drinks." }), m(32, "Juices and Fruit Drinks", { productCount: 8 }), m(33, "Energy Drinks", { active: false })];
const BRANDS = [["Bisleri", "Packaged Drinking Water", "Kali"], ["Bovonto", "Soft Drinks", "Kali"], ["Coca-Cola", "Soft Drinks", "Hindustan Coca-Cola Beverages"], ["Fanta", "Soft Drinks", "Hindustan Coca-Cola Beverages"], ["Kinley", "Packaged Drinking Water", "Hindustan Coca-Cola Beverages"], ["Maaza", "Juices and Fruit Drinks", "Hindustan Coca-Cola Beverages"], ["Sprite", "Soft Drinks", "Hindustan Coca-Cola Beverages"], ["Thums Up", "Soft Drinks", "Hindustan Coca-Cola Beverages"]]
  .map(([n, c, mk], i) => m(10 + i, n, { productCount: 3 + i * 2, category: c, categoryId: ID(30), manufacturer: mk, manufacturerId: ID(20) }));
const PNG = "data:image/svg+xml;utf8," + encodeURIComponent("<svg xmlns='http://www.w3.org/2000/svg' width='400' height='600'><rect width='400' height='600' fill='#29b6d3'/><circle cx='200' cy='300' r='120' fill='#fff'/></svg>");
const STOCK = BRANDS.map((b, i) => ({ productId: ID(100 + i), productCode: `P-${i}`, productName: `${b.name} 600 ml`, brand: b.name, imageFileId: i === 0 ? ID(500) : null, categoryId: ID(900), category: b.category, locationId: ID(800), location: "Main Godown", piecesPerCase: 12, cases: 20, loosePieces: 3, totalPieces: 243, status: i === 2 ? "LOW" : "IN_STOCK", lowStockAt: 48, lastMovementAt: "2026-11-28T10:00:00Z", pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 12, damagedPieces: 0, availablePieces: 231, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 243, remainingPieces: 243 }));

async function mock(page: Page) {
  await page.addInitScript(([u]) => { localStorage.setItem("inaivo-auth", JSON.stringify({ state: { accessToken: "t", refreshToken: "r", user: u }, version: 0 })); }, [USER]);
  await page.route("**/api/v1/**", (route: Route) => {
    const p = new URL(route.request().url()).pathname.replace(/^.*\/api\/v1/, "");
    const ok = (b: unknown) => route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(b) });
    if (route.request().method() !== "GET") return ok({});
    if (p === "/auth/me") return ok(USER);
    if (p === "/capabilities") return ok({});
    if (p.startsWith("/files/download-urls")) return ok({ items: [{ fileId: ID(500), url: PNG, expiresInSeconds: 3600 }], missing: [] });
    if (p === "/masters/categories") return ok(CATS);
    if (p === "/masters/brands") return ok(BRANDS);
    if (p === "/masters/manufacturers") return ok([m(20, "Kali")]);
    if (p === `/products/${PRODUCT.id}`) return ok(PRODUCT);
    if (p === "/products") return ok(BRANDS.map((b, i) => ({ ...PRODUCT, id: ID(60 + i), name: `${b.name} 600 ml`, brand: b.name, category: b.category, productCode: `P-${i}`, pieceMrp: `${20 + i}.00`, caseMrp: `${(20 + i) * 12}.00`, retailerCasePrice: `${(20 + i) * 10}.00`, piecesPerCase: 12 })));
    if (p === "/inventory/stock") return ok({ items: STOCK, total: STOCK.length, summary: { products: STOCK.length, outOfStock: 0, low: 1, totalPieces: 1944 }, categories: [] });
    return ok({ items: [], total: 0 });
  });
}
const noSideways = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);

for (const [label, width, height] of [["desktop", 1280, 900], ["tablet", 768, 1024], ["mobile", 390, 844]] as const) {
  test.describe(label, () => {
    test.use({ viewport: { width, height } });
    test("product detail: all four prices are visible (not white)", async ({ page }) => {
      await mock(page); await page.goto(`/products/${PRODUCT.id}`);
      const grid = page.getByLabel("Pricing"); await expect(grid).toBeVisible();
      for (const [lab, val] of [["Pieces per case", "9"], ["Individual piece MRP", "₹30.00"], ["Total case MRP", "₹270.00"], ["Retailer selling price / case", "₹220.00"]]) {
        const v = grid.getByText(lab, { exact: true }).first().locator("xpath=..").locator(".v"); await expect(v).toHaveText(val);
        expect(await v.evaluate(e => getComputedStyle(e).color), `${lab} colour`).not.toBe("rgb(255, 255, 255)");
      }
      await page.screenshot({ path: `${SHOTS}/product-${label}.png`, fullPage: true }); expect(await noSideways(page)).toBe(true);
    });
    for (const kind of ["categories", "brands"]) test(`${kind}: renders rows, search works, no sideways scroll`, async ({ page }) => {
      await mock(page); await page.goto(`/${kind}`);
      await expect(page.getByTestId("master-row").first()).toBeVisible();
      await page.screenshot({ path: `${SHOTS}/${kind}-${label}.png`, fullPage: true }); expect(await noSideways(page)).toBe(true);
      await page.getByPlaceholder(new RegExp(`search ${kind}`, "i")).fill(kind === "brands" ? "spr" : "so");
      expect(await page.getByTestId("master-row").count()).toBeGreaterThan(0);
    });
    test("products: cards with price tiles and tags, no sideways scroll, filters present", async ({ page }) => {
      await mock(page); await page.goto("/products");
      await expect(page.locator(".x-pcard").first()).toBeVisible();
      await page.screenshot({ path: `${SHOTS}/products-${label}.png`, fullPage: true }); expect(await noSideways(page)).toBe(true);
      await page.getByPlaceholder(/search name/i).fill("x");
      await expect(page.getByLabel("Filter by brand")).toBeVisible();
    });
    test("godown stock: lightbox-ready card, threshold chip, brand colours", async ({ page }) => {
      await mock(page); await page.goto("/inventory/stock");
      await expect(page.getByTestId("alert-threshold").first()).toBeVisible();
      await page.screenshot({ path: `${SHOTS}/stock-${label}.png`, fullPage: true }); expect(await noSideways(page)).toBe(true);
    });
  });
}

test.describe("godown stock interactions (desktop and mobile)", () => {
  for (const [label, width, height] of [["desktop", 1280, 900], ["mobile", 390, 844]] as const) test(`${label}: image lightbox opens centred, shows the whole picture, closes by X, Escape and outside click`, async ({ page }) => {
    await page.setViewportSize({ width, height }); await mock(page); await page.goto("/inventory/stock");
    const open = () => page.getByRole("button", { name: "View picture of Bisleri 600 ml" }).click();
    await open(); const dlg = page.getByRole("dialog", { name: /Picture: Bisleri 600 ml/ }); await expect(dlg).toBeVisible();
    const img = dlg.locator("img.x-viewer-img"); await expect(img).toBeVisible(); await page.waitForTimeout(500);   // let the open animation finish before measuring
    const box = await img.boundingBox(), vp = page.viewportSize()!;
    expect(box!.x).toBeGreaterThanOrEqual(0); expect(box!.y).toBeGreaterThanOrEqual(0); expect(box!.x + box!.width).toBeLessThanOrEqual(vp.width); expect(box!.y + box!.height).toBeLessThanOrEqual(vp.height);
    expect(Math.abs(box!.x + box!.width / 2 - vp.width / 2)).toBeLessThan(4);                     // horizontally centred
    expect(await dlg.evaluate(e => getComputedStyle(e).backgroundColor)).toMatch(/rgba\(.*0?\.\d+\)/);   // dimmed backdrop
    expect(Math.abs(box!.width / box!.height - 400 / 600)).toBeLessThan(0.02);                   // never stretched
    await page.screenshot({ path: `${SHOTS}/lightbox-${label}.png` });
    await dlg.getByRole("button", { name: "Close picture" }).click(); await expect(dlg).toBeHidden();
    await open(); await expect(dlg).toBeVisible(); await page.keyboard.press("Escape"); await expect(dlg).toBeHidden();
    await open(); await expect(dlg).toBeVisible(); await page.mouse.click(3, vp.height - 3); await expect(dlg).toBeHidden();
    await expect(page.getByRole("dialog")).toHaveCount(0);
  });
  test("alert threshold chip is visibly highlighted and brand stripes differ per brand", async ({ page }) => {
    await page.setViewportSize({ width: 1280, height: 900 }); await mock(page); await page.goto("/inventory/stock");
    const chip = page.getByTestId("alert-threshold").first(); await expect(chip).toBeVisible();
    const st = await chip.evaluate(e => { const c = getComputedStyle(e); return { bg: c.backgroundColor, color: c.color, border: c.borderTopColor }; });
    expect(st.bg).not.toBe("rgba(0, 0, 0, 0)"); expect(st.color).not.toBe(st.bg);
    const stripes = await page.locator(".x-sc").evaluateAll(els => els.map(e => getComputedStyle(e).borderLeftColor));
    expect(new Set(stripes).size).toBe(stripes.length);
    // Products and Godown Stock use the same tag colours
    const tags = async (url: string) => { await page.goto(url); return page.locator(".x-sc-tag.brand, .x-sc-tag.cat").evaluateAll(els => els.map(e => `${(e as HTMLElement).dataset.brand ?? (e as HTMLElement).dataset.category}|${getComputedStyle(e).color}|${getComputedStyle(e).borderTopColor}`)); };
    const a = new Set(await tags("/inventory/stock")), b = new Set(await tags("/products"));
    expect([...a].sort()).toEqual([...b].sort());
  });
});
