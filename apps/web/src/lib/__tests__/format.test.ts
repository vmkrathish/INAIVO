import { describe, expect, it } from "vitest";
import { caseMrpText, fromPaise, generatePassword, money, toPaise } from "../format.ts";

describe("money formatting and exact arithmetic", () => {
  it("groups Indian style and keeps two decimals", () => {
    expect(money("300")).toBe("₹300.00"); expect(money("1234567.5")).toBe("₹12,34,567.50"); expect(money("0.07")).toBe("₹0.07"); expect(money(null)).toBe("—");
  });
  it("converts to paise without floating point", () => {
    expect(toPaise("40")).toBe(4000n); expect(toPaise("40.5")).toBe(4050n); expect(toPaise("0.1")).toBe(10n); expect(toPaise("40.123")).toBeNull(); expect(toPaise("-1")).toBeNull(); expect(toPaise("abc")).toBeNull();
    expect(fromPaise(5n)).toBe("0.05"); expect(fromPaise(35000n)).toBe("350.00");
  });
  it("calculates the case MRP exactly: the agreed example is 10 pieces x 40 = 400", () => {
    expect(caseMrpText("40", 10)).toBe("400.00"); expect(caseMrpText("45.50", 9)).toBe("409.50"); expect(caseMrpText("0.10", 3)).toBe("0.30"); expect(caseMrpText("40", 0)).toBeNull(); expect(caseMrpText("x", 3)).toBeNull();
  });
  it("generates a 16 character password from an unambiguous alphabet", () => {
    const p = generatePassword(); expect(p).toHaveLength(16); expect(p).toMatch(/^[A-HJ-NP-Za-km-z2-9]+$/); expect(generatePassword()).not.toBe(p);
  });
});
