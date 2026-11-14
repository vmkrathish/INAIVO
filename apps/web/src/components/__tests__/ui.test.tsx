import { createRef } from "react";
import { MemoryRouter } from "react-router-dom";
import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { Badge, Bars, ConfirmDialog, Donut, EmptyState, Field, StatusBadge } from "../ui.tsx";

describe("Field", () => {
  it("shows its label and help text", () => {
    render(<Field label="Legal business name" help="As on your GST registration." name="legal" />);
    expect(screen.getByLabelText("Legal business name")).toBeTruthy(); expect(screen.getByText("As on your GST registration.")).toBeTruthy();
  });
  it("shows the error instead of the help text and marks the input invalid", () => {
    render(<Field label="GSTIN" help="15 characters" error="A GSTIN has 15 characters." name="gstin" />);
    expect(screen.getByText("A GSTIN has 15 characters.")).toBeTruthy(); expect(screen.queryByText("15 characters")).toBeNull(); expect(screen.getByLabelText("GSTIN").getAttribute("aria-invalid")).toBe("true");
  });
  it("hands its input to the ref so React Hook Form can read the value", () => {
    const ref = createRef<HTMLInputElement>(); render(<Field label="Email" name="email" ref={ref} defaultValue="a@example.com" />);
    expect(ref.current).toBeInstanceOf(HTMLInputElement); expect(ref.current?.value).toBe("a@example.com");
  });
});
describe("badges", () => {
  it("say a word, never colour alone", () => {
    render(<><StatusBadge status="PENDING" /><StatusBadge status="APPROVED" /><Badge>Plain</Badge></>);
    expect(screen.getByText("Pending approval").className).toContain("warn"); expect(screen.getByText("Approved").className).toContain("success");
  });
});
describe("states and charts", () => {
  it("empty state explains itself", () => { render(<EmptyState title="No products yet">Add one.</EmptyState>); expect(screen.getByText("No products yet")).toBeTruthy(); });
  it("bars show every value and the donut announces its parts", () => {
    render(<><Bars rows={[{ label: "Soft drinks", value: 162 }, { label: "Snacks", value: 240 }]} unit=" pcs" /><Donut parts={[{ label: "Approved", value: 5, color: "#0b6812" }, { label: "Pending", value: 0, color: "#d49a1a" }]} /></>);
    expect(screen.getByText("162 pcs")).toBeTruthy(); expect(screen.getByRole("img").getAttribute("aria-label")).toBe("Approved 5, Pending 0");
  });
});
describe("ConfirmDialog", () => {
  it("will not confirm a rejection until a real reason is typed", () => {
    const onConfirm = vi.fn();
    render(<MemoryRouter><ConfirmDialog title="Reject?" confirmLabel="Reject" danger reason={{ label: "Reason", min: 3 }} onConfirm={onConfirm} onClose={() => {}}><span>sure</span></ConfirmDialog></MemoryRouter>);
    const btn = screen.getByRole("button", { name: "Reject" }) as HTMLButtonElement;
    expect(btn.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Reason"), { target: { value: "Wrong category" } });
    expect(btn.disabled).toBe(false); fireEvent.click(btn); expect(onConfirm).toHaveBeenCalledWith("Wrong category");
  });
});
