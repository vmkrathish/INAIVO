import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { normalize, toPieces, lineAmount, formatINR, type Packaging } from "../src/index.ts";

const v = JSON.parse(readFileSync(new URL("../vectors.json", import.meta.url), "utf8"));

test("shared vectors: normalize", () => {
  for (const c of v.normalize) assert.deepEqual(normalize(c.packaging as Packaging, c.pieces), { cases: c.cases, pieces: c.loose });
});
test("shared vectors: toPieces", () => {
  for (const c of v.toPieces) assert.equal(toPieces(c.packaging as Packaging, c.entry), c.pieces);
});
test("shared vectors: line amounts", () => {
  for (const c of v.lineAmountPaise) assert.equal(lineAmount(BigInt(c.casePricePaise), c.packaging as Packaging, c.pieces), BigInt(c.amountPaise));
});
test("shared vectors: INR formatting", () => {
  for (const c of v.formatINR) assert.equal(formatINR(BigInt(c.paise)), c.text);
});
