import { defineConfig } from "@playwright/test";

// Expects the backend on :8000 and the web dev server on :5173 (see README).
// PLAYWRIGHT_CHROMIUM_PATH lets you reuse an already-installed Chromium.
export default defineConfig({
  testDir: "./e2e",
  timeout: 30_000,
  workers: 1,
  use: {
    baseURL: process.env.E2E_BASE_URL ?? "http://localhost:5173",
    screenshot: "only-on-failure",
    launchOptions: process.env.PLAYWRIGHT_CHROMIUM_PATH ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM_PATH } : {},
  },
});
