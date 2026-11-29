import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { UsersPage } from "../features/users/UsersPage.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { forgetPictureLinks } from "../components/ui.tsx";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const uid = (n: number) => `00000000-0000-4000-8000-0000000001${String(n).padStart(2, "0")}`;
const PHOTO = "00000000-0000-4000-8000-0000000009aa", BROKEN = "00000000-0000-4000-8000-0000000009bb";
const person = (n: number, role: string, fullName: string, extra: Record<string, unknown> = {}) => ({ id: uid(n), fullName, phone: `90000000${String(n).padStart(2, "0")}`, email: null, role, status: "ACTIVE", lastLoginAt: null, createdAt: "2026-01-01T00:00:00Z", mustChangePassword: false, ...extra });
const ALL = [
  person(1, "ADMIN", "Anita Admin", { avatarFileId: PHOTO }),
  person(2, "OFFICE_STAFF", "Omar Office"),
  person(3, "SALESMAN", "Sana Sales", { avatarFileId: BROKEN }),
  person(4, "CUSTOMER", "Chandra Customer", { shopName: "Chandra Stores" }),
];
const ADMIN = { id: uid(99), fullName: "Root", email: null, phone: "9000000099", role: "ADMIN" as const, mustChangePassword: false, permissions: ["user:read", "user:read:customer", "user:create:staff", "user:create:customer"] };
const urls: string[] = [];

function serve() {
  urls.length = 0;
  vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
    const url = String(input); urls.push(url);
    if (url.includes("/files/download-urls")) {
      const ids = (new URL(url, "http://x").searchParams.get("ids") ?? "").split(",");
      return json({ items: ids.map(i => ({ fileId: i, url: `https://files.example/${i}.jpg`, expiresInSeconds: 600 })), missing: [] });
    }
    if (url.includes("/users")) {
      const q = new URL(url, "http://x").searchParams, role = q.get("role"), search = (q.get("search") ?? "").toLowerCase(), status = q.get("status");
      const rows = ALL.filter(u => (!role || u.role === role) && (!status || u.status === status) && (!search || `${u.fullName} ${u.phone} ${(u as { shopName?: string }).shopName ?? ""}`.toLowerCase().includes(search)));
      return json({ items: rows, total: rows.length, limit: 25, offset: 0, countsByRole: { ADMIN: 1, OFFICE_STAFF: 1, SALESMAN: 1, CUSTOMER: 1 } });
    }
    return json({ code: "NOT_FOUND", message: "no" }, 404);
  });
}
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><UsersPage /></MemoryRouter></QueryClientProvider>);
const rows = () => Array.from(document.querySelectorAll("tbody tr")).map(r => r.querySelector("a.name")?.textContent);

beforeEach(() => {
  cleanup(); localStorage.clear(); forgetPictureLinks([PHOTO, BROKEN]);
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: ADMIN as never });
  serve();
});
afterEach(() => vi.restoreAllMocks());

