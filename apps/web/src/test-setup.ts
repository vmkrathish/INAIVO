import { startup } from "./lib/session.ts";

// Tests run without the 1.6 s opening hold unless a test (opening.test.tsx) turns it on.
startup.openingMs = 0;
