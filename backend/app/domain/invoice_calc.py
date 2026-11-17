"""Pure invoice helpers: money formatting, the cases.pieces quantity notation and Indian amount-in-words. No database, no I/O.

The authoritative amounts are computed by the database (migration 0027: amount = whole cases x rate per case + loose pieces x piece rate, piece rate = rate per case / pieces per case to the paisa;
round off to the whole rupee). `line_amount` and `totals` here mirror that arithmetic exactly so tests can prove the two agree.
"""
import re
from decimal import ROUND_HALF_UP, Decimal

CENT = Decimal("0.01")
_ONES = ("Zero One Two Three Four Five Six Seven Eight Nine Ten Eleven Twelve Thirteen Fourteen Fifteen Sixteen Seventeen Eighteen Nineteen").split()
_TENS = ("", "", "Twenty", "Thirty", "Forty", "Fifty", "Sixty", "Seventy", "Eighty", "Ninety")


def q2(value: Decimal | int | str) -> Decimal:
    return Decimal(value).quantize(CENT, rounding=ROUND_HALF_UP)


def piece_rate(rate_per_case: Decimal, pieces_per_case: int) -> Decimal:
    """Retailer rate of one piece: rate per case / pieces per case, rounded half up to the paisa (what the invoice prints and what loose pieces are billed at)."""
    if pieces_per_case < 1 or rate_per_case < 0:
        raise ValueError("invalid invoice line")
    return (Decimal(rate_per_case) / Decimal(pieces_per_case)).quantize(CENT, rounding=ROUND_HALF_UP)


def line_amount(rate_per_case: Decimal, pieces: int, pieces_per_case: int) -> Decimal:
    """whole cases x rate per case + loose pieces x piece rate. `pieces` is the TOTAL piece count; it is split into cases and loose pieces first, so the encoded
    display quantity ('5.02') is never multiplied. Complementary lines carry a rate of 0 and so amount 0."""
    if pieces_per_case < 1 or pieces < 1 or rate_per_case < 0:
        raise ValueError("invalid invoice line")
    cases, loose = divmod(int(pieces), int(pieces_per_case))
    loose_cost = min(Decimal(loose) * piece_rate(rate_per_case, pieces_per_case), Decimal(rate_per_case))   # loose pieces never cost more than one whole case
    return q2(Decimal(cases) * Decimal(rate_per_case) + loose_cost)


def totals(lines: list[tuple[Decimal, Decimal, Decimal, Decimal]], balance_payable: Decimal = Decimal(0), credit_limit: Decimal | None = None) -> dict[str, Decimal]:
    """lines = (amount, cgst, sgst, igst) per line. Gross = (subtotal + tax) rounded to the whole rupee; amount payable = gross + balance payable."""
    sub = sum((a for a, _, _, _ in lines), Decimal(0))
    cg, sg, ig = (sum((x[i] for x in lines), Decimal(0)) for i in (1, 2, 3))
    pre = sub + cg + sg + ig
    gross = pre.quantize(Decimal(1), rounding=ROUND_HALF_UP)
    payable = gross + balance_payable
    credit = max((credit_limit or Decimal(0)) - payable, Decimal(0))
    return {"subtotal": q2(sub), "cgst": q2(cg), "sgst": q2(sg), "igst": q2(ig), "round_off": q2(gross - pre), "gross": q2(gross),
            "balance_payable": q2(balance_payable), "amount_payable": q2(payable), "credit_available": q2(credit)}


class QtyError(ValueError):
    """A quantity typed in the combined notation that cannot be accepted; the message is shown to the person as it is."""


_QTY = re.compile(r"^(\d{0,6})(?:\.(\d{0,3}))?$")


