import { defineConfig } from "vitest/config";
import { loadEnv } from "vite";
import react from "@vitejs/plugin-react";
export default defineConfig(({ mode }) => {
  // Dev proxy target: API_PROXY if given, else the hosted API named by VITE_API_BASE_URL, else the production API on Render. There is no local default.
  const hosted = loadEnv(mode, process.cwd(), "VITE_").VITE_API_BASE_URL?.trim().replace(/\/+$/, "");
  const target = process.env.API_PROXY ?? (hosted || "https://inaivo.onrender.com");
  // Review mode (VITE_REVIEW_MODE=1): the dev server itself refuses every /api request that is not a read, so even a script, curl or another tab pointed at this port cannot change the hosted system through
  // the proxy. Signing in, refreshing and signing out are the only exceptions. (The browser app refuses the same requests before sending them: src/lib/api.ts.)
  const review = String(process.env.VITE_REVIEW_MODE ?? loadEnv(mode, process.cwd(), "VITE_").VITE_REVIEW_MODE ?? "") === "1";
  const replica = review && String(process.env.VITE_REVIEW_SOURCE ?? loadEnv(mode, process.cwd(), "VITE_").VITE_REVIEW_SOURCE ?? "") === "replica";
  const reviewGuard = {
    name: "inaivo-review-read-only",
    configureServer(server: { middlewares: { use: (fn: (req: { url?: string; method?: string }, res: { statusCode: number; setHeader: (k: string, v: string) => void; end: (b: string) => void }, next: () => void) => void) => void } }) {
      if (!review) return;
      server.middlewares.use((req, res, next) => {
        const path = (req.url ?? "").split("?")[0].replace(/\/+$/, ""), method = (req.method ?? "GET").toUpperCase();
        const read = method === "GET" || method === "HEAD" || method === "OPTIONS", auth = ["/api/v1/auth/login", "/api/v1/auth/refresh", "/api/v1/auth/logout"].includes(path);
        if (!path.startsWith("/api") || read || auth) return next();
        res.statusCode = 403; res.setHeader("Content-Type", "application/json");
        res.end(JSON.stringify({ code: "REVIEW_READ_ONLY", message: `Disabled for review: this request would change ${replica ? "the sanitized local copy of production data" : "real production data"}, so it was not sent.` }));
      });
    },
  };
  return {
  plugins: [react(), reviewGuard],
  server: { port: 5173, proxy: { "/api": { target, changeOrigin: true, secure: true } } },
  test: { environment: "jsdom", globals: true, setupFiles: ["./src/test-setup.ts"], env: { VITE_API_BASE_URL: "http://api.test.invalid" }, exclude: ["e2e/**", "node_modules/**", "dist/**"] },
  };
});
