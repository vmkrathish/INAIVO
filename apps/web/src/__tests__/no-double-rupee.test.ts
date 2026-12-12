import { describe, expect, it } from "vitest";

// money() already returns "₹1,090.00". Prefixing another ₹ printed "₹₹0.00" on the customer dashboard.
const sources = import.meta.glob("../**/*.tsx", { query: "?raw", import: "default", eager: true }) as Record<string, string>;

describe("money formatting", () => {
  it("never prefixes a second rupee sign to money()", () => {
    const offenders = Object.entries(sources).filter(([f]) => !f.includes("__tests__")).filter(([, s]) => /₹\s*\$?\{\s*money\(/.test(s)).map(([f]) => f);
    expect(offenders).toEqual([]);
  });
});
