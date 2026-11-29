/** After a save, the server's reply is compared with what was sent. A server that silently ignores a field (an older build that does not know District, say)
 *  must never produce a "saved" message: the person is told which fields were NOT stored. null, undefined and "" count as the same "empty". */
export const SAVED_FIELDS = ["displayName", "ownerName", "gstin", "addressLine1", "addressLine2", "district", "state", "postalCode", "phone", "email", "invoicePrefix", "invoiceFooter", "currencyCode", "bankName", "bankAccountNumber", "bankIfsc", "taxEnabled"] as const;
const LABEL: Record<string, string> = { displayName: "Agency name", bankName: "Bank name", bankAccountNumber: "Account number", bankIfsc: "IFSC code", ownerName: "Proprietor name", gstin: "GSTIN", addressLine1: "Address line 1", addressLine2: "Address line 2", district: "District", state: "State", postalCode: "PIN code", phone: "Phone", email: "Email", invoicePrefix: "Invoice prefix", invoiceFooter: "Invoice footer", currencyCode: "Currency", taxEnabled: "Tax setting" };
const norm = (v: unknown) => (v === null || v === undefined || v === "" ? "" : typeof v === "string" ? v.trim() : String(v));

export function notStored(sent: Record<string, unknown>, saved: Record<string, unknown>): string[] {
  return SAVED_FIELDS.filter(k => k in sent && norm(sent[k]) !== norm(saved[k])).map(k => LABEL[k]);
}
export function notStoredMessage(fields: string[]): string {
  return `${fields.join(", ")} ${fields.length > 1 ? "were" : "was"} NOT saved: the server did not store ${fields.length > 1 ? "them" : "it"}. Nothing was lost on screen. Please try again, and tell your administrator if it keeps happening.`;
}
