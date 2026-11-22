import React from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { ImageViewer } from "../components/ImageViewer.tsx";

afterEach(() => { cleanup(); vi.restoreAllMocks(); });
const tick = () => act(async () => { await new Promise(r => setTimeout(r, 30)); });

describe("picture preview", () => {
  it("stays open under React StrictMode (the dev server's double effect used to close it at once through history.back)", async () => {
    const onClose = vi.fn();
    render(<React.StrictMode><ImageViewer url="https://x/p.png" alt="Bisleri" onClose={onClose} /></React.StrictMode>);
    await tick();
    expect(onClose).not.toHaveBeenCalled();
    expect(screen.getByRole("dialog")).toBeTruthy();
  });

  it("closes with the X, Escape and a click outside the card, but not when the picture itself is clicked", async () => {
    for (const how of ["x", "esc", "outside"] as const) {
      const onClose = vi.fn();
      const { unmount } = render(<ImageViewer url="https://x/p.png" alt="Bisleri" onClose={onClose} />);
      await tick();
      fireEvent.click(screen.getByAltText("Bisleri")); expect(onClose).not.toHaveBeenCalled();
      if (how === "x") fireEvent.click(screen.getByLabelText("Close picture"));
      else if (how === "esc") fireEvent.keyDown(window, { key: "Escape" });
      else fireEvent.click(screen.getByRole("dialog"));
      expect(onClose).toHaveBeenCalledTimes(1);
      unmount(); await tick();
    }
  });

  it("asks once for a fresh link when the picture fails (an expired signed link), then says it is unavailable", async () => {
    const onRetry = vi.fn(async () => "https://x/new.png");
    const { rerender } = render(<ImageViewer url="https://x/old.png" alt="Bisleri" onClose={() => undefined} onRetry={onRetry} />);
    fireEvent.error(screen.getByAltText("Bisleri"));
    expect(onRetry).toHaveBeenCalledTimes(1);
    await tick();
    expect(screen.queryByRole("alert")).toBeNull();                               // a new link came back: still trying
    rerender(<ImageViewer url="https://x/new.png" alt="Bisleri" onClose={() => undefined} onRetry={onRetry} />);
    expect((screen.getByAltText("Bisleri") as HTMLImageElement).src).toBe("https://x/new.png");
    fireEvent.error(screen.getByAltText("Bisleri"));
    expect(onRetry).toHaveBeenCalledTimes(1);                                     // never loops
    expect(screen.getByRole("alert").textContent).toMatch(/could not be shown/);
  });

  it("says the picture is unavailable straight away when the renewed link is the same or none could be fetched", async () => {
    render(<ImageViewer url="https://x/same.png" alt="Bisleri" onClose={() => undefined} onRetry={async () => "https://x/same.png"} />);
    fireEvent.error(screen.getByAltText("Bisleri"));
    await tick();
    expect(screen.getByRole("alert").textContent).toMatch(/could not be shown/);
  });

  it("reports a picture with no link at all as unavailable instead of an empty box, and shows loading while the link is fetched", () => {
    const { rerender } = render(<ImageViewer url={null} loading alt="Bisleri" onClose={() => undefined} />);
    expect(screen.getByLabelText("Loading picture")).toBeTruthy();
    rerender(<ImageViewer url={null} alt="Bisleri" onClose={() => undefined} />);
    expect(screen.getByRole("alert").textContent).toMatch(/could not be shown/);
  });
});