def parse_qty(text: str, pieces_per_case: int) -> tuple[int, int, int]:
    """The combined Qty notation -> (cases, loose pieces, total pieces). The digits after the point are LOOSE PIECES, not a fraction of a case:
    '3' = 3 cases, '0.03' = 3 pieces, '5.02' = 5 cases + 2 pieces, '10.11' = 10 cases + 11 pieces. Never converted through a float or a Decimal."""
    t = (text or "").strip()
    if not t:
        raise QtyError("Enter a quantity")
    if t.startswith("-"):
        raise QtyError("Quantity cannot be negative")
    m = _QTY.match(t)
    if not m or (m.group(1) == "" and not m.group(2)):
        raise QtyError("Enter cases, or cases.pieces such as 5.02 (5 cases and 2 pieces)")
    cases, loose = int(m.group(1) or 0), int(m.group(2) or 0)
    ppc = max(int(pieces_per_case), 1)
    if loose >= ppc and loose > 0:
        raise QtyError(f"Loose pieces ({loose}) must be fewer than the pack size ({ppc}). Enter {cases + loose // ppc}.{loose % ppc:02d} instead." if ppc > 1 else
                       "This product is sold only in whole cases, so there are no loose pieces")
    total = cases * ppc + loose
    if total < 1:
        raise QtyError("Enter a quantity greater than zero")
    return cases, loose, total


def format_qty(pieces: int, pieces_per_case: int, complementary: bool = False) -> str:
    """Total pieces -> the combined notation: whole cases '3'; cases and loose pieces '5.02'; loose pieces only '0.03'. Loose pieces are always two digits ('0.03', '10.11').
    (`complementary` is accepted for older callers; complementary lines print the same way.)"""
    cases, loose = divmod(int(pieces), max(int(pieces_per_case), 1))
    return str(cases) if loose == 0 else f"{cases}.{loose:02d}"


def describe_product(name: str, pieces_per_case: int | None, complementary: bool = False) -> str:
    """Product Description printed on an invoice: the catalogue name (brand + variety + volume) followed by the pieces per case from the packaging, e.g. 'Bisleri 1L 12qty'.
    A complementary line is marked in the description (the table has no separate type column)."""
    base = (name or "").strip()
    if pieces_per_case and int(pieces_per_case) >= 1 and not re.search(r"\d+\s*qty$", base, re.I):
        base = f"{base} {int(pieces_per_case)}qty"
    return f"{base} (Complementary)" if complementary else base


def money(value: Decimal | str | int, prefix: str = "Rs.") -> str:
    """Indian digit grouping with two decimals: Rs.1,25,000.50."""
    d = q2(value)
    sign = "-" if d < 0 else ""
    whole, frac = f"{abs(d):.2f}".split(".")
    if len(whole) > 3:
        head, tail = whole[:-3], whole[-3:]
        parts = []
        while len(head) > 2:
            parts.insert(0, head[-2:])
            head = head[:-2]
        if head:
            parts.insert(0, head)
        whole = ",".join(parts) + "," + tail
    return f"{sign}{prefix}{whole}.{frac}"


def _below_thousand(n: int) -> str:
    out = []
    if n >= 100:
        out.append(_ONES[n // 100] + " Hundred")
        n %= 100
        if n:
            out.append("And")
    if n >= 20:
        out.append(_TENS[n // 10] + (f" {_ONES[n % 10]}" if n % 10 else ""))
    elif n > 0 or not out:
        out.append(_ONES[n])
    return " ".join(out)


def amount_in_words(value: Decimal | str | int) -> str:
    """Indian numbering (thousand, lakh, crore): 5460 -> 'Five Thousand, Four Hundred And Sixty Rupees Only'. Paise are spelled out when present."""
    d = q2(value)
    if d < 0:
        return "Minus " + amount_in_words(-d)
    rupees, paise = int(d), int((d - int(d)) * 100)
    if rupees == 0 and paise == 0:
        return "Zero Rupees Only"
    parts = []
    crore, rupees_rem = divmod(rupees, 10_000_000)
    lakh, rupees_rem = divmod(rupees_rem, 100_000)
    thousand, rest = divmod(rupees_rem, 1000)
    for n, name in ((crore, "Crore"), (lakh, "Lakh"), (thousand, "Thousand")):
        if n:
            parts.append(f"{_below_thousand(n)} {name}")
    if rest:
        parts.append(_below_thousand(rest))
    text = ", ".join(parts) + " Rupees" if parts else ""
    if paise:
        text = (text + " And " if text else "") + f"{_below_thousand(paise)} Paise"
    return text + " Only"
