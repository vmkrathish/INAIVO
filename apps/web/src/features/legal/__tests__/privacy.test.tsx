import { describe, expect, it, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, cleanup, within } from "@testing-library/react";
import { MemoryRouter, useNavigate, useLocation } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { App } from "../../../app.tsx";
import { startup } from "../../../lib/session.ts";
import { useAuth } from "../../../lib/auth-store.ts";
import { ToastProvider } from "../../../components/ui.tsx";
import { POLICY_LANGUAGES, policyFor, type PolicyLanguage } from "../policyContent.ts";

const LANGS: PolicyLanguage[] = ["english", "tamil", "hindi"];
const savedOpening = startup.openingMs;

/** Lets a test press the browser's back and forward buttons inside a MemoryRouter. */
function History() {
  const nav = useNavigate(), loc = useLocation();
  return <div><button onClick={() => nav(-1)}>history-back</button><button onClick={() => nav(1)}>history-forward</button><span data-testid="path">{loc.pathname}</span></div>;
}
const open = (path: string) => render(
  <QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter initialEntries={[path]}><History /><App /></MemoryRouter></ToastProvider></QueryClientProvider>);
const path = () => screen.getByTestId("path").textContent;
const select = () => screen.getByTestId("policy-language") as HTMLSelectElement;
const choose = (l: PolicyLanguage) => fireEvent.change(select(), { target: { value: l } });
const everything = () => LANGS.flatMap(l => policyFor(l).sections.flatMap(s => [s.heading, s.intro ?? "", ...s.bullets, s.outro ?? ""])).join("\n");

beforeEach(() => { cleanup(); localStorage.clear(); useAuth.getState().clear(); startup.openingMs = 0; });
afterEach(() => { startup.openingMs = savedOpening; });

describe("Privacy Policy content", () => {
  it("has the same ten sections and the same number of points in English, Tamil and Hindi", () => {
    const en = policyFor("english");
    expect(en.sections).toHaveLength(10);
    for (const l of LANGS) {
      const d = policyFor(l);
      expect(d.sections.map(s => s.bullets.length)).toEqual(en.sections.map(s => s.bullets.length));
      expect(d.sections.map(s => s.intro !== undefined)).toEqual(en.sections.map(s => s.intro !== undefined));
      expect(d.sections.map(s => s.outro !== undefined)).toEqual(en.sections.map(s => s.outro !== undefined));
      expect([d.title, d.back, d.languageLabel, d.lastUpdated].every(x => x.trim() !== "")).toBe(true);
    }
  });
  it("uses the confirmed organisation details only: no placeholders, no address, no push or Firebase claims, no invented certifications", () => {
    const all = everything();
    expect(all).not.toMatch(/[\[\]]/);
    expect([...new Set(all.match(/[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}/g))]).toEqual(["vmkrathish@gmail.com"]);
    for (const w of ["Firebase", "push", "Push", "புஷ்", "पुश", "notification token", "Address", "முகவரி: ", "पता:", "ISO", "GDPR", "DPDP", "SOC 2", "certified"]) expect(all.includes(w), w).toBe(false);
    for (const l of LANGS) {
      const contact = policyFor(l).sections.at(-1)!.bullets;
      expect(contact).toHaveLength(2);
      expect(contact[0]).toContain("INAIVO");
      expect(contact[1]).toContain("vmkrathish@gmail.com");
    }
    expect(policyFor("english").sections.find(s => s.outro)?.outro).toBe("The app does not contain advertising.");
  });
});

describe("Reviewed Tamil and Hindi corrections", () => {
  const text = (l: PolicyLanguage) => policyFor(l).sections.flatMap(s => [s.heading, s.intro ?? "", ...s.bullets, s.outro ?? ""]).join("\n");
  it("Hindi: a hash is described as a changed value, not encryption, and section 7 says how long data is kept", () => {
    const hi = text("hindi");
    expect(hi).toContain("एकतरफ़ा बदला हुआ मान (हैश)");
    expect(hi).not.toContain("एन्क्रिप्टेड मान");
    expect(hi).toContain("एन्क्रिप्टेड (HTTPS)");   // HTTPS really is encrypted
    expect(policyFor("hindi").sections[6].heading).toBe("7. भंडारण, सुरक्षा और डेटा रखने की अवधि");
  });
  it("Tamil: invoice is இன்வாய்ஸ், role is பங்கு, and legally required sharing is stated plainly", () => {
    const ta = text("tamil");
    expect(ta).not.toContain("விலைப்பட்டிய");
    expect(ta).toContain("இன்வாய்ஸ்");
    expect(ta).not.toContain("பணிப்பொறுப்பு");
    expect(ta).toContain("பங்கு");
    expect(ta).toContain("சட்டப்படி தேவைப்படும் போது தகவல்களைப் பகிர்கிறோம்.");
    expect(ta).not.toContain("பகிரலாம்");
  });
  it("keeps 14 December 2026 as the last-updated date in every language", () => {
    expect(LANGS.map(l => policyFor(l).lastUpdated)).toEqual(["Last updated: 14 December 2026", "கடைசியாகப் புதுப்பிக்கப்பட்டது: 14 டிசம்பர் 2026", "अंतिम अपडेट: 14 दिसंबर 2026"]);
  });
});

