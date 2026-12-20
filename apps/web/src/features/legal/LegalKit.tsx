import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { POLICY_LANGUAGES, type PolicyDocument, type PolicyLanguage, type PolicySection } from "./policyContent.ts";

/** The pieces the sign-in page and the two legal pages (Privacy Policy, Terms & Conditions) share, so they read as one design.
 *  Flutter has the same set in apps/mobile/lib/features/legal/legal_kit.dart; keep the two in step. */

/** "Privacy Policy | Terms & Conditions", shown together below the Sign in button. */
export function LegalLinks() {
  return (
    <div className="x-auth-legal">
      <Link to="/privacy-policy">Privacy Policy</Link>
      <span aria-hidden="true">|</span>
      <Link to="/terms-and-conditions">Terms &amp; Conditions</Link>
    </div>
  );
}

/** The rounded language selector. The chosen language is always the one shown on it. */
export function LanguageSelect({ value, label, onChange }: { value: PolicyLanguage; label: string; onChange: (l: PolicyLanguage) => void }) {
  return (
    <label className="x-legal-lang">
      <svg aria-hidden="true" viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"><circle cx="12" cy="12" r="9" /><path d="M3 12h18M12 3c2.6 2.7 3.9 5.7 3.9 9s-1.3 6.3-3.9 9c-2.6-2.7-3.9-5.7-3.9-9S9.4 5.7 12 3z" /></svg>
      <span className="x-legal-sr">{label}</span>
      <select data-testid="policy-language" aria-label={label} value={value} onChange={e => onChange(e.target.value as PolicyLanguage)}>
        {POLICY_LANGUAGES.map(l => <option key={l.id} value={l.id} lang={l.lang}>{l.name}</option>)}
      </select>
    </label>
  );
}

/** Sticky top bar: Back to Sign in on the left, the language selector on the right. Always reachable while reading. */
export function LegalBar({ back, languageLabel, lang, onLang }: { back: string; languageLabel: string; lang: PolicyLanguage; onLang: (l: PolicyLanguage) => void }) {
  return (
    <header className="x-legal-bar">
      <div className="x-legal-bar-in">
        <Link to="/sign-in" className="x-legal-back" data-testid="policy-back">
          <svg aria-hidden="true" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M15 18l-6-6 6-6" /></svg>
          {back}
        </Link>
        <LanguageSelect value={lang} label={languageLabel} onChange={onLang} />
      </div>
    </header>
  );
}

/** Brand mark, bold title and, immediately beneath it, the last-updated date. */
export function LegalTitle({ doc, htmlLang }: { doc: PolicyDocument; htmlLang: string }) {
  return (
    <div className="x-legal-hero">
      <div className="x-legal-mark"><img src="/brand/inaivo-logo-128.png" alt="" width={28} height={28} /><span>INAIVO</span></div>
      <h1 data-testid="policy-title" lang={htmlLang}>{doc.title}</h1>
      <p className="x-legal-updated" data-testid="policy-updated" lang={htmlLang}>{doc.lastUpdated}</p>
    </div>
  );
}

export const sectionId = (i: number) => `legal-sec-${i + 1}`;

/** One numbered section: heading (the number is part of the approved text), paragraphs and bullets. Text is rendered exactly as supplied. */
export function DocSection({ s, index }: { s: PolicySection; index: number }) {
  const paras = s.intro ? s.intro.split("\n\n") : [];
  return (
    <section id={sectionId(index)} className="x-legal-sec">
      <h2>{s.heading}</h2>
      {paras.map((t, i) => <p key={t} className={index === 0 && i === 0 ? "lead" : undefined}>{t}</p>)}
      {s.bullets.length > 0 && <ul>{s.bullets.map(b => <li key={b}>{b}</li>)}</ul>}
      {s.outro && <p>{s.outro}</p>}
    </section>
  );
}

/** Section navigation for wide screens: scrolls to a section without adding browser history, and marks the one being read. */
export function SectionNav({ title, sections }: { title: string; sections: PolicySection[] }) {
  const [active, setActive] = useState(0);
  useEffect(() => {
    if (typeof IntersectionObserver === "undefined") return;
    const els = sections.map((_, i) => document.getElementById(sectionId(i))).filter((e): e is HTMLElement => !!e);
    const seen = new Map<Element, boolean>();
    const io = new IntersectionObserver(entries => {
      for (const e of entries) seen.set(e.target, e.isIntersecting);
      const first = els.findIndex(el => seen.get(el));
      if (first >= 0) setActive(first);
    }, { rootMargin: "-96px 0px -60% 0px" });
    els.forEach(el => io.observe(el));
    return () => io.disconnect();
  }, [sections]);
  return (
    <nav className="x-legal-nav" aria-label={title}>
      <ol>
        {sections.map((s, i) => (
          <li key={s.heading}>
            <a href={`#${sectionId(i)}`} aria-current={i === active ? "true" : undefined}
              onClick={e => { e.preventDefault(); document.getElementById(sectionId(i))?.scrollIntoView({ behavior: "smooth", block: "start" }); setActive(i); }}>{s.heading}</a>
          </li>
        ))}
      </ol>
    </nav>
  );
}
