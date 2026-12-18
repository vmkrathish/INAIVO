import React from "react";
import { cleanup, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { Guard } from "../app.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { PERMS } from "./perm-fixtures.ts";

// /create-bill is guarded by order:place | order:create, the same rule the sidebar uses. A role without either gets the clear "not available" page, not an empty shell.
const base = { id: "00000000-0000-4000-8000-000000000002", fullName: "Test Person", email: null, phone: "9865882977", mustChangePassword: false, avatarFileId: null };
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions } as never });
const mount = () => render(<MemoryRouter><Guard anyOf={["order:place", "order:create"]}><div>CREATE-BILL-SCREEN</div></Guard></MemoryRouter>);

beforeEach(() => cleanup());
afterEach(() => cleanup());

describe("/create-bill route access", () => {
  it.each([["ADMIN", PERMS.ADMIN], ["OFFICE_STAFF", PERMS.OFFICE_STAFF], ["SALESMAN", PERMS.SALESMAN], ["CUSTOMER", ["order:place", "order:read"]]] as const)("%s can open it", (role, perms) => {
    as(role, [...perms]); mount();
    expect(screen.queryByText("CREATE-BILL-SCREEN")).not.toBeNull();
  });
  it("a staff session without order:create (an API that predates it) gets the clear page: the production symptom", () => {
    as("OFFICE_STAFF", PERMS.OFFICE_STAFF.filter(p => p !== "order:create")); mount();
    expect(screen.queryByText("CREATE-BILL-SCREEN")).toBeNull();
    expect(screen.queryByText("Not available for your role")).not.toBeNull();
  });
  it("order:manage, invoice:manage or order:read alone never opens it", () => {
    as("OFFICE_STAFF", ["order:read", "order:manage", "invoice:manage"]); mount();
    expect(screen.queryByText("CREATE-BILL-SCREEN")).toBeNull();
  });
  it("staff fixtures hold order:create and not order:place; a salesman has no order:manage", () => {
    for (const r of ["ADMIN", "OFFICE_STAFF", "SALESMAN"] as const) { expect(PERMS[r]).toContain("order:create"); expect(PERMS[r]).not.toContain("order:place"); }
    expect(PERMS.SALESMAN).not.toContain("order:manage");
  });
});
