import { describe, expect, it } from "vitest";
import { DEFAULT_CENTER, DEFAULT_ZOOM, guardPinch } from "../components/map/leaflet-base.ts";
import { DEFAULT_TEMPORARY_PASSWORD, PASSWORD_MIN_LENGTH } from "@inaivo/contracts";

describe("map defaults", () => {
  it("opens on Sankagiri, Salem District, with a zoom that shows the town and its surroundings", () => {
    expect(DEFAULT_CENTER).toEqual([11.444814, 78.004414]);
    expect(DEFAULT_ZOOM).toBeGreaterThanOrEqual(12);
    expect(DEFAULT_ZOOM).toBeLessThanOrEqual(14);
  });
});

describe("two-finger pinch on the map", () => {
  const touch = (type: string, n: number) => {
    const e = new Event(type, { bubbles: true, cancelable: true }) as Event & { touches: unknown[] };
    e.touches = Array.from({ length: n }, () => ({}));
    return e;
  };

  it("is stopped from zooming the page, while a one-finger drag is left to the map", () => {
    const el = document.createElement("div");
    guardPinch(el);
    const pinch = touch("touchmove", 2), drag = touch("touchmove", 1);
    el.dispatchEvent(pinch); el.dispatchEvent(drag);
    expect(pinch.defaultPrevented).toBe(true);
    expect(drag.defaultPrevented).toBe(false);
    const down = touch("touchstart", 2);
    el.dispatchEvent(down);
    expect(down.defaultPrevented).toBe(true);
  });

  it("blocks Safari's page-zoom gesture events from the map only", () => {
    const el = document.createElement("div"), outside = document.createElement("div");
    guardPinch(el);
    for (const g of ["gesturestart", "gesturechange", "gestureend"]) {
      const inside = new Event(g, { cancelable: true }), out = new Event(g, { cancelable: true });
      el.dispatchEvent(inside); outside.dispatchEvent(out);
      expect(inside.defaultPrevented).toBe(true);
      expect(out.defaultPrevented).toBe(false);
    }
    expect(el.style.touchAction).toBe("none");
  });
});

describe("standard temporary password", () => {
  it("is srs2026, lowercase, and long enough to be accepted by the server", () => {
    expect(DEFAULT_TEMPORARY_PASSWORD).toBe("srs2026");
    expect(DEFAULT_TEMPORARY_PASSWORD.length).toBeGreaterThanOrEqual(PASSWORD_MIN_LENGTH);
  });
});
