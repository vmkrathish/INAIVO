/**
 * Packaging rule (capsule v1.3, section 0.2).
 * The individual piece is the only unit stored. Cases, half cases and quarter cases
 * are entry and display conveniences, each a whole number of pieces configured per product.
 */
export interface Packaging {
  /** Authoritative conversion basis. */
  readonly piecesPerCase: number;
  /** Whole pieces sold as a "half case", if the agency offers one for this product. */
  readonly halfCasePieces?: number;
  /** Whole pieces sold as a "quarter case", if the agency offers one for this product. */
  readonly quarterCasePieces?: number;
}

export interface QuantityEntry {
  readonly cases?: number;
  readonly halfCases?: number;
  readonly quarterCases?: number;
  readonly pieces?: number;
}

export interface CaseBreakdown {
  readonly cases: number;
  readonly pieces: number;
}

export class PackagingError extends Error {}

const isCount = (n: number) => Number.isSafeInteger(n) && n >= 0;

export function validatePackaging(p: Packaging): void {
  if (!Number.isSafeInteger(p.piecesPerCase) || p.piecesPerCase < 1) {
    throw new PackagingError("Pieces per case must be a whole number of 1 or more");
  }
  const check = (label: string, value: number | undefined) => {
    if (value === undefined) return;
    if (!Number.isSafeInteger(value) || value < 1 || value >= p.piecesPerCase) {
      throw new PackagingError(`${label} must be a whole number of pieces, at least 1 and less than a full case`);
    }
  };
  check("Half case", p.halfCasePieces);
  check("Quarter case", p.quarterCasePieces);
  if (p.halfCasePieces !== undefined && p.quarterCasePieces !== undefined && p.quarterCasePieces >= p.halfCasePieces) {
    throw new PackagingError("Quarter case must hold fewer pieces than the half case");
  }
}

/** Convert whatever the person entered into the canonical whole-piece quantity. */
export function toPieces(p: Packaging, entry: QuantityEntry): number {
  validatePackaging(p);
  const { cases = 0, halfCases = 0, quarterCases = 0, pieces = 0 } = entry;
  for (const [label, value] of Object.entries({ cases, halfCases, quarterCases, pieces })) {
    if (!isCount(value)) throw new PackagingError(`${label} must be a whole number of 0 or more`);
  }
  if (halfCases > 0 && p.halfCasePieces === undefined) {
    throw new PackagingError("This product is not sold in half cases");
  }
  if (quarterCases > 0 && p.quarterCasePieces === undefined) {
    throw new PackagingError("This product is not sold in quarter cases");
  }
  const total =
    cases * p.piecesPerCase +
    halfCases * (p.halfCasePieces ?? 0) +
    quarterCases * (p.quarterCasePieces ?? 0) +
    pieces;
  if (!Number.isSafeInteger(total)) throw new PackagingError("Quantity is too large");
  return total;
}

/** Whole cases plus loose pieces, by the product's own case capacity. */
export function normalize(p: Packaging, totalPieces: number): CaseBreakdown {
  validatePackaging(p);
  if (!isCount(totalPieces)) throw new PackagingError("Quantity must be a whole number of pieces, 0 or more");
  return { cases: Math.floor(totalPieces / p.piecesPerCase), pieces: totalPieces % p.piecesPerCase };
}

export function formatQuantity(p: Packaging, totalPieces: number): string {
  const { cases, pieces } = normalize(p, totalPieces);
  const c = `${cases} ${cases === 1 ? "case" : "cases"}`;
  const pc = `${pieces} ${pieces === 1 ? "piece" : "pieces"}`;
  return `${c} ${pc}`;
}

export class InsufficientStockError extends Error {
  readonly requestedPieces: number;
  readonly availablePieces: number;
  constructor(requestedPieces: number, availablePieces: number) {
    super(`Only ${availablePieces} pieces available; ${requestedPieces} requested`);
    this.requestedPieces = requestedPieces;
    this.availablePieces = availablePieces;
  }
}

/** Confirmed orders and bills may never exceed available stock. Pre-bookings do not call this. */
export function assertWithinStock(requestedPieces: number, availablePieces: number): void {
  if (!isCount(requestedPieces) || !isCount(availablePieces)) {
    throw new PackagingError("Quantities must be whole numbers of 0 or more");
  }
  if (requestedPieces > availablePieces) throw new InsufficientStockError(requestedPieces, availablePieces);
}
