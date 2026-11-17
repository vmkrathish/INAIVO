import { describe as suite, expect, it } from "vitest";
import { check, describe, normalize, thresholdPieces, totalFor } from "./qty.ts";

suite("quantity conversion", () => {
  it("normalises loose pieces into complete cases", () => {
    expect(normalize("1", "456", 24)).toEqual({ cases: 20, loose: 0, total: 480 });
    expect(normalize("2", "6", 12)).toEqual({ cases: 2, loose: 6, total: 30 });
    expect(normalize("2", "5", 1)).toEqual({ cases: 7, loose: 0, total: 7 });
    expect(normalize("2", "6", 40)).toEqual({ cases: 2, loose: 6, total: 86 });
  });
  it("handles pack sizes 1, 12, 24, 40", () => {
    for (const per of [1, 12, 24, 40]) expect(normalize("0", String(per * 3 + 1), per)).toEqual(per === 1 ? { cases: 4, loose: 0, total: 4 } : { cases: 3, loose: 1, total: per * 3 + 1 });
  });
  it("rejects invalid entries", () => {
    expect(totalFor("-1", "0", 12)).toBeNull();
    expect(totalFor("1.5", "0", 12)).toBeNull();
    expect(totalFor("abc", "", 12)).toBeNull();
    expect(totalFor("2", "", null)).toBeNull();
    expect(totalFor("999999999", "999999999", 40)).toBeNull();
  });
  it("validates against available stock", () => {
    expect(check("7", "0", 24, 168)).toEqual({ ok: true, total: 168 });
    expect(check("8", "0", 24, 168).ok).toBe(false);
    expect(check("7", "1", 24, 168).ok).toBe(false);
    expect(check("0", "0", 24, 168).ok).toBe(false);
    const r = check("8", "", 24, 168);
    expect(!r.ok && r.message).toContain("7 cases (168 pieces)");
  });
  it("converts a threshold", () => {
    expect(thresholdPieces("2", "4", 12)).toBe(28);
    expect(describe(28, 12)).toBe("2 cases + 4 pieces (28 pieces)");
    expect(describe(1200, 12)).toBe("100 cases (1,200 pieces)");
    expect(describe(5, null)).toBe("5 pieces");
  });
});
