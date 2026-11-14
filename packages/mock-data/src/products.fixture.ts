/**
 * MOCK DATA. Neutral placeholders for development and tests only.
 * Not SRS Agency data. Never seed these into a real database.
 */
import type { Packaging } from "../../domain/src/index.ts";

export const MOCK = true as const;

export const mockProducts: ReadonlyArray<{
  id: string; name: string; packaging: Packaging; casePrice: bigint; availablePieces: number;
}> = [
  { id: "mock-product-a", name: "Sample product A", packaging: { piecesPerCase: 9, halfCasePieces: 5, quarterCasePieces: 3 }, casePrice: 30000n, availablePieces: 162 },
  { id: "mock-product-b", name: "Sample product B", packaging: { piecesPerCase: 24, halfCasePieces: 12, quarterCasePieces: 6 }, casePrice: 72000n, availablePieces: 480 },
  { id: "mock-product-c", name: "Sample product C", packaging: { piecesPerCase: 12 }, casePrice: 50000n, availablePieces: 0 },
];
