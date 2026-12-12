import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test, type Page, type Route } from "@playwright/test";

/** The four invoice views (on-screen sheet, Preview PDF, Print, Download PDF) built from ONE fictional invoice.
 *  Generate the samples first (they use the real PDF renderer):  cd backend && python scripts/make_invoice_view_samples.py /tmp/inv_views
 *  Then:  PLAYWRIGHT_CHROMIUM_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npx playwright test e2e/invoice-views.spec.ts
 *  The API is mocked: the sheet's JSON and the PDF bytes come from the sample files; nothing is read from or written to a real database. */
const DIR = process.env.INV_VIEWS_DIR ?? "/tmp/inv_views";
const SHOTS = join(DIR, "shots");
mkdirSync(SHOTS, { recursive: true });
const USER = { id: "11111111-1111-4111-8111-111111111111", fullName: "Test Administrator", email: "admin@example.test", phone: "9000000000", role: "ADMIN", mustChangePassword: false,
  permissions: ["agency:read", "invoice:read", "invoice:manage", "invoice:share", "invoice:cancel", "order:read", "customer:read"] };
const SCENARIOS = ["issued_bank", "draft_nobank", "issued_partialbank"] as const;
const load = (n: string) => ({ json: JSON.parse(readFileSync(join(DIR, `${n}.json`), "utf8")) as Record<string, any>, pdf: readFileSync(join(DIR, `${n}.pdf`)) });
const pdfText = (n: string) => execFileSync("pdftotext", [join(DIR, `${n}.pdf`), "-"], { encoding: "utf8" }).replace(/\s+/g, " ");
const norm = (s: string) => s.replace(/\s+/g, " ");

async function mock(page: Page, n: string, hits: { pdf: number }) {
  const { json, pdf } = load(n);
  await page.addInitScript(([u]) => { localStorage.setItem("inaivo-auth", JSON.stringify({ state: { accessToken: "t", refreshToken: "r", user: u }, version: 0 })); }, [USER]);
  await page.route("**/api/v1/**", (route: Route) => {
    const p = new URL(route.request().url()).pathname.replace(/^.*\/api\/v1/, "");
    const ok = (b: unknown) => route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(b) });
    if (p === `/invoices/${json.id}/pdf`) { hits.pdf++; return route.fulfill({ status: 200, contentType: "application/pdf", body: pdf }); }
    if (p === `/invoices/${json.id}`) return ok(json);
    if (p === "/auth/me") return ok(USER);
    if (p === "/capabilities") return ok({ agencyAddressDetail: true });
    return ok({ items: [], total: 0, page: 1, pageSize: 20 });
  });
}

