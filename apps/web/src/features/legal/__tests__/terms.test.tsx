import { describe, expect, it, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, cleanup } from "@testing-library/react";
import { MemoryRouter, useNavigate, useLocation } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { App } from "../../../app.tsx";
import { startup } from "../../../lib/session.ts";
import { useAuth } from "../../../lib/auth-store.ts";
import { ToastProvider } from "../../../components/ui.tsx";
import { POLICY_LANGUAGES, policyFor, type PolicyLanguage } from "../policyContent.ts";
import { termsFor } from "../termsContent.ts";

const LANGS: PolicyLanguage[] = ["english", "tamil", "hindi"];
const savedOpening = startup.openingMs;

function History() {
  const nav = useNavigate(), loc = useLocation();
  return <div><button onClick={() => nav(-1)}>history-back</button><button onClick={() => nav(1)}>history-forward</button><span data-testid="path">{loc.pathname}</span></div>;
}
const open = (path: string) => render(
  <QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter initialEntries={[path]}><History /><App /></MemoryRouter></ToastProvider></QueryClientProvider>);
const path = () => screen.getByTestId("path").textContent;
const select = () => screen.getByTestId("policy-language") as HTMLSelectElement;
const choose = (l: PolicyLanguage) => fireEvent.change(select(), { target: { value: l } });
const parts = (s: { intro?: string; bullets: string[]; outro?: string }) => [...(s.intro?.split("\n\n") ?? []), ...s.bullets, ...(s.outro?.split("\n") ?? [])];
const everything = () => LANGS.flatMap(l => termsFor(l).sections.flatMap(s => [s.heading, ...parts(s)])).join("\n");

const HEADINGS = ["Introduction", "User Accounts and Access", "User Responsibilities", "Product and Pricing Information", "Inventory and Stock Management",
  "Orders, Invoices and Payments", "Customer and Business Information", "Location, Delivery and Field Activities", "Administrative Control and Approvals",
  "Application Availability and Changes", "Prohibited Activities", "Suspension and Termination of Access", "Limitation of Responsibility",
  "Privacy and Data Protection", "Changes to These Terms", "Contact Information"];

beforeEach(() => { cleanup(); localStorage.clear(); useAuth.getState().clear(); startup.openingMs = 0; });
afterEach(() => { startup.openingMs = savedOpening; });

describe("Terms & Conditions content", () => {
  it("has the same sixteen sections in the same order, with the same number of points, in English, Tamil and Hindi", () => {
    const en = termsFor("english");
    expect(en.sections.map(s => s.heading.replace(/^\d+\. /, ""))).toEqual(HEADINGS);
    for (const l of LANGS) {
      const d = termsFor(l);
      expect(d.sections).toHaveLength(16);
      expect(d.sections.map(s => s.heading.split(".")[0])).toEqual(Array.from({ length: 16 }, (_, i) => String(i + 1)));
      expect(d.sections.map(s => s.bullets.length)).toEqual(en.sections.map(s => s.bullets.length));
      expect(d.sections.map(s => s.intro !== undefined)).toEqual(en.sections.map(s => s.intro !== undefined));
      expect(d.sections.map(s => s.outro !== undefined)).toEqual(en.sections.map(s => s.outro !== undefined));
      expect([d.title, d.back, d.languageLabel, d.lastUpdated].every(x => x.trim() !== "")).toBe(true);
    }
  });
  it("uses the confirmed organisation, email and date and invents nothing", () => {
    for (const l of LANGS) {
      const contact = termsFor(l).sections.at(-1)!;
      expect(contact.outro!.split("\n")).toHaveLength(2);
      expect(contact.outro).toContain("INAIVO");
      expect(contact.outro).toContain("vmkrathish@gmail.com");
    }
    expect(LANGS.map(l => termsFor(l).lastUpdated)).toEqual(["Last updated: 14 December 2026", "கடைசியாகப் புதுப்பிக்கப்பட்டது: 14 டிசம்பர் 2026", "अंतिम अपडेट: 14 दिसंबर 2026"]);
    const all = everything();
    expect(all).not.toMatch(/[\[\]]/);
    expect([...new Set(all.match(/[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}/g))]).toEqual(["vmkrathish@gmail.com"]);
    for (const w of ["governing law", "jurisdiction", "refund", "subscription fee"]) expect(all.toLowerCase().includes(w), w).toBe(false);
    const en = termsFor("english").sections.flatMap(s => parts(s)).join("\n");
    expect(en).toContain("uninterrupted availability cannot be guaranteed");
    expect(en).toContain("To the extent permitted by applicable law");
    expect(en).toContain("Nothing in these Terms excludes responsibilities that cannot legally be excluded.");
  });
  it("leaves the Privacy Policy as it was: ten sections", () => {
    expect(policyFor("english").sections).toHaveLength(10);
    expect(policyFor("english").title).toBe("PRIVACY POLICY");
  });
});

