/**
 * Agency identity is data, entered during onboarding and edited in Agency settings.
 * Nothing here is hardcoded for any agency. Every field may be absent until the agency supplies it.
 */
export interface AgencyProfile {
  readonly agencyId: string;
  readonly legalName: string;
  readonly displayName: string;
  readonly gstin: string | null;
  readonly address: { line1: string; line2: string | null; city: string; state: string; pincode: string } | null;
  readonly phones: readonly string[];
  readonly email: string | null;
  /** Reference to an uploaded file. Null until the agency uploads a logo; there is no built-in logo. */
  readonly logoAssetId: string | null;
}

export interface AgencyInvoiceConfig {
  readonly agencyId: string;
  readonly invoicePrefix: string;
  readonly nextInvoiceNumber: number;
  readonly showLogoOnInvoice: boolean;
  readonly termsText: string | null;
  /** Tax treatment is left unset until the agency's accountant confirms it. */
  readonly taxMode: "unset" | "inclusive" | "exclusive";
}

export type OnboardingStep = "business" | "tax" | "address" | "contact" | "invoice";

/** Steps still missing required data. Logo is optional and never blocks onboarding. */
export function missingOnboardingSteps(p: AgencyProfile, cfg: AgencyInvoiceConfig | null): OnboardingStep[] {
  const missing: OnboardingStep[] = [];
  if (!p.legalName.trim() || !p.displayName.trim()) missing.push("business");
  if (!p.gstin) missing.push("tax");
  if (!p.address) missing.push("address");
  if (p.phones.length === 0) missing.push("contact");
  if (!cfg || !cfg.invoicePrefix.trim()) missing.push("invoice");
  return missing;
}

/** GSTIN shape check only (15 characters: state code, PAN, entity, Z, check character). Not a validity lookup. */
export function hasGstinShape(value: string): boolean {
  return /^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(value);
}