for (const n of SCENARIOS) {
  test.describe(n, () => {
    test("the sheet and the server PDF carry the same invoice information", async ({ page }) => {
      const hits = { pdf: 0 }; await mock(page, n, hits);
      const { json } = load(n); const ag = json.agency, draft = json.displayStatus === "DRAFT";
      await page.setViewportSize({ width: 1280, height: 1000 });
      await page.goto(`/invoices/${json.id}`);
      const sheet = page.getByTestId("invoice-sheet"); await expect(sheet).toBeVisible();
      const screen = norm(await sheet.innerText()), pdf = pdfText(n);
      const both = ["SRS Agencies", "Prices Inclusive of GST", "Gross Product Amount", "Round Off", "Current Invoice Amount", "Previous Outstanding", "Total Payable", "Payment Received", "Remaining Balance",
        "Bisleri 1L", "Kinley Club Soda 750 ml", "Coca-Cola Original Taste", "Extra Long Description For Wrapping", "1,885.00", "Taxable Value", "CGST (incl.)", "SGST (incl.)", "44.88", "1,795.24",
        "( Authorized Signatory )", "Recipient's Signature", "For SRS Agencies", "Computer generated document", "KONGU MAHAL", "CUS-100000000003", "33BBUPK9981Q1ZC", "02-00-15 PM", "29/11/2026",
        "Thank you for your business.", "I/We certify that the goods mentioned above are warranted.", "One Thousand"];
      for (const t of both) { expect(screen, `sheet lacks "${t}"`).toContain(t); expect(pdf, `PDF lacks "${t}"`).toContain(t); }
      if (draft) { for (const v of [screen, pdf]) { expect(v).toContain("NOT A TAX INVOICE"); expect(v).not.toMatch(/(^|[^T] )TAX INVOICE(?! )/); } }
      else for (const v of [screen, pdf]) { expect(v).toContain("TAX INVOICE"); expect(v).not.toContain("NOT A TAX INVOICE"); }
      for (const [label, value] of [["Bank Name", ag.bankName], ["Account Number", ag.bankAccountNumber], ["IFSC Code", ag.bankIfsc]] as const) {
        if (value) for (const v of [screen, pdf]) { expect(v).toContain(value); expect(v).toContain(label); } else for (const v of [screen, pdf]) expect(v, `${label} must not print when empty`).not.toContain(`${label} :`);
      }
      if (!ag.bankName && !ag.bankAccountNumber && !ag.bankIfsc) for (const v of [screen, pdf]) expect(v).not.toContain("Bank Details");
      for (const v of [screen, pdf]) { expect(v).not.toMatch(/undefined|null|NaN/); }
      expect(screen).not.toContain("(Prices Inclusive of GST)");
    });

    test("signature, bank and totals blocks line up and do not overlap", async ({ page }) => {
      await mock(page, n, { pdf: 0 }); const { json } = load(n);
      await page.setViewportSize({ width: 1280, height: 1000 }); await page.goto(`/invoices/${json.id}`);
      await expect(page.getByTestId("invoice-sheet")).toBeVisible();
      const r = await page.evaluate(() => {
        const b = (e?: Element | null) => { const x = e?.getBoundingClientRect(); return x ? { l: x.left, r: x.right, t: x.top, b: x.bottom, cx: (x.left + x.right) / 2 } : null; };
        const q = (s: string) => document.querySelector(s);
        return { authRule: b(q('[data-testid="sign-authorized"] .x-sheet-rule')), recRule: b(q('[data-testid="sign-recipient"] .x-sheet-rule')), forLine: b(q(".x-sheet-for")), bank: b(q(".x-sheet-bank")),
          tot: b(q(".x-sheet-totals-wrap")), incl: b(q(".x-sheet-incl i")), totals: b(q(".x-sheet-totals")), foot: b(q(".x-sheet-foot")), sheet: b(q(".x-sheet")), authBlock: b(q('[data-testid="sign-authorized"]')) };
      });
      expect(r.authRule && r.recRule && r.tot && r.foot && r.sheet && r.forLine && r.incl).toBeTruthy();
      expect(Math.abs(r.authRule!.t - r.recRule!.t), "the two signature lines sit on one baseline").toBeLessThanOrEqual(1);
      expect(r.recRule!.l, "recipient signature is to the right of the authorized one").toBeGreaterThan(r.authRule!.r);
      expect(r.recRule!.r, "recipient signature does not touch the totals").toBeLessThan(r.tot!.l);
      expect(r.forLine!.t, "'For <agency>' is BENEATH the authorized signature line").toBeGreaterThanOrEqual(r.authRule!.b);
      expect(Math.abs(r.forLine!.cx - r.authRule!.cx), "'For <agency>' is centred under the authorized line").toBeLessThanOrEqual(3);
      expect(Math.abs(r.incl!.cx - r.tot!.cx), "'Prices Inclusive of GST' is centred over the totals").toBeLessThanOrEqual(3);
      if (r.bank) { expect(r.bank.r).toBeLessThan(r.tot!.l); expect(r.bank.b).toBeLessThanOrEqual(r.authRule!.t); }
      expect(r.foot!.b).toBeLessThanOrEqual(r.sheet!.b); expect(r.tot!.r).toBeLessThanOrEqual(r.foot!.r); expect(r.authBlock!.b).toBeLessThanOrEqual(r.foot!.b);
      await page.getByTestId("invoice-sheet").screenshot({ path: join(SHOTS, `sheet_${n}_1280.png`) });
    });

    test("the PDF is one A4 portrait page and the sheet has the same A4 proportions", async ({ page }) => {
      await mock(page, n, { pdf: 0 }); const { json } = load(n);
      const info = execFileSync("pdfinfo", ["-box", join(DIR, `${n}.pdf`)], { encoding: "utf8" });
      expect(info).toMatch(/Pages:\s+1\b/); expect(info).toMatch(/Page size:\s+595\.276 x 841\.89 pts \(A4\)/);
      expect(info).toMatch(/MediaBox:\s+0\.00\s+0\.00\s+595\.28\s+841\.89/); expect(info).toMatch(/CropBox:\s+0\.00\s+0\.00\s+595\.28\s+841\.89/);
      await page.setViewportSize({ width: 1280, height: 1000 }); await page.goto(`/invoices/${json.id}`);
      const sheet = page.getByTestId("invoice-sheet"); await expect(sheet).toBeVisible();
      const box = (await sheet.boundingBox())!;
      expect(Math.abs(box.height / box.width - 297 / 210), "sheet is A4 portrait (210 x 297)").toBeLessThan(0.02);
      const gap = await page.evaluate(() => { const t = document.querySelector(".x-sheet-table-wrap")!.getBoundingClientRect(), f = document.querySelector(".x-sheet-foot")!.getBoundingClientRect(); return f.top - t.bottom; });
      expect(Math.abs(gap), "the table runs down to the totals (no empty band)").toBeLessThanOrEqual(2);
    });

    test("Preview, Print and Download all fetch the same fresh server PDF", async ({ page }) => {
      const hits = { pdf: 0 }; await mock(page, n, hits); const { json, pdf } = load(n);
      await page.addInitScript(() => { (window as any).__opened = []; window.open = ((u: string) => { (window as any).__opened.push(u); return null; }) as never; });
      await page.setViewportSize({ width: 1280, height: 1000 }); await page.goto(`/invoices/${json.id}`);
      await expect(page.getByTestId("invoice-sheet")).toBeVisible();
      const [dl] = await Promise.all([page.waitForEvent("download"), page.getByRole("button", { name: "Download PDF" }).click()]);
      const path = await dl.path(); expect(readFileSync(path!).equals(pdf), "downloaded file is byte-identical to the server PDF").toBe(true);
      expect(hits.pdf).toBe(1);
      await page.getByRole("button", { name: /Preview PDF|Open PDF/ }).click();
      await expect(page.getByRole("dialog", { name: /Invoice PDF/ })).toBeVisible(); expect(hits.pdf, "Preview asks the server again (no cached copy)").toBe(2);
      await page.keyboard.press("Escape");
      await page.getByRole("button", { name: "Print" }).click();
      await expect.poll(() => hits.pdf).toBe(3);
      await page.waitForFunction(() => !!document.querySelector('iframe[title="Invoice PDF for printing"]') || ((window as any).__opened ?? []).length > 0);
      const same = await page.evaluate(async (len) => {
        const f = document.querySelector<HTMLIFrameElement>('iframe[title="Invoice PDF for printing"]'); const u = f?.src ?? (window as any).__opened?.[0];
        if (!u) return "no frame and nothing opened"; try { const b = await (await fetch(u)).arrayBuffer(); return b.byteLength === len ? true : `length ${b.byteLength} != ${len}`; } catch (e) { return `fetch failed: ${String(e)}`; }
      }, pdf.length);
      expect(same, "Print hands the browser the same PDF bytes").toBe(true);
    });
  });
}

