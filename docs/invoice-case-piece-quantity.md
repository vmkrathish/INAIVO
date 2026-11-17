# Invoice case + piece quantity and pricing

## Qty notation
One Qty field holds cases and loose pieces: the digits after the point are **loose pieces**, not a fraction.

| Qty | Meaning |
|---|---|
| `3` | 3 cases |
| `0.03` | 3 pieces |
| `5.02` | 5 cases + 2 pieces |
| `3.05` (9 per case) | 3 cases + 5 pieces = 32 pieces |

Loose pieces must be smaller than pieces-per-case; negatives and malformed text are rejected. The encoded value is never multiplied and never stored as inventory: the backend stores total pieces (`quantity_pieces`) and derives cases / loose from the case size.
Shared vectors: `packages/contracts/qty-vectors.json` (used by backend, React and Flutter tests).

## Pricing rule
- piece rate = round-half-up(case rate / pieces per case, 2 dp)
- amount = cases x case rate + min(loose x piece rate, case rate)

The cap exists so rounding a piece rate up can never make loose pieces dearer than one whole case (only reachable for cases priced under about Rs 3); totals therefore never fall as pieces are added. All arithmetic uses decimal types, rounded half-up to the paisa. Subtotal is the sum of lines; GST, discount, round-off, credit and payable logic are unchanged. Issued invoices keep their stored line totals.

## Rendering
Every invoice output (React preview, print, download, shared link, Flutter preview/print/share) is the server-rendered PDF from `GET /invoices/{id}/pdf` (`app/services/invoice_pdf.py`), fed by persisted line data. Columns: Sno. | Product Description | Qty | Piece MRP | Piece Rate | Case Rate | Amount. Nothing recalculates in the PDF layer.
