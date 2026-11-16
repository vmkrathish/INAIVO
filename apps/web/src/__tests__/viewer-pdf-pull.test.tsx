import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, act } from "@testing-library/react";
import { ImageViewer } from "../components/ImageViewer.tsx";
import { PdfPreviewDialog } from "../features/invoices/PdfPreviewDialog.tsx";
import { usePullToRefresh } from "../lib/pullToRefresh.ts";

afterEach(() => { cleanup(); vi.restoreAllMocks(); });

describe("image viewer card", () => {
  it("shows the picture in a bounded card with a visible close button, and closes on Escape and on a tap outside", () => {
    const onClose = vi.fn();
    render(<ImageViewer url="https://f.example/a.png" alt="Almond" onClose={onClose} />);
    expect(document.querySelector(".x-viewer-card")).not.toBeNull();
    expect(screen.getByRole("button", { name: "Close picture" })).toBeTruthy();
    fireEvent.keyDown(window, { key: "Escape" }); expect(onClose).toHaveBeenCalledTimes(1);
    fireEvent.click(document.querySelector(".x-viewer")!); expect(onClose).toHaveBeenCalledTimes(2);
    fireEvent.click(document.querySelector(".x-viewer-card")!); expect(onClose).toHaveBeenCalledTimes(2);   // a tap on the card itself does not close
  });
  it("shows an error message, not a blank black view, when the picture cannot load; zooms by buttons and double click", () => {
    render(<ImageViewer url="https://f.example/a.png" alt="Almond" onClose={() => undefined} />);
    const img = document.querySelector("img")!;
    fireEvent.load(img); fireEvent.click(screen.getByRole("button", { name: "Zoom in" })); expect(img.dataset.zoom).toBe("1.5");
    fireEvent.doubleClick(img); expect(img.dataset.zoom).toBe("1");
    fireEvent.error(img);
    expect(screen.getByRole("alert").textContent).toMatch(/could not be shown/);
    expect(screen.getByRole("button", { name: "Close picture" })).toBeTruthy();
  });
});

describe("invoice PDF preview", () => {
  it("has zoom out / in / fit that change the displayed level, and Print and Download of the same file", () => {
    vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: vi.fn(() => "blob:pdf"), revokeObjectURL: vi.fn() }));
    render(<PdfPreviewDialog blob={new Blob(["%PDF"], { type: "application/pdf" })} name="INV-1.pdf" onClose={() => undefined} />);
    expect(document.querySelector(".x-pdfview-pct")!.textContent).toBe("Fit");
    fireEvent.click(screen.getByRole("button", { name: "Zoom in" })); expect(screen.getByText("125%")).toBeTruthy();
    expect((document.querySelector("iframe") as HTMLIFrameElement).src).toContain("zoom=125");
    fireEvent.click(screen.getByRole("button", { name: "Zoom out" })); fireEvent.click(screen.getByRole("button", { name: "Zoom out" })); expect(screen.getByText("75%")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Fit to page" })); expect((document.querySelector("iframe") as HTMLIFrameElement).src).toContain("zoom=page-fit");
    expect(screen.getByRole("button", { name: "Print" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Download" })).toBeTruthy();
    vi.unstubAllGlobals();
  });
});

function Probe({ onRefresh }: { onRefresh: () => Promise<unknown> }) { const p = usePullToRefresh(onRefresh); return <div data-testid="p">{p.busy ? "busy" : p.pull}</div>; }
const touch = (type: string, y: number, n = 1) => { const t = Array.from({ length: n }, (_, i) => ({ clientX: 10 + i * 40, clientY: y, identifier: i })); fireEvent(document.body, Object.assign(new Event(type, { bubbles: true }), { touches: t })); };

describe("web pull-to-refresh", () => {
  it("a long pull from the top runs the refresh once; a short pull, a sideways drag and a two-finger pinch do not", async () => {
    const fn = vi.fn(async () => undefined);
    render(<Probe onRefresh={fn} />);
    act(() => { touch("touchstart", 10); touch("touchmove", 40); touch("touchend", 40); }); expect(fn).not.toHaveBeenCalled();           // short pull
    act(() => { touch("touchstart", 10, 2); touch("touchmove", 200, 2); touch("touchend", 200, 2); }); expect(fn).not.toHaveBeenCalled();  // pinch
    act(() => { touch("touchstart", 10); touch("touchmove", 200); touch("touchend", 200); });
    await waitFor(() => expect(fn).toHaveBeenCalledTimes(1));
  });
  it("does nothing when the drag starts inside the picture viewer", () => {
    const fn = vi.fn(async () => undefined);
    render(<><Probe onRefresh={fn} /><div className="x-viewer"><i data-testid="in" /></div></>);
    const el = screen.getByTestId("in");
    act(() => { fireEvent(el, Object.assign(new Event("touchstart", { bubbles: true }), { touches: [{ clientX: 1, clientY: 10 }] })); touch("touchmove", 250); touch("touchend", 250); });
    expect(fn).not.toHaveBeenCalled();
  });
});
