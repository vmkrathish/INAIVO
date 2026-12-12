import { describe, expect, it } from "vitest";
import { BRAND_TINTS, CATEGORY_TINTS, NEUTRAL_TINT, brandTint, categoryTint, contrast } from "../lib/tag-colors.ts";

describe("tag colours", () => {
  it("every tint keeps text readable (WCAG AA, 4.5:1)", () => {
    for (const t of [NEUTRAL_TINT, ...Object.values(BRAND_TINTS), ...Object.values(CATEGORY_TINTS)]) expect(contrast(t.fg, t.bg)).toBeGreaterThanOrEqual(4.5);
  });
  it("maps the named brands and ignores case, spaces and punctuation", () => {
    expect(brandTint("Coca-Cola")).toBe(brandTint("coca cola"));
    expect(brandTint("Thums Up")).toBe(brandTint("THUMSUP"));
    for (const b of ["Bisleri", "Bovonto", "Coca-Cola", "Fanta", "Kinley", "Maaza", "Sprite", "Thums Up"]) expect(brandTint(b)).not.toBe(NEUTRAL_TINT);
  });
  it("gives each named brand its own colour", () => {
    const names = ["Bisleri", "Bovonto", "Coca-Cola", "Fanta", "Kinley", "Maaza", "Sprite", "Thums Up"];
    expect(new Set(names.map(n => brandTint(n).accent)).size).toBe(names.length);
  });
  it("unknown or missing names get the same neutral fallback every time", () => {
    expect(brandTint("Some New Brand")).toBe(NEUTRAL_TINT);
    expect(brandTint(null)).toBe(NEUTRAL_TINT);
    expect(categoryTint("Mystery")).toBe(NEUTRAL_TINT);
  });
  it("maps categories, and no category shares a colour with a brand", () => {
    for (const c of ["Packaged Drinking Water", "Soft Drinks", "Juices and Fruit Drinks"]) expect(categoryTint(c)).not.toBe(NEUTRAL_TINT);
    const brandAccents = new Set(Object.values(BRAND_TINTS).map(t => t.accent));
    for (const t of Object.values(CATEGORY_TINTS)) expect(brandAccents.has(t.accent)).toBe(false);
  });
});
