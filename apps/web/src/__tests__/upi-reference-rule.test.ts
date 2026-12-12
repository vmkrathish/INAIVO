import { describe, expect, it } from "vitest";
import { validUpiRef } from "../features/payments/types.ts";

// Same vectors as the Flutter test, FastAPI's normalize_reference + the shared regex, and PostgreSQL's payment_reference_ok().
const accept = ["UTR123456", "  abc123  ", "a".repeat(40), "ab.c_d@e/f-g", "UPI-123", "\tUTR123456\n", " UTR123456 ", "abcdef", "ABC/12345", "ab@ok12"];
const refuse = ["abc12", "a".repeat(41), "_abc123", ".abc123", "abc 123", "abc#123", "", "   ", "abcde", "é12345", "-abcdef"];
describe("UPI transaction reference rule", () => {
  it.each(accept)("accepts %j", v => expect(validUpiRef(v)).toBe(true));
  it.each(refuse)("refuses %j", v => expect(validUpiRef(v)).toBe(false));
});