describe("Terms & Conditions page", () => {
  it("sits beside the Privacy Policy link below Sign in, and each link opens its own page", () => {
    open("/sign-in");
    const signIn = screen.getByRole("button", { name: "Sign in" });
    const privacy = screen.getByRole("link", { name: "Privacy Policy" }), terms = screen.getByRole("link", { name: "Terms & Conditions" });
    expect(signIn.compareDocumentPosition(privacy) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(privacy.compareDocumentPosition(terms) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(privacy.parentElement).toBe(terms.parentElement);
    expect(privacy.parentElement!.textContent).toBe("Privacy Policy|Terms & Conditions");
    fireEvent.click(terms);
    expect(path()).toBe("/terms-and-conditions");
    expect(screen.getByTestId("policy-title").textContent).toBe("TERMS & CONDITIONS");
    expect(select().value).toBe("english");
    expect(Array.from(select().options).map(o => o.textContent)).toEqual(["English", "தமிழ்", "हिन्दी"]);
    expect(POLICY_LANGUAGES.map(l => l.name)).toEqual(["English", "தமிழ்", "हिन्दी"]);
    fireEvent.click(screen.getByTestId("policy-back"));
    expect(path()).toBe("/sign-in");
    fireEvent.click(screen.getByRole("link", { name: "Privacy Policy" }));
    expect(path()).toBe("/privacy-policy");
    expect(screen.getByTestId("policy-title").textContent).toBe("PRIVACY POLICY");
  });

  it("switches the whole page at once without a reload and shows every one of the 16 sections in each language", () => {
    open("/terms-and-conditions");
    const el = select();
    for (const l of ["tamil", "hindi", "english", "hindi"] as PolicyLanguage[]) {
      choose(l);
      expect(select()).toBe(el);
      const d = termsFor(l), body = screen.getByTestId("policy-body");
      expect(screen.getByTestId("policy-title").textContent).toBe(d.title);
      expect(body.querySelectorAll("h2")).toHaveLength(16);
      const text = body.textContent!.replace(/\s+/g, " ");
      for (const s of d.sections) {
        expect(Array.from(body.querySelectorAll("h2")).some(h => h.textContent === s.heading), s.heading).toBe(true);
        for (const p of parts(s)) expect(text.includes(p.replace(/\s+/g, " ")), p).toBe(true);
      }
      expect(screen.getByTestId("policy-updated").textContent).toBe(d.lastUpdated);
      expect(body.getAttribute("lang")).toBe(POLICY_LANGUAGES.find(x => x.id === l)!.lang);
      for (const other of LANGS.filter(x => x !== l)) expect(text.includes(termsFor(other).sections[0].heading)).toBe(false);
    }
  });

  it("shows Last updated immediately below the title in every language, on both legal pages", () => {
    for (const path_ of ["/terms-and-conditions", "/privacy-policy"]) {
      cleanup();
      open(path_);
      const text = path_ === "/privacy-policy" ? policyFor : termsFor;
      for (const l of LANGS) {
        choose(l);
        const title = screen.getByTestId("policy-title"), updated = screen.getByTestId("policy-updated");
        expect(updated.textContent).toBe(text(l).lastUpdated);
        expect(title.nextElementSibling).toBe(updated);
        expect(screen.getByTestId("policy-body").contains(updated)).toBe(false);
        expect(screen.getAllByTestId("policy-updated")).toHaveLength(1);
      }
    }
  });

  it("has a sticky bar with Back and the language selector, and a section navigation listing every section, on both pages", () => {
    for (const [path_, text, n] of [["/terms-and-conditions", termsFor, 16], ["/privacy-policy", policyFor, 10]] as const) {
      cleanup();
      open(path_);
      const bar = document.querySelector(".x-legal-bar")!;
      expect(bar.contains(screen.getByTestId("policy-back"))).toBe(true);
      expect(bar.contains(select())).toBe(true);
      for (const l of LANGS) {
        choose(l);
        const links = Array.from(document.querySelectorAll(".x-legal-nav a")).map(a => a.textContent);
        expect(links).toEqual(text(l).sections.map(s => s.heading));
        expect(links).toHaveLength(n);
        expect(document.querySelectorAll(".x-legal-sec")).toHaveLength(n);
      }
    }
  });

  it("the section navigation scrolls without changing the address or the browser history", () => {
    (Element.prototype as unknown as { scrollIntoView: () => void }).scrollIntoView = () => {};
    open("/terms-and-conditions");
    fireEvent.click(document.querySelectorAll(".x-legal-nav a")[4]);
    expect(path()).toBe("/terms-and-conditions");
    expect(document.querySelectorAll(".x-legal-nav a")[4].getAttribute("aria-current")).toBe("true");
  });

  it("shows the contact lines on separate lines and the email in every language", () => {
    open("/terms-and-conditions");
    for (const l of LANGS) {
      choose(l);
      const lastP = Array.from(screen.getByTestId("policy-body").querySelectorAll("section")).at(-1)!.querySelectorAll("p");
      expect(lastP[lastP.length - 1].textContent).toContain("vmkrathish@gmail.com");
    }
  });

  it("Back returns to sign-in in every language", () => {
    for (const l of LANGS) {
      cleanup();
      open("/terms-and-conditions");
      choose(l);
      const back = screen.getByTestId("policy-back");
      expect(back.textContent).toContain(termsFor(l).back);
      fireEvent.click(back);
      expect(path()).toBe("/sign-in");
      expect(screen.getByRole("heading", { name: "Sign in" })).toBeTruthy();
    }
  });

  it("works with the browser's back and forward buttons, and the two legal pages navigate independently", () => {
    open("/sign-in");
    fireEvent.click(screen.getByRole("link", { name: "Terms & Conditions" }));
    expect(path()).toBe("/terms-and-conditions");
    fireEvent.click(screen.getByText("history-back"));
    expect(path()).toBe("/sign-in");
    fireEvent.click(screen.getByRole("link", { name: "Privacy Policy" }));
    expect(screen.getByTestId("policy-title").textContent).toBe("PRIVACY POLICY");
    fireEvent.click(screen.getByText("history-back"));
    expect(path()).toBe("/sign-in");
    fireEvent.click(screen.getByText("history-forward"));
    expect(path()).toBe("/privacy-policy");
    fireEvent.click(screen.getByText("history-back"));
    fireEvent.click(screen.getByRole("link", { name: "Terms & Conditions" }));
    expect(screen.getByTestId("policy-title").textContent).toBe("TERMS & CONDITIONS");
  });

  it("opens by direct address while signed out, even during the opening sequence, without signing anyone in", () => {
    startup.openingMs = 1600;
    open("/terms-and-conditions");
    expect(path()).toBe("/terms-and-conditions");
    expect(screen.getByTestId("policy-title").textContent).toBe("TERMS & CONDITIONS");
    expect(useAuth.getState().accessToken).toBeFalsy();
  });

  it("opens while signed in too, and is not redirected away", () => {
    useAuth.setState({ accessToken: "test-token", user: { id: "u1", role: "ADMIN", name: "Test", mustChangePassword: false } as never });
    open("/terms-and-conditions");
    expect(path()).toBe("/terms-and-conditions");
    choose("hindi");
    expect(screen.getByTestId("policy-title").textContent).toBe(termsFor("hindi").title);
    expect(useAuth.getState().accessToken).toBe("test-token");
  });
});
