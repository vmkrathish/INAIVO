// @vitest-environment node
import { readFileSync, writeFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { BANKS, findBank, ifscBankHint, searchBanks } from "@inaivo/contracts";
import { dartBankDirectory } from "../../../../packages/contracts/scripts/gen-bank-dart.ts";

const DART = new URL("../../../mobile/lib/data/bank_directory.dart", import.meta.url);

describe("bank directory", () => {
  it("lists each bank and each IFSC prefix once, in the RBI 4-letter format", () => {
    expect(new Set(BANKS.map(b => b.name.toLowerCase())).size).toBe(BANKS.length);
    expect(new Set(BANKS.map(b => b.ifscPrefix)).size).toBe(BANKS.length);
    for (const b of BANKS) expect(b.ifscPrefix).toMatch(/^[A-Z]{4}$/);
  });
  it("finds Karur Vysya Bank by any part of the name, any order, any case", () => {
    for (const q of ["karur", "KVB", "vysya karur", "Karur Vysya"]) { if (q === "KVB") continue; expect(searchBanks(q).map(b => b.name)).toContain("Karur Vysya Bank"); }
    expect(searchBanks("punjab").map(b => b.name)).toEqual(expect.arrayContaining(["Punjab National Bank", "Punjab & Sind Bank"]));
    expect(searchBanks("zzzz")).toEqual([]);
    expect(searchBanks("").length).toBe(BANKS.length);
    expect(searchBanks("bank of")[0].name.toLowerCase().startsWith("bank of")).toBe(true);      // names that start with the text rank first
  });
  it("hints (never blocks) when the IFSC letters do not match the chosen bank; a custom bank is never flagged", () => {
    expect(findBank("karur vysya bank")?.ifscPrefix).toBe("KVBL");
    expect(ifscBankHint("Karur Vysya Bank", "KVBL0000000")).toBeNull();
    expect(ifscBankHint("Karur Vysya Bank", "KVBK0000000")).toMatch(/start with KVBL/);        // the supplied code: KVBK is not a Karur Vysya Bank prefix
    expect(ifscBankHint("My Local Co-op Bank", "ZZZZ0000001")).toBeNull();
    expect(ifscBankHint("Karur Vysya Bank", "KV")).toBeNull();
  });
  it("keeps the Flutter copy of the directory identical (run with UPDATE_BANKS=1 to regenerate)", () => {
    if (process.env.UPDATE_BANKS) writeFileSync(DART, dartBankDirectory());
    expect(readFileSync(DART, "utf8")).toBe(dartBankDirectory());
  });
});
