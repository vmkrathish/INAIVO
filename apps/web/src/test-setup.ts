import { startup } from "./lib/session.ts";

// Tests run without the 1.6 s opening hold unless a test (opening.test.tsx) turns it on.
startup.openingMs = 0;

// Testing Library's default 1 s wait for findBy/waitFor is shorter than a form save or a page render takes when many test files share a busy machine
// (seen: a PUT issued ~1.1 s after the click failed a 1 s waitFor). A longer ceiling only matters when something is slow; a passing test is not slower.
import { configure } from "@testing-library/react";
configure({ asyncUtilTimeout: 5000 });

// A unit test must never reach a real server. A developer's .env.local can point VITE_API_BASE_URL at the hosted backend, and a test that renders a page without
// stubbing fetch would then send real requests: the server answered 401, the session layer tried to refresh, and the (fake) session was cleared in the middle of whichever
// test was running (an intermittent failure under load). vite.config.ts pins the base URL to an unresolvable host, and this makes any request a test did not stub fail
// at once like an offline network. Tests that need a response stub fetch themselves (vi.spyOn(globalThis, "fetch")), which replaces this default.
globalThis.fetch = (() => Promise.reject(new TypeError("Network disabled in unit tests: stub fetch"))) as typeof fetch;
