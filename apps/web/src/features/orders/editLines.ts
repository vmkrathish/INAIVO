/** How an order's existing lines read as one row per product (cases + loose pieces), and what is sent back. Pure integer logic, mirrored by apps/mobile/lib/features/orders/edit_lines.dart.
 *  The server keeps a case line and a loose-piece line separately, each with its own agreed price. A line that stays is sent by its id (price untouched); a unit the order does not
 *  have yet is sent as a new line, which the server prices at the product's agreed price. */
export const isPieceLine = (unitName: string, perUnit: number) => perUnit === 1 && !/case/i.test(unitName);
export const isCaseLine = (unitName: string, perUnit: number) => !isPieceLine(unitName, perUnit) && !/half|quarter/i.test(unitName);

/** The lines to send for one product's two boxes. An empty box (0) sends nothing, which removes that line. */
export function boxItems(b: { productId: string; cases: number; loose: number; caseItemId?: string; pieceItemId?: string; caseUnitId?: string; pieceUnitId?: string | null }) {
  const line = (quantity: number, itemId?: string, unitId?: string | null) => quantity <= 0 ? [] : itemId ? [{ itemId, quantity }] : unitId ? [{ productId: b.productId, packagingOptionId: unitId, quantity }] : [];
  return [...line(b.cases, b.caseItemId, b.caseUnitId), ...line(b.loose, b.pieceItemId, b.pieceUnitId)];
}
