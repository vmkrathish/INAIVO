/// How an order's existing lines read as one row per product (cases + loose pieces), and what is sent back. Pure integer logic, mirrored by apps/web/src/features/orders/editLines.ts.
/// The server keeps a case line and a loose-piece line separately, each with its own agreed price. A line that stays is sent by its id (price untouched); a unit the order
/// does not have yet is sent as a new line, which the server prices at the product's agreed price.
library;

bool isPieceLine(String unitName, int perUnit) => perUnit == 1 && !unitName.toLowerCase().contains('case');
bool isCaseLine(String unitName, int perUnit) => !isPieceLine(unitName, perUnit) && !RegExp(r'half|quarter', caseSensitive: false).hasMatch(unitName);

/// The lines to send for one product's two boxes. An empty box (0) sends nothing, which removes that line.
List<Map<String, dynamic>> boxItems({required String productId, required int cases, required int loose, String? caseItemId, String? pieceItemId, String? caseUnitId, String? pieceUnitId}) => [
  if (cases > 0) if (caseItemId != null) {'itemId': caseItemId, 'quantity': cases} else if (caseUnitId != null) {'productId': productId, 'packagingOptionId': caseUnitId, 'quantity': cases},
  if (loose > 0) if (pieceItemId != null) {'itemId': pieceItemId, 'quantity': loose} else if (pieceUnitId != null) {'productId': productId, 'packagingOptionId': pieceUnitId, 'quantity': loose},
];