for (const width of [320, 390, 768]) {
  test(`the sheet fits a ${width}px screen without sideways scrolling`, async ({ page }) => {
    await mock(page, "issued_bank", { pdf: 0 }); const { json } = load("issued_bank");
    await page.setViewportSize({ width, height: 900 }); await page.goto(`/invoices/${json.id}`);
    await expect(page.getByTestId("invoice-sheet")).toBeVisible(); await page.waitForTimeout(300);
    const m = await page.evaluate(() => ({ vw: document.documentElement.clientWidth, sw: document.documentElement.scrollWidth }));
    expect(m.sw).toBeLessThanOrEqual(m.vw);
    await page.screenshot({ path: join(SHOTS, `page_issued_bank_${width}.png`), fullPage: true });
  });
}

test("a draft is clearly marked and never labelled a tax invoice", async ({ page }) => {
  await mock(page, "draft_nobank", { pdf: 0 }); const { json } = load("draft_nobank");
  await page.setViewportSize({ width: 1280, height: 1000 }); await page.goto(`/invoices/${json.id}`);
  await expect(page.getByTestId("invoice-sheet")).toBeVisible();
  await expect(page.getByTestId("tax-invoice-label")).toHaveCount(0);
  await expect(page.locator(".x-sheet-mark")).toHaveText("DRAFT");
  writeFileSync(join(SHOTS, "ok.txt"), "ok");
});
