import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import ShopLocationPicker from "../components/map/ShopLocationPicker.tsx";
import { geoErrorMessage, LocationFailure, type GeoHit, type GeoLookup } from "../lib/geo.ts";

// The picker only ever reports latitude/longitude. It has no address output and never reads a position back into an address.
function setup(over: { geo?: Partial<GeoLookup>; locate?: () => Promise<{ latitude: number; longitude: number }> } = {}) {
  const geo: GeoLookup = { search: vi.fn().mockResolvedValue([] as GeoHit[]), ...over.geo };
  const locate = over.locate ?? vi.fn().mockResolvedValue({ latitude: 11.7401, longitude: 78.9594 });
  const onChange = vi.fn();
  const r = render(<ShopLocationPicker latitude="" longitude="" onChange={onChange} geo={geo} locate={locate} />);
  return { geo, locate, onChange, ...r };
}

describe("Use current location", () => {
  it("shows the GPS accuracy after a fix", async () => {
    const { onChange } = setup({ locate: () => Promise.resolve({ latitude: 11.74, longitude: 78.96, accuracy: 12.4 }) });
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(screen.getByTestId("gps-accuracy").textContent).toContain("±12 m"));
    expect(onChange).toHaveBeenCalledWith("11.740000", "78.960000");
  });

  it("shows no accuracy when the device does not report one", async () => {
    setup();
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(screen.getByText(/Pin placed at your current location/)).toBeTruthy());
    expect(screen.queryByTestId("gps-accuracy")).toBeNull();
  });

  it("asks for nothing until the button is clicked", () => {
    const { locate, geo, onChange } = setup();
    expect(locate).not.toHaveBeenCalled(); expect(geo.search).not.toHaveBeenCalled(); expect(onChange).not.toHaveBeenCalled();
    expect(screen.getByTestId("use-current-location")).toBeTruthy();
  });

  it("a click sets the two coordinates only; nothing is looked up or filled in", async () => {
    const { locate, geo, onChange } = setup();
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(onChange).toHaveBeenCalledWith("11.740100", "78.959400"));
    expect(locate).toHaveBeenCalledTimes(1);
    expect(onChange).toHaveBeenCalledTimes(1);
    expect(geo.search).not.toHaveBeenCalled();
    expect(Object.keys(geo)).toEqual(["search"]);          // there is no reverse lookup to call
    expect(screen.queryByTestId("address-note")).toBeNull();
    expect(screen.queryByTestId("refresh-address")).toBeNull();
    expect(screen.queryByText(/Use address from map/)).toBeNull();
  });

  it.each([["denied", /blocked/], ["unavailable", /not available right now/], ["timeout", /GPS fix/], ["unsupported", /cannot give a location/]] as const)("%s shows a clear message and changes nothing", async (problem, text) => {
    const { onChange } = setup({ locate: () => Promise.reject(new LocationFailure(problem)) });
    fireEvent.click(screen.getByTestId("use-current-location"));
    expect(await screen.findByText(text)).toBeTruthy();
    expect(onChange).not.toHaveBeenCalled();
  });
});

describe("typed coordinates", () => {
  it("typing latitude and longitude reports them and triggers no lookup", async () => {
    const { onChange, geo } = setup();
    fireEvent.change(screen.getByLabelText("Latitude"), { target: { value: "13.08" } });
    fireEvent.change(screen.getByLabelText("Longitude"), { target: { value: "80.27" } });
    expect(onChange).toHaveBeenCalledWith("13.08", ""); expect(onChange).toHaveBeenCalledWith("", "80.27");
    await new Promise(r => setTimeout(r, 30));
    expect(geo.search).not.toHaveBeenCalled();
  });
});

describe("place search", () => {
  it("results move the pin only (coordinates); a failure is explained", async () => {
    const search = vi.fn().mockResolvedValue([{ label: "Kallakurichi, Tamil Nadu, India", address: "Kallakurichi", latitude: 11.74, longitude: 78.96 }]);
    const { onChange } = setup({ geo: { search } });
    fireEvent.change(screen.getByLabelText("Find on map"), { target: { value: "Kallakurichi" } });
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    fireEvent.click(await screen.findByRole("button", { name: "Kallakurichi, Tamil Nadu, India" }));
    expect(onChange).toHaveBeenCalledWith("11.740000", "78.960000");

    search.mockRejectedValueOnce(new Error("x"));
    fireEvent.change(screen.getByLabelText("Find on map"), { target: { value: "Nowhere town" } });
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    expect(await screen.findByText(/Address search failed/)).toBeTruthy();
  });
});

describe("messages", () => {
  it("explains location problems in plain words", () => {
    expect(geoErrorMessage(new LocationFailure("denied"))).toMatch(/blocked/);
    expect(geoErrorMessage(new Error("offline"))).toMatch(/No connection/);
  });
});