describe("Users page: one place for every account type", () => {
  it("All shows administrators, office staff, salesmen and customers together", async () => {
    mount();
    await waitFor(() => expect(rows()).toHaveLength(4));
    expect(rows()).toEqual(["Anita Admin", "Omar Office", "Sana Sales", "Chandra Stores"]);
    const group = screen.getByRole("group");
    for (const label of ["All", "Administrators", "Office staff", "Salesmen", "Customers"]) expect(within(group).getByRole("button", { name: new RegExp(`^${label}`) })).toBeTruthy();
    expect(within(group).getByRole("button", { name: /^All/ }).textContent).toContain("4");
  });

  it("each filter shows only its type without leaving the page, and All brings everyone back", async () => {
    mount();
    await waitFor(() => expect(rows()).toHaveLength(4));
    const group = screen.getByRole("group");
    for (const [label, who] of [["Administrators", "Anita Admin"], ["Office staff", "Omar Office"], ["Salesmen", "Sana Sales"], ["Customers", "Chandra Stores"]] as const) {
      fireEvent.click(within(group).getByRole("button", { name: new RegExp(`^${label}`) }));
      await waitFor(() => expect(rows()).toEqual([who]));
    }
    fireEvent.click(within(group).getByRole("button", { name: /^All/ }));
    await waitFor(() => expect(rows()).toHaveLength(4));
    expect(urls.some(u => /role=SALESMAN/.test(u))).toBe(true);
  });

  it("search and status still narrow the list and are sent to the same endpoint", async () => {
    mount();
    await waitFor(() => expect(rows()).toHaveLength(4));
    fireEvent.change(screen.getByRole("searchbox"), { target: { value: "sana" } });
    await waitFor(() => expect(rows()).toEqual(["Sana Sales"]));
    expect(urls.some(u => /search=sana/.test(u))).toBe(true);
    fireEvent.change(screen.getByLabelText("Filter by status"), { target: { value: "SUSPENDED" } });
    await waitFor(() => expect(screen.getByText("No one matches")).toBeTruthy());
    expect(urls.some(u => /status=SUSPENDED/.test(u))).toBe(true);
  });

  it("keeps Create user and the link to each person's details", async () => {
    mount();
    await waitFor(() => expect(rows()).toHaveLength(4));
    expect(screen.getByRole("link", { name: /Create user/ }).getAttribute("href")).toBe("/users/new");
    expect(screen.getByRole("link", { name: "Omar Office" }).getAttribute("href")).toBe(`/users/${uid(2)}`);
  });

  it("the filter row scrolls sideways on a narrow screen instead of wrapping", async () => {
    mount();
    await waitFor(() => expect(rows()).toHaveLength(4));
    expect(screen.getByRole("group").className).toContain("x-seg--scroll");
  });
});

describe("Users page: profile photos", () => {
  it("shows the person's own photo in the circle, initials when there is none", async () => {
    mount();
    await waitFor(() => expect(rows()).toHaveLength(4));
    const circles = screen.getAllByTestId("user-avatar");
    await waitFor(() => expect(circles[0].querySelector("img")?.getAttribute("src")).toBe(`https://files.example/${PHOTO}.jpg`));
    expect(circles[1].querySelector("img")).toBeNull(); expect(circles[1].textContent).toBe("OO");
    expect(circles[3].textContent).toBe("CS");                                   // a customer's circle uses the shop name, as before
    expect(circles[0].className).toBe("x-avatar");                                // the same circle (object-fit: cover) for every row
  });

  it("asks only for the photos that exist, and never for people without one", async () => {
    mount();
    await waitFor(() => expect(screen.getAllByTestId("user-avatar")[0].querySelector("img")).not.toBeNull());
    const asked = urls.filter(u => u.includes("/files/download-urls")).join(" ");
    expect(asked).toContain(PHOTO); expect(asked).not.toContain(uid(2));
  });

  it("falls back to initials when the picture cannot load, with no broken image left behind", async () => {
    mount();
    await waitFor(() => expect(screen.getAllByTestId("user-avatar")[2].querySelector("img")).not.toBeNull());
    const circle = () => screen.getAllByTestId("user-avatar")[2];
    for (let i = 0; i < 4 && circle().querySelector("img"); i++) { fireEvent.error(circle().querySelector("img")!); await new Promise(r => setTimeout(r, 30)); }   // the first failure renews the link once; the next gives up
    await waitFor(() => expect(circle().querySelector("img")).toBeNull());
    expect(circle().textContent).toBe("SS");
  });

  it("an older server that sends no photo field just shows initials", async () => {
    vi.restoreAllMocks();
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ items: [person(2, "OFFICE_STAFF", "Omar Office")], total: 1, limit: 25, offset: 0, countsByRole: { ADMIN: 0, OFFICE_STAFF: 1, SALESMAN: 0, CUSTOMER: 0 } }));
    mount();
    await waitFor(() => expect(rows()).toEqual(["Omar Office"]));
    expect(screen.getByTestId("user-avatar").textContent).toBe("OO");
  });
});
