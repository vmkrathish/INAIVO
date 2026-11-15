// Signs in to the running Flutter web app and saves screenshots at desktop, tablet and phone sizes.
// usage: IDENT=9100000001 PASS=... [APP=http://localhost:5174] [OUT=docs/screenshots/flutter-web] node tool/screenshots.mjs [route ...]
// Uses the web app's Playwright and the installed Chrome. Credentials come from the environment and are never stored.
import { createRequire } from 'node:module';
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const { chromium } = createRequire(import.meta.url)(path.resolve(here, '../../../node_modules/.pnpm/node_modules/playwright'));   // the workspace's Playwright (installed by pnpm)
const app = process.env.APP ?? 'http://localhost:5174';
const out = path.resolve(here, '../../..', process.env.OUT ?? 'docs/screenshots/flutter-web');
fs.mkdirSync(out, { recursive: true });
const routes = process.argv.slice(2).length ? process.argv.slice(2) : ['/'];
const sizes = [['desktop', 1440, 900], ['tablet', 820, 1180], ['mobile', 390, 844]];

const browser = await chromium.launch({ channel: 'chrome', headless: true });
for (const [name, width, height] of sizes) {
  const ctx = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2 });
  const page = await ctx.newPage();
  await page.goto(`${app}/#/sign-in`);
  await page.waitForTimeout(6000);
  await page.keyboard.press('Tab'); await page.keyboard.type(process.env.IDENT ?? '');
  await page.keyboard.press('Tab'); await page.keyboard.type(process.env.PASS ?? '');
  await page.keyboard.press('Enter');
  await page.waitForTimeout(6000);
  for (const r of routes) {
    await page.goto(`${app}/#${r}`);
    await page.waitForTimeout(r === '/' ? 3000 : 5000);
    const file = path.join(out, `${r === '/' ? 'dashboard' : r.replace(/[^a-z0-9]+/gi, '-').replace(/^-|-$/g, '')}-${name}.png`);
    await page.screenshot({ path: file });
    console.log('saved', file);
  }
  await ctx.close();
}
await browser.close();
