import { describe, expect, it } from "vitest";
import { BillRequestList } from "@inaivo/contracts";

// A salesman is not a reviewer, so the server sends awaitingReview: null. The list (and the salesman dashboard) must still load.
describe("BillRequestList contract", () => {
  it("accepts a null awaitingReview (salesman) as well as a number (reviewer) or no key", () => {
    expect(BillRequestList.safeParse({ items: [], total: 0, awaitingReview: null }).success).toBe(true);
    expect(BillRequestList.safeParse({ items: [], total: 0, awaitingReview: 3 }).success).toBe(true);
    expect(BillRequestList.safeParse({ items: [], total: 0 }).success).toBe(true);
  });
  it("still rejects a non-numeric awaitingReview", () => {
    expect(BillRequestList.safeParse({ items: [], total: 0, awaitingReview: "x" }).success).toBe(false);
  });
});
