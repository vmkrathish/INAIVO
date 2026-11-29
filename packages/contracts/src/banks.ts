/** Indian bank directory used by the Agency Profile bank-name picker.
 *
 *  Source: the Reserve Bank of India's published lists of scheduled commercial, small-finance and payments banks, together with the 4-letter bank code each uses at the start of its IFSC.
 *  It is a static, version-controlled list (no runtime lookup, no scraping, nothing sent to a third party). Reviewed 2026-11-29; to add or correct a bank, edit this array and run
 *  `npm run gen:banks` in packages/contracts (it rewrites apps/mobile/lib/data/bank_directory.dart; a test fails if the two drift apart).
 *  The picker ALWAYS allows a custom name, so a bank missing here never blocks an agency. The IFSC prefix is used only to show a gentle warning, never to reject a value.
 */
export interface BankEntry { name: string; ifscPrefix: string }
export const BANK_DIRECTORY_REVIEWED = "2026-11-29";

export const BANKS: readonly BankEntry[] = [
  { name: "State Bank of India", ifscPrefix: "SBIN" }, { name: "Punjab National Bank", ifscPrefix: "PUNB" }, { name: "Bank of Baroda", ifscPrefix: "BARB" },
  { name: "Canara Bank", ifscPrefix: "CNRB" }, { name: "Union Bank of India", ifscPrefix: "UBIN" }, { name: "Bank of India", ifscPrefix: "BKID" },
  { name: "Indian Bank", ifscPrefix: "IDIB" }, { name: "Central Bank of India", ifscPrefix: "CBIN" }, { name: "Indian Overseas Bank", ifscPrefix: "IOBA" },
  { name: "UCO Bank", ifscPrefix: "UCBA" }, { name: "Bank of Maharashtra", ifscPrefix: "MAHB" }, { name: "Punjab & Sind Bank", ifscPrefix: "PSIB" },
  { name: "IDBI Bank", ifscPrefix: "IBKL" },
  { name: "HDFC Bank", ifscPrefix: "HDFC" }, { name: "ICICI Bank", ifscPrefix: "ICIC" }, { name: "Axis Bank", ifscPrefix: "UTIB" },
  { name: "Kotak Mahindra Bank", ifscPrefix: "KKBK" }, { name: "IndusInd Bank", ifscPrefix: "INDB" }, { name: "Yes Bank", ifscPrefix: "YESB" },
  { name: "IDFC FIRST Bank", ifscPrefix: "IDFB" }, { name: "Federal Bank", ifscPrefix: "FDRL" }, { name: "South Indian Bank", ifscPrefix: "SIBL" },
  { name: "Karur Vysya Bank", ifscPrefix: "KVBL" }, { name: "Tamilnad Mercantile Bank", ifscPrefix: "TMBL" }, { name: "City Union Bank", ifscPrefix: "CIUB" },
  { name: "Karnataka Bank", ifscPrefix: "KARB" }, { name: "Dhanlaxmi Bank", ifscPrefix: "DLXB" }, { name: "RBL Bank", ifscPrefix: "RATN" },
  { name: "Bandhan Bank", ifscPrefix: "BDBL" }, { name: "CSB Bank", ifscPrefix: "CSBK" }, { name: "Jammu & Kashmir Bank", ifscPrefix: "JAKA" },
  { name: "DCB Bank", ifscPrefix: "DCBL" }, { name: "Nainital Bank", ifscPrefix: "NTBL" },
  { name: "AU Small Finance Bank", ifscPrefix: "AUBL" }, { name: "Equitas Small Finance Bank", ifscPrefix: "ESFB" }, { name: "Ujjivan Small Finance Bank", ifscPrefix: "USFB" },
  { name: "ESAF Small Finance Bank", ifscPrefix: "ESMF" }, { name: "Utkarsh Small Finance Bank", ifscPrefix: "UTKS" }, { name: "Jana Small Finance Bank", ifscPrefix: "JSFB" },
  { name: "Suryoday Small Finance Bank", ifscPrefix: "SURY" },
  { name: "India Post Payments Bank", ifscPrefix: "IPOS" }, { name: "Airtel Payments Bank", ifscPrefix: "AIRP" }, { name: "Paytm Payments Bank", ifscPrefix: "PYTM" },
];

const norm = (s: string) => s.toLowerCase().replace(/&/g, " and ").replace(/[^a-z0-9]+/g, " ").trim();

/** Banks whose name contains every word typed (any order, case and punctuation ignored); names that START with the text come first. */
export function searchBanks(query: string, list: readonly BankEntry[] = BANKS): BankEntry[] {
  const words = norm(query).split(" ").filter(Boolean);
  if (!words.length) return [...list];
  const hits = list.filter(b => { const n = norm(b.name); return words.every(w => n.includes(w)); });
  const q = norm(query);
  return hits.sort((a, b) => Number(norm(b.name).startsWith(q)) - Number(norm(a.name).startsWith(q)));
}

/** The directory entry for a stored name, ignoring case and punctuation. */
export function findBank(name: string | null | undefined): BankEntry | undefined {
  const n = norm(name ?? "");
  return n ? BANKS.find(b => norm(b.name) === n) : undefined;
}

/** A gentle consistency hint: the bank name and the first four IFSC letters disagree. Returns null when either is unknown (a custom bank is never flagged). */
export function ifscBankHint(bankName: string | null | undefined, ifsc: string | null | undefined): string | null {
  const bank = findBank(bankName); const code = (ifsc ?? "").trim().toUpperCase();
  if (!bank || code.length < 4) return null;
  return code.slice(0, 4) === bank.ifscPrefix ? null : `${bank.name} IFSC codes start with ${bank.ifscPrefix}. Please check the bank name and the IFSC against a cheque or passbook.`;
}
