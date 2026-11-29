import { useState } from "react";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { BankSelect } from "../components/BankSelect.tsx";

afterEach(cleanup);
function Harness({ start = "", onValue }: { start?: string; onValue?: (v: string) => void }) {
  const [v, setV] = useState(start);
  return <BankSelect label="Bank name" value={v} onChange={x => { setV(x); onValue?.(x); }} />;
}
const type = (el: HTMLElement, text: string) => fireEvent.change(el, { target: { value: text } });

describe("BankSelect", () => {
  it("filters the directory as you type and selects with a tap", () => {
    const seen: string[] = [];
    render(<Harness onValue={x => seen.push(x)} />);
    type(screen.getByRole("combobox", { name: /bank name/i }), "karur");
    fireEvent.click(screen.getByRole("option", { name: /Karur Vysya Bank/ }));
    expect(seen.at(-1)).toBe("Karur Vysya Bank");
    expect(screen.queryByRole("listbox")).toBeNull();
  });
  it("offers the typed text as a custom bank and keeps it editable", () => {
    render(<Harness />);
    const box = screen.getByRole("combobox") as HTMLInputElement;
    type(box, "Salem Co-op Bank");
    fireEvent.click(screen.getByRole("option", { name: /Use "Salem Co-op Bank" as typed/ }));
    expect(box.value).toBe("Salem Co-op Bank");
    type(box, "Salem Co-op Bank Ltd");                                          // still a plain editable field
    expect(box.value).toBe("Salem Co-op Bank Ltd");
  });
  it("works from the keyboard: arrows move, Enter chooses, Escape closes", () => {
    render(<Harness />);
    const box = screen.getByRole("combobox") as HTMLInputElement;
    type(box, "punjab");
    fireEvent.keyDown(box, { key: "ArrowDown" });
    fireEvent.keyDown(box, { key: "Enter" });
    expect(box.value).toMatch(/Punjab/);
    type(box, "hdfc"); fireEvent.keyDown(box, { key: "Escape" });
    expect(screen.queryByRole("listbox")).toBeNull();
  });
  it("is disabled for people who cannot edit and shows no list", () => {
    render(<BankSelect label="Bank name" value="State Bank of India" onChange={() => undefined} disabled />);
    const box = screen.getByRole("combobox") as HTMLInputElement;
    expect(box.disabled).toBe(true); fireEvent.focus(box);
    expect(screen.queryByRole("listbox")).toBeNull();
  });
});
