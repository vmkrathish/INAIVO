/** Pack information shown next to a product name: "12 Qty / Case" (or "24 Qty / Tray" for glass-bottle trays). Empty when the product has no case size on record. */
export function packLabel(casePieces?: number | null, caseLabel?: string | null): string {
  return casePieces && casePieces > 0 ? `${casePieces} Qty / ${caseLabel?.trim() || "Case"}` : "";
}

/** "Bisleri 1L – 12 Qty / Case" */
export function fullProductName(name: string, casePieces?: number | null, caseLabel?: string | null): string {
  const pack = packLabel(casePieces, caseLabel);
  return pack ? `${name} – ${pack}` : name;
}

/** Total pieces for a case + loose pieces entry, using that product's own pieces per case. */
export function totalPieces(cases: number, pieces: number, casePieces: number | null | undefined): number {
  return cases * (casePieces ?? 0) + pieces;
}
