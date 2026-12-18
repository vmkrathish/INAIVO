import { useState } from "react";
import { POLICY_LANGUAGES, policyFor, type PolicyDocument, type PolicyLanguage } from "./policyContent.ts";
import { DocSection, LegalBar, LegalTitle, SectionNav } from "./LegalKit.tsx";

/** Public legal page: reachable signed out and signed in, English first, switchable to Tamil and Hindi without leaving the page.
 *  It renders the Privacy Policy by default; the Terms & Conditions page passes its own text as `documentFor`, so both share one layout.
 *  The text lives in policyContent.ts / termsContent.ts (the same wording as the mobile app). Back always goes to the sign-in page. */
export function PrivacyPolicyPage({ documentFor = policyFor }: { documentFor?: (l: PolicyLanguage) => PolicyDocument } = {}) {
  const [lang, setLang] = useState<PolicyLanguage>("english");
  const doc = documentFor(lang);
  const htmlLang = POLICY_LANGUAGES.find(l => l.id === lang)!.lang;
  return (
    <div className="x-legal">
      <LegalBar back={doc.back} languageLabel={doc.languageLabel} lang={lang} onLang={setLang} />
      <div className="x-legal-wrap">
        <LegalTitle doc={doc} htmlLang={htmlLang} />
        <div className="x-legal-grid">
          <SectionNav title={doc.title} sections={doc.sections} />
          <article className="x-legal-doc" lang={htmlLang} data-testid="policy-body">
            {doc.sections.map((s, i) => <DocSection key={s.heading} s={s} index={i} />)}
          </article>
        </div>
      </div>
    </div>
  );
}
