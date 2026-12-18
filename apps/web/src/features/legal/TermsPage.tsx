import { PrivacyPolicyPage } from "./PrivacyPolicyPage.tsx";
import { termsFor } from "./termsContent.ts";

/** Public Terms & Conditions: the Privacy Policy page layout with the Terms text (English first; Tamil and Hindi without a reload). */
export function TermsPage() {
  return <PrivacyPolicyPage documentFor={termsFor} />;
}
