import { useState } from "react";
import { Link } from "react-router-dom";
import { POLICY_LANGUAGES, policyFor, type PolicyLanguage } from "./policyContent.ts";

/** Public Privacy Policy: reachable signed out and signed in, English first, switchable to Tamil and Hindi without leaving the page.
 *  The text lives in policyContent.ts (the same wording as the mobile app). Back always goes to the sign-in page; a signed-in person lands on the dashboard from there. */
export function PrivacyPolicyPage() {
  const [lang, setLang] = useState<PolicyLanguage>("english");
  const doc = policyFor(lang);
  const htmlLang = POLICY_LANGUAGES.find(l => l.id === lang)!.lang;
  return (
    <div className="x-policy">
      <div className="x-policy-wrap">
        <Link to="/sign-in" className="x-policy-back" data-testid="policy-back"><span aria-hidden="true">←</span> {doc.back}</Link>
        <div className="x-policy-head">
          <h1 data-testid="policy-title" lang={htmlLang}>{doc.title}</h1>
          <label className="x-policy-lang">
            <span className="x-policy-sr">{doc.languageLabel}</span>
            <select data-testid="policy-language" aria-label={doc.languageLabel} value={lang} onChange={e => setLang(e.target.value as PolicyLanguage)}>
              {POLICY_LANGUAGES.map(l => <option key={l.id} value={l.id} lang={l.lang}>{l.name}</option>)}
            </select>
          </label>
        </div>
        <article className="x-policy-body" lang={htmlLang} data-testid="policy-body">
          {doc.sections.map(s => (
            <section key={s.heading}>
              <h2>{s.heading}</h2>
              {s.intro && <p>{s.intro}</p>}
              {s.bullets.length > 0 && <ul>{s.bullets.map(b => <li key={b}>{b}</li>)}</ul>}
              {s.outro && <p>{s.outro}</p>}
            </section>
          ))}
          <p className="x-policy-updated" data-testid="policy-updated">{doc.lastUpdated}</p>
        </article>
      </div>
    </div>
  );
}