describe("Privacy Policy page", () => {
  it("is linked below the Sign in button and opens the policy in English", () => {
    open("/sign-in");
    const signIn = screen.getByRole("button", { name: "Sign in" }), link = screen.getByRole("link", { name: "Privacy Policy" });
    expect(signIn.compareDocumentPosition(link) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    fireEvent.click(link);
    expect(path()).toBe("/privacy-policy");
    expect(screen.getByTestId("policy-title").textContent).toBe("PRIVACY POLICY");
    expect(select().value).toBe("english");
    expect(Array.from(select().options).map(o => o.textContent)).toEqual(["English", "தமிழ்", "हिन्दी"]);
    expect(POLICY_LANGUAGES.map(l => l.name)).toEqual(["English", "தமிழ்", "हिन्दी"]);
  });

  it("switches the whole policy at once, without a reload, and shows each language in full", () => {
    open("/privacy-policy");
    const el = select();
    for (const l of ["tamil", "hindi", "english", "hindi"] as PolicyLanguage[]) {
      choose(l);
      expect(select()).toBe(el);   // the same control: the page did not reload
      expect(select().value).toBe(l);
      const d = policyFor(l), body = within(screen.getByTestId("policy-body"));
      expect(screen.getByTestId("policy-title").textContent).toBe(d.title);
      for (const s of d.sections) {
        expect(body.getByRole("heading", { name: s.heading })).toBeTruthy();
        for (const b of s.bullets) expect(body.getByText(b)).toBeTruthy();
      }
      expect(screen.getByTestId("policy-updated").textContent).toBe(d.lastUpdated);
      expect(screen.getByTestId("policy-body").getAttribute("lang")).toBe(POLICY_LANGUAGES.find(x => x.id === l)!.lang);
      for (const other of LANGS.filter(x => x !== l)) expect(screen.queryByRole("heading", { name: policyFor(other).sections[0].heading })).toBeNull();
    }
  });

  it("Back returns to sign-in, in every language", () => {
    for (const l of LANGS) {
      cleanup();
      open("/privacy-policy");
      choose(l);
      const back = screen.getByTestId("policy-back");
      expect(back.textContent).toContain(policyFor(l).back);
      fireEvent.click(back);
      expect(path()).toBe("/sign-in");
      expect(screen.getByRole("heading", { name: "Sign in" })).toBeTruthy();
    }
  });

  it("works with the browser's back and forward buttons", () => {
    open("/sign-in");
    fireEvent.click(screen.getByRole("link", { name: "Privacy Policy" }));
    expect(path()).toBe("/privacy-policy");
    fireEvent.click(screen.getByText("history-back"));
    expect(path()).toBe("/sign-in");
    expect(screen.getByRole("heading", { name: "Sign in" })).toBeTruthy();
    fireEvent.click(screen.getByText("history-forward"));
    expect(path()).toBe("/privacy-policy");
    expect(screen.getByTestId("policy-title").textContent).toBe("PRIVACY POLICY");
  });

  it("opens by direct address while signed out, even during the opening sequence, without signing anyone in", () => {
    startup.openingMs = 1600;
    open("/privacy-policy");
    expect(path()).toBe("/privacy-policy");
    expect(screen.getByTestId("policy-title").textContent).toBe("PRIVACY POLICY");
    expect(useAuth.getState().accessToken).toBeFalsy();
  });

  it("opens while signed in too, and is not redirected away", () => {
    useAuth.setState({ accessToken: "test-token", user: { id: "u1", role: "ADMIN", name: "Test", mustChangePassword: false } as never });
    open("/privacy-policy");
    expect(path()).toBe("/privacy-policy");
    expect(screen.getByTestId("policy-title").textContent).toBe("PRIVACY POLICY");
    choose("tamil");
    expect(screen.getByTestId("policy-title").textContent).toBe(policyFor("tamil").title);
    expect(useAuth.getState().accessToken).toBe("test-token");   // reading the policy does not touch the session
  });
});
