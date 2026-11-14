import { divRoundHalfUp, type Paise } from "./money.ts";
import { validatePackaging, type Packaging } from "./packaging.ts";

/**
 * Proportional pricing (capsule v1.3, section 0.3).
 *   line amount = full-case price x whole pieces / pieces per case, rounded half up to the paisa.
 * The division is done once, on the line's total pieces. A rounded per-piece rate is never
 * multiplied, because 9 x Rs 33.33 would give Rs 299.97 for a Rs 300.00 case.
 */
export function lineAmount(casePrice: Paise, packaging: Packaging, totalPieces: number): Paise {
  validatePackaging(packaging);
  if (casePrice < 0n) throw new RangeError("Case price must not be negative");
  if (!Number.isSafeInteger(totalPieces) || totalPieces < 0) {
    throw new RangeError("Quantity must be a whole number of pieces, 0 or more");
  }
  return divRoundHalfUp(casePrice * BigInt(totalPieces), BigInt(packaging.piecesPerCase));
}

/** Per-piece rate for display only. Never use it to compute a line amount. */
export function displayPieceRate(casePrice: Paise, packaging: Packaging): Paise {
  return lineAmount(casePrice, packaging, 1);
}

/** What an order or invoice line keeps, so later product or price edits cannot change history. */
export interface LineSnapshot {
  readonly productId: string;
  readonly productName: string;
  readonly packaging: Packaging;
  readonly casePrice: Paise;
  readonly totalPieces: number;
  readonly amount: Paise;
}

export function snapshotLine(
  product: { id: string; name: string; packaging: Packaging; casePrice: Paise },
  totalPieces: number,
): LineSnapshot {
  return Object.freeze({
    productId: product.id,
    productName: product.name,
    packaging: Object.freeze({ ...product.packaging }),
    casePrice: product.casePrice,
    totalPieces,
    amount: lineAmount(product.casePrice, product.packaging, totalPieces),
  });
}

export function sumLines(lines: readonly LineSnapshot[]): Paise {
  return lines.reduce((total, line) => total + line.amount, 0n);
}
