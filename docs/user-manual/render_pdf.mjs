// Renders INAIVO_User_Manual.html to INAIVO_User_Manual.pdf (A4) and PNG previews of each page, using the installed Google Chrome.
// Run:  node docs/user-manual/render_pdf.mjs   (uses @playwright/test from apps/web and the installed Google Chrome)
import path from "path";
import { fileURLToPath } from "url";
const here = path.dirname(fileURLToPath(import.meta.url));
const { chromium } = await import(path.join(here, "../../apps/web/node_modules/@playwright/test/index.mjs"));
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 794, height: 1123 }, deviceScaleFactor: 2 });
await page.goto("file://" + path.join(here, "INAIVO_User_Manual.html"));
await page.waitForTimeout(800);
await page.pdf({ path: path.join(here, "INAIVO_User_Manual.pdf"), format: "A4", printBackground: true, margin: { top: 0, right: 0, bottom: 0, left: 0 }, preferCSSPageSize: true });
// overflow check: every .page must contain all its content
const report = await page.evaluate(() => [...document.querySelectorAll(".page")].map((p, i) => {
  const foot = p.querySelector(".foot").getBoundingClientRect().top, pr = p.getBoundingClientRect();
  let low = 0; p.querySelectorAll(":scope > *:not(.foot), :scope > *:not(.foot) *").forEach(e => { const r = e.getBoundingClientRect(); if (r.height > 0) low = Math.max(low, r.bottom); });
  return { page: i + 1, contentBottomPx: Math.round(low - pr.top), footerTopPx: Math.round(foot - pr.top), overflowPx: Math.round(low - foot) };
}));
console.log(JSON.stringify(report));
await browser.close();
