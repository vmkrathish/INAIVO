import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import ShopLocationPicker from "../components/map/ShopLocationPicker.tsx";
import { AddressSync, geoErrorMessage, LocationFailure, type GeoAddress, type GeoHit, type GeoLookup } from "../lib/geo.ts";

const ADDR: GeoAddress = { found: true, complete: true, address: "12 Salem Main Road, Kallakurichi, Tamil Nadu, 606202, India", components: { town_or_city: "Kallakurichi", locality: null, postcode: "606202" } };

function setup(over: { geo?: Partial<GeoLookup>; locate?: () => Promise<{ latitude: number; longitude: number }>; sync?: AddressSync } = {}) {
  const geo: GeoLookup = { reverse: vi.fn().mockResolvedValue(ADDR), search: vi.fn().mockResolvedValue([] as GeoHit[]), ...over.geo };
  const locate = over.locate ?? vi.fn().mockResolvedValue({ latitude: 11.7401, longitude: 78.9594 });
  const onChange = vi.fn(), onAddress = vi.fn(), sync = over.sync ?? new AddressSync();
  const ui = <ShopLocationPicker latitude="" longitude="" onChange={onChange} onAddress={onAddress} sync={sync} geo={geo} locate={locate} lookupDelayMs={5} />;
  const r = render(ui);
  return { geo, locate, onChange, onAddress, sync, ...r };
}

describe("Use current location", () => {
  it("asks for nothing until the button is clicked", () => {
    const { locate, geo, onChange } = setup();
    expect(locate).not.toHaveBeenCalled(); expect(geo.reverse).not.toHaveBeenCalled(); expect(onChange).not.toHaveBeenCalled();
    expect(screen.getByTestId("use-current-location")).toBeTruthy();
  });

  it("a click sets both coordinates and fills the address from the server", async () => {
    const { locate, geo, onChange, onAddress } = setup();
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(onAddress).toHaveBeenCalledWith(ADDR));
    expect(locate).toHaveBeenCalledTimes(1);
    expect(onChange).toHaveBeenCalledWith("11.740100", "78.959400");
    expect(geo.reverse).toHaveBeenCalledWith(11.7401, 78.9594);
    expect(screen.getByTestId("address-note").textContent).toContain("Address filled from the map");
  });

  it.each([["denied", /blocked/], ["unavailable", /not available right now/], ["timeout", /GPS fix/], ["unsupported", /cannot give a location/]] as const)("%s shows a clear message and changes nothing", async (problem, text) => {
    const { onChange, onAddress, geo } = setup({ locate: () => Promise.reject(new LocationFailure(problem)) });
    fireEvent.click(screen.getByTestId("use-current-location"));
    expect(await screen.findByText(text)).toBeTruthy();
    expect(onChange).not.toHaveBeenCalled(); expect(onAddress).not.toHaveBeenCalled(); expect(geo.reverse).not.toHaveBeenCalled();
  });
});

describe("address lookup", () => {
  it("a failed lookup says so and leaves the address alone", async () => {
    const { onAddress } = setup({ geo: { reverse: vi.fn().mockRejectedValue(new Error("down")) } });
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(screen.getByTestId("address-note").textContent).toContain("Enter it by hand"));
    expect(onAddress).not.toHaveBeenCalled();
  });

  it("an address OpenStreetMap does not know is reported, not invented", async () => {
    const { onAddress } = setup({ geo: { reverse: vi.fn().mockResolvedValue({ found: false, complete: false, address: null, components: null }) } });
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(screen.getByTestId("address-note").textContent).toContain("No address is known"));
    expect(onAddress).not.toHaveBeenCalled();
  });

  it("an incomplete address is flagged for checking", async () => {
    setup({ geo: { reverse: vi.fn().mockResolvedValue({ ...ADDR, complete: false }) } });
    fireEvent.click(screen.getByTestId("use-current-location"));
    await waitFor(() => expect(screen.getByTestId("address-note").textContent).toContain("some parts"));
  });

  it("an outdated answer is dropped, and a typed address is never overwritten", async () => {
    const gates: Array<(a: GeoAddress) => void> = [];
    const reverse = vi.fn(() => new Promise<GeoAddress>(res => { gates.push(res); }));
    const { onAddress, sync } = setup({ geo: { reverse } });
    fireEvent.click(screen.getByTestId("use-current-location")); await waitFor(() => expect(gates).toHaveLength(1));
    fireEvent.click(screen.getByTestId("use-current-location")); await waitFor(() => expect(gates).toHaveLength(2));
    gates[1]({ ...ADDR, address: "NEW" }); await waitFor(() => expect(onAddress).toHaveBeenCalledTimes(1));
    gates[0]({ ...ADDR, address: "OLD" });
    await new Promise(r => setTimeout(r, 20));
    expect(onAddress.mock.calls.map(c => c[0].address)).toEqual(["NEW"]);

    fireEvent.click(screen.getByTestId("use-current-location")); await waitFor(() => expect(gates).toHaveLength(3));
    sync.userEdited();                                     // typing in the Address field while the lookup runs
    gates[2]({ ...ADDR, address: "LATE" });
    await waitFor(() => expect(screen.getByTestId("address-note").textContent).toContain("Your typed address was kept."));
    expect(onAddress).toHaveBeenCalledTimes(1);
  });
});

describe("address search", () => {
  it("results move the pin through the server; a failure is explained", async () => {
    const search = vi.fn().mockResolvedValue([{ label: "Kallakurichi, Tamil Nadu, India", address: "Kallakurichi", latitude: 11.74, longitude: 78.96 }]);
    const { onChange, geo } = setup({ geo: { search } });
    fireEvent.change(screen.getByLabelText("Find on map"), { target: { value: "Kallakurichi" } });
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    fireEvent.click(await screen.findByRole("button", { name: "Kallakurichi, Tamil Nadu, India" }));
    expect(onChange).toHaveBeenCalledWith("11.740000", "78.960000");
    await waitFor(() => expect(geo.reverse).toHaveBeenCalledWith(11.74, 78.96));

    search.mockRejectedValueOnce(new Error("x"));
    fireEvent.change(screen.getByLabelText("Find on map"), { target: { value: "Nowhere town" } });
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    expect(await screen.findByText(/Address search failed/)).toBeTruthy();
  });
});

describe("AddressSync and messages", () => {
  it("only the newest, unedited ticket is accepted; choosing a new location replaces a typed address", () => {
    const s = new AddressSync(); const a = s.begin(), b = s.begin();
    expect(s.accept(a)).toBe(false); expect(s.accept(b)).toBe(true);
    s.userEdited(); expect(s.accept(b)).toBe(false);
    expect(s.accept(s.begin())).toBe(true);
  });
  it("explains location problems in plain words", () => {
    expect(geoErrorMessage(new LocationFailure("denied"))).toMatch(/blocked/);
    expect(geoErrorMessage(new Error("offline"))).toMatch(/Enter it by hand/);
  });
});
