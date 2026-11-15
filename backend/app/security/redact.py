"""A salesman never sees a price. The catalogue and order services already leave prices out for him; this is the second, independent layer: whatever a
response contains, these keys are removed from every JSON body sent to a SALESMAN (lists, nested objects, any endpoint)."""
import json

# camelCase keys, as they appear on the wire. "total" is deliberately absent: it is the row count of every paged list.
SALESMAN_HIDDEN_KEYS = frozenset({
    "pieceMrp", "caseMrp", "retailerCasePrice", "distributorCasePrice", "pendingPrice", "priceEffectiveFrom", "currentRetailerCasePrice", "fullCasePrice", "piecePrice",
    "unitPrice", "lineTotal", "grandTotal", "subtotal", "taxAmount", "taxRate", "hsnCode", "amount", "creditLimit", "totalAmount", "balanceDue", "invoiceAmount",
    "salesTotal", "saleValue", "price", "mrp",
})


def strip_hidden(value, hidden: frozenset[str] = SALESMAN_HIDDEN_KEYS):
    if isinstance(value, dict):
        return {k: strip_hidden(v, hidden) for k, v in value.items() if k not in hidden}
    if isinstance(value, list):
        return [strip_hidden(v, hidden) for v in value]
    return value


def redact_body(body: bytes) -> bytes:
    try:
        return json.dumps(strip_hidden(json.loads(body)), separators=(",", ":")).encode()
    except ValueError:
        return body
