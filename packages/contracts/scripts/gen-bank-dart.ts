// Builds apps/mobile/lib/data/bank_directory.dart from src/banks.ts (run `npm run gen:banks` here; the web test fails if the file drifts).
import { BANKS, BANK_DIRECTORY_REVIEWED } from "../src/banks.ts";
export function dartBankDirectory(): string {
  const rows = BANKS.map(b => `  BankEntry('${b.name.replace(/'/g, "\\'")}', '${b.ifscPrefix}'),`).join("\n");
  return `// GENERATED from packages/contracts/src/banks.ts by \`npm run gen:banks\` (packages/contracts). Do not edit by hand.
// Source: RBI lists of scheduled commercial, small-finance and payments banks; reviewed ${BANK_DIRECTORY_REVIEWED}. A custom bank name is always allowed.
class BankEntry {
  const BankEntry(this.name, this.ifscPrefix);
  final String name;
  final String ifscPrefix;
}

const bankDirectoryReviewed = '${BANK_DIRECTORY_REVIEWED}';

const List<BankEntry> bankDirectory = [
${rows}
];
`;
}

