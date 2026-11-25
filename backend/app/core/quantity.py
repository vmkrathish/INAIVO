"""The one place case / loose-piece arithmetic lives (backend). Integers only: no floats, no rounding.

    total pieces = cases x pieces-per-case + loose pieces
    normalised   = total // per_case complete cases + total % per_case loose pieces
    (per_case == 1: every piece is a case, so the remainder is always 0; per_case unknown: loose pieces only)

The React (`apps/web/src/lib/qty.ts`) and Flutter (`apps/mobile/lib/core/qty.dart`) copies mirror these functions and are only for instant
feedback: the server is always authoritative and re-checks everything against the real stock inside its own transaction.
"""
from dataclasses import dataclass

MAX_PIECES = 100_000_000   # far above any real stock; stops overflow and absurd entries early


class QuantityError(ValueError):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code, self.message = code, message


@dataclass(frozen=True)
class Qty:
    cases: int          # complete cases after normalisation
    loose: int          # remaining loose pieces after normalisation
    total: int          # total pieces
    per_case: int | None


def _whole(name: str, v) -> int:
    if isinstance(v, bool) or not isinstance(v, int):
        raise QuantityError("INVALID_QUANTITY", f"{name} must be a whole number")
    if v < 0:
        raise QuantityError("INVALID_QUANTITY", f"{name} cannot be negative")
    return v


def split(total: int, per_case: int | None) -> tuple[int, int]:
    """Total pieces -> (complete cases, loose pieces). Without a case size everything is loose."""
    _whole("Quantity", total)
    if not per_case or per_case < 1:
        return 0, total
    return total // per_case, total % per_case


def mixed_pack_split(rows) -> tuple[int, int]:
    """(whole cases, loose pieces) over (pieces on hand, pieces per case) pairs. Each product is split by its OWN pack size, never one common size, and the results are
    added up: a mixed-pack total. A product with no usable case size has no cases: all of its pieces count as loose, so cases x pack size + loose always rebuilds the pieces.
    The one place this is calculated: the dashboards and the stock summaries all use it."""
    cases = loose = 0
    for pieces, ppc in rows:
        c, l = split(max(int(pieces), 0), ppc)
        cases += c
        loose += l
    return cases, loose


def total_pieces(cases: int, loose: int, per_case: int | None) -> int:
    cases, loose = _whole("Cases", cases), _whole("Loose pieces", loose)
    if cases and (not per_case or per_case < 1):
        raise QuantityError("NO_CASE_SIZE", "This product has no case size set, so enter loose pieces only")
    total = cases * (per_case or 0) + loose
    if total > MAX_PIECES:
        raise QuantityError("QUANTITY_TOO_LARGE", "That quantity is too large")
    return total


def normalize(cases: int, loose: int, per_case: int | None) -> Qty:
    total = total_pieces(cases, loose, per_case)
    c, l = split(total, per_case)
    return Qty(c, l, total, per_case if per_case and per_case >= 1 else None)


def check_available(total: int, available: int, name: str = "this product") -> None:
    """Raise unless `total` pieces can be taken from `available` pieces. Never allows stock to go negative."""
    if total <= 0:
        raise QuantityError("QUANTITY_REQUIRED", "Enter a quantity greater than zero")
    if total > max(available, 0):
        raise QuantityError("INSUFFICIENT_STOCK", f"Not enough stock of {name}: {max(available, 0)} pieces available, {total} requested")


def describe(total: int, per_case: int | None) -> str:
    """'50 cases (600 pieces)', '2 cases + 4 pieces (28 pieces)', '5 pieces' when the product has no case size."""
    def pc(n: int) -> str:
        return f"{n:,} {'piece' if n == 1 else 'pieces'}"
    if not per_case or per_case < 1:
        return pc(total)
    c, l = split(total, per_case)
    parts = " + ".join(x for x in ([f"{c:,} {'case' if c == 1 else 'cases'}"] if c > 0 or l == 0 else []) + ([pc(l)] if l > 0 else []))
    return f"{parts} ({pc(total)})"


def threshold_pieces(cases: int, loose: int, per_case: int | None) -> int:
    """Low-stock threshold entered as cases + loose pieces -> the effective piece threshold (0 is allowed: alert only when empty)."""
    return total_pieces(cases, loose, per_case)
