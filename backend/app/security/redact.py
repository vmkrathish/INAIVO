"""A salesman sees the APPROVED retailer selling price (retailerCasePrice, and the per-unit unitPrice derived from it on the sale screens) and nothing else about money:
no piece or case MRP, no pending price, no totals or credit figures. The catalogue and order services already leave those out; this is the second,
independent layer: whatever a response contains, these keys are removed from every JSON body sent to a SALESMAN (lists, nested objects, any endpoint)."""
import json
from uuid import UUID

# camelCase keys, as they appear on the wire. "total" is deliberately absent: it is the row count of every paged list.
SALESMAN_HIDDEN_KEYS = frozenset({
    "pieceMrp", "caseMrp", "pendingPrice", "priceEffectiveFrom", "currentRetailerCasePrice", "fullCasePrice", "piecePrice",
    "lineTotal", "grandTotal", "subtotal", "taxAmount", "taxRate", "hsnCode", "amount", "creditLimit", "totalAmount", "balanceDue", "invoiceAmount",
    "salesTotal", "saleValue", "price", "mrp",
    "preparedSubtotal",   # the staff preparation subtotal of an order: internal working figure, not part of the bill the salesman quotes
    "pendingDiscountRequest", "lastDiscountDecision", "confirmedByName", "rejectedByName",   # staff-only review facts (Phase D); never sent to a salesman even by mistake
    "discountType", "discountValue", "defaultDiscountType", "defaultDiscountValue", "discountReason",   # discount CONFIGURATION (how a discount is set up): a salesman sees amounts, never the rule
})


def strip_hidden(value, hidden: frozenset[str] = SALESMAN_HIDDEN_KEYS):
    if isinstance(value, dict):
        return {k: strip_hidden(v, hidden) for k, v in value.items() if k not in hidden}
    if isinstance(value, list):
        return [strip_hidden(v, hidden) for v in value]
    return value


# Two places where a salesman legitimately sees a figure the global list hides, each released by path and by exact key, never wholesale:
#   * his own collections ("amount": the cash or UPI he took, not a price), on the payment endpoints;
#   * the invoice he is collecting against (GET /invoices, /invoices/{id}): the document's own totals and tax lines, which the invoice screen and the printed bill
#     show to everybody who holds the bill. Retailer-price rules, credit limits, MRPs, pending prices and customer balances stay hidden here too.
_PAYMENT_AMOUNT_OK = frozenset(SALESMAN_HIDDEN_KEYS - {"amount"})
INVOICE_DOCUMENT_KEYS = frozenset({"subtotal", "grandTotal", "lineTotal", "taxRate", "hsnCode"})
_INVOICE_DOCUMENT_OK = frozenset(SALESMAN_HIDDEN_KEYS - INVOICE_DOCUMENT_KEYS)


# The delivery screens show the salesman his own collections ("amount") and the bill's line totals he is delivering against: exactly these two keys, on /deliveries only.
# Prices, MRPs, tax, credit limits and every other hidden key stay stripped there too.
_DELIVERY_OK = frozenset(SALESMAN_HIDDEN_KEYS - {"amount", "lineTotal"})


def _is_delivery_path(path: str) -> bool:
    return path == "/api/v1/deliveries" or path.startswith("/api/v1/deliveries/")


def _is_payment_path(path: str) -> bool:
    return path.startswith("/api/v1/payments") or (path.startswith("/api/v1/invoices/") and path.endswith("/collections"))


def _is_invoice_document_path(path: str) -> bool:
    parts = [x for x in path.split("/") if x]          # ["api", "v1", "invoices"] (list) or [..., "invoices", "<id>"] (detail); nothing deeper
    return len(parts) in (3, 4) and parts[:3] == ["api", "v1", "invoices"]


# The Create Bill quote (POST /api/v1/orders/quote, nothing else): the salesman already sees every unit price, so the line totals, the subtotal and the default-discount amount the server works out
# from them are shown to him as view-only figures. Exactly these three keys, on exactly this path; MRPs, pending prices, credit limits, balances and every other money key stay stripped.
_QUOTE_OK = frozenset(SALESMAN_HIDDEN_KEYS - {"subtotal", "lineTotal", "amount"})


def _is_quote_path(path: str) -> bool:
    return path == "/api/v1/orders/quote"


# His own order (GET /api/v1/orders/{id}, nothing deeper, nothing else): the order's line totals and subtotal, next to the discount amount and final amount the server already stores on it.
# Exactly these two keys on exactly this path; grandTotal, MRPs, credit limits, balances and every other money key stay stripped, and the order list stays free of money.
_ORDER_DETAIL_OK = frozenset(SALESMAN_HIDDEN_KEYS - {"subtotal", "lineTotal"})
_NOT_AN_ORDER_ID = frozenset({"quote", "flow", "catalogue", "reservations", "customer-picker", "for-customer", "discount-requests", "stats"})


def _is_order_detail_path(path: str) -> bool:
    parts = [x for x in path.split("/") if x]
    if len(parts) != 4 or parts[:3] != ["api", "v1", "orders"] or parts[3] in _NOT_AN_ORDER_ID:
        return False
    try:
        UUID(parts[3])
    except ValueError:
        return False
    return True


# Line sales (/api/v1/line-sales...): the salesman himself bills the shop, so he must see each line amount and the subtotal of the bill he is making.
# Exactly these two keys on these paths; the discount rule, MRPs, credit limits and every other money key stay stripped.
_LINE_SALE_OK = frozenset(SALESMAN_HIDDEN_KEYS - {"subtotal", "amount"})


def _is_line_sale_path(path: str) -> bool:
    return path == "/api/v1/line-sales" or path.startswith("/api/v1/line-sales/")


def redact_body(body: bytes, path: str = "") -> bytes:
    hidden = _LINE_SALE_OK if _is_line_sale_path(path) else _QUOTE_OK if _is_quote_path(path) else _ORDER_DETAIL_OK if _is_order_detail_path(path) else _PAYMENT_AMOUNT_OK if _is_payment_path(path) else _INVOICE_DOCUMENT_OK if _is_invoice_document_path(path) else _DELIVERY_OK if _is_delivery_path(path) else SALESMAN_HIDDEN_KEYS
    try:
        return json.dumps(strip_hidden(json.loads(body), hidden), separators=(",", ":")).encode()
    except ValueError:
        return body
