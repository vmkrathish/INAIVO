import React from "react";
import { createRoot } from "react-dom/client";
import { BrowserRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { App } from "./app.tsx";
import { ToastProvider } from "./components/ui.tsx";
import { ApiError, wakeServer } from "./lib/api.ts";
import { resetCacheOnUserChange } from "./lib/query-reset.ts";
import "./styles.css";

/** Retry once, and only for a failure that may be momentary (connection dropped, server error). A timeout already waited a full minute, and a 4xx will not change on a retry. */
const retry = (count: number, e: unknown) => count < 1 && (!(e instanceof ApiError) || e.code === "NETWORK" || e.status >= 500);
const qc = new QueryClient({ defaultOptions: { queries: { retry, retryDelay: 800, refetchOnWindowFocus: false, staleTime: 15_000 } } });
resetCacheOnUserChange(qc);
wakeServer();

createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <QueryClientProvider client={qc}>
      <ToastProvider><BrowserRouter><App /></BrowserRouter></ToastProvider>
    </QueryClientProvider>
  </React.StrictMode>,
);
