"""Packaging and proportional pricing. Authoritative server-side rules.

The individual piece is the only stored unit. Money is whole paise (int); there is no
floating point anywhere. Rounding: half up to the paisa, computed once per line on its
total pieces, never from a rounded per-piece rate.
"""
from dataclasses import dataclass
from decimal import ROUND_HALF_UP, Decimal


class PackagingError(ValueError):
    pass


class InsufficientStock(Exception):
    def __init__(self, requested: int, available: int):
        super().__init__(f"Only {available} pieces available; {requested} requested")
        self.requested = requested
        self.available = available


@dataclass(frozen=True)
class Packaging:
    pieces_per_case: int
    half_case_pieces: int | None = None
    quarter_case_pieces: int | None = None


def _is_count(n: object) -> bool:
    return isinstance(n, int) and not isinstance(n, bool) and n >= 0


def validate_packaging(p: Packaging) -> None:
    if not isinstance(p.pieces_per_case, int) or isinstance(p.pieces_per_case, bool) or p.pieces_per_case < 1:
        raise PackagingError("Pieces per case must be a whole number of 1 or more")
    for label, v in (("Half case", p.half_case_pieces), ("Quarter case", p.quarter_case_pieces)):
        if v is not None and (not isinstance(v, int) or isinstance(v, bool) or v < 1 or v >= p.pieces_per_case):
            raise PackagingError(f"{label} must be a whole number of pieces, at least 1 and less than a full case")
    if p.half_case_pieces is not None and p.quarter_case_pieces is not None and p.quarter_case_pieces >= p.half_case_pieces:
        raise PackagingError("Quarter case must hold fewer pieces than the half case")


def to_pieces(p: Packaging, *, cases: int = 0, half_cases: int = 0, quarter_cases: int = 0, pieces: int = 0) -> int:
    validate_packaging(p)
    for label, v in (("cases", cases), ("half cases", half_cases), ("quarter cases", quarter_cases), ("pieces", pieces)):
        if not _is_count(v):
            raise PackagingError(f"{label} must be a whole number of 0 or more")
    if half_cases and p.half_case_pieces is None:
        raise PackagingError("This product is not sold in half cases")
    if quarter_cases and p.quarter_case_pieces is None:
        raise PackagingError("This product is not sold in quarter cases")
    return cases * p.pieces_per_case + half_cases * (p.half_case_pieces or 0) + quarter_cases * (p.quarter_case_pieces or 0) + pieces


def normalize(p: Packaging, total_pieces: int) -> tuple[int, int]:
    validate_packaging(p)
    if not _is_count(total_pieces):
        raise PackagingError("Quantity must be a whole number of pieces, 0 or more")
    return divmod(total_pieces, p.pieces_per_case)


def format_quantity(p: Packaging, total_pieces: int) -> str:
    cases, pieces = normalize(p, total_pieces)
    return f"{cases} {'case' if cases == 1 else 'cases'} {pieces} {'piece' if pieces == 1 else 'pieces'}"


def line_amount(case_price_paise: int, p: Packaging, total_pieces: int) -> int:
    """case price x pieces / pieces per case, rounded half up to the paisa."""
    validate_packaging(p)
    if not _is_count(case_price_paise):
        raise PackagingError("Case price must be a whole number of paise, 0 or more")
    if not _is_count(total_pieces):
        raise PackagingError("Quantity must be a whole number of pieces, 0 or more")
    return (2 * case_price_paise * total_pieces + p.pieces_per_case) // (2 * p.pieces_per_case)


def unit_options(p: Packaging, case_price_paise: int) -> list[dict]:
    """Ordering units a product offers, each with its proportional price."""
    opts = [("CASE", p.pieces_per_case)]
    if p.half_case_pieces:
        opts.append(("HALF_CASE", p.half_case_pieces))
    if p.quarter_case_pieces:
        opts.append(("QUARTER_CASE", p.quarter_case_pieces))
    opts.append(("PIECE", 1))
    return [{"unit": u, "pieces": n, "amount_paise": line_amount(case_price_paise, p, n)} for u, n in opts]


def parse_rupees(text: str) -> int:
    import re

    cleaned = re.sub(r"[₹,\s]", "", text)
    if not re.fullmatch(r"\d+(\.\d{1,2})?", cleaned):
        raise PackagingError(f'Not a valid rupee amount: "{text}"')
    whole, _, frac = cleaned.partition(".")
    return int(whole) * 100 + int(frac.ljust(2, "0") or "0")


def format_inr(paise: int) -> str:
    neg, a = paise < 0, abs(paise)
    rupees, p = str(a // 100), a % 100
    head, tail = rupees[:-3], rupees[-3:]
    if head:
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        tail = ",".join(groups) + "," + tail
    return f"{'-' if neg else ''}₹{tail}.{p:02d}"


CENT = Decimal("0.01")


def line_amount_decimal(full_case_price: Decimal, pieces_per_case: int, pieces: int) -> Decimal:
    """NUMERIC-safe line amount: full-case price x pieces / pieces per case, rounded half up to 2 places, once per line.
    Never multiply a rounded per-piece price: 9 x 33.33 would give 299.97 for a 300.00 case."""
    if pieces_per_case < 1 or pieces < 0 or full_case_price < 0:
        raise PackagingError("Invalid quantity or price")
    return (full_case_price * Decimal(pieces) / Decimal(pieces_per_case)).quantize(CENT, rounding=ROUND_HALF_UP)


def piece_price(full_case_price: Decimal, pieces_per_case: int) -> Decimal:
    """Per-piece price held to 4 places (the database column is NUMERIC(14,4)); for display, not for line totals."""
    return (full_case_price / Decimal(pieces_per_case)).quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)
