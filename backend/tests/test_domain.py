import json
from decimal import Decimal
from pathlib import Path

import pytest

from app.domain.packaging import (InsufficientStock, Packaging, PackagingError, format_inr, format_quantity, line_amount, line_amount_decimal, normalize,
                                  parse_rupees, piece_price, to_pieces, unit_options, validate_packaging)

V = json.loads((Path(__file__).resolve().parents[2] / "packages/domain/vectors.json").read_text(encoding="utf-8"))


def pk(d: dict) -> Packaging:
    return Packaging(d["piecesPerCase"], d.get("halfCasePieces"), d.get("quarterCasePieces"))


def test_shared_vectors_with_the_typescript_implementation():
    snake = {"cases": "cases", "halfCases": "half_cases", "quarterCases": "quarter_cases", "pieces": "pieces"}
    for c in V["normalize"]:
        assert normalize(pk(c["packaging"]), c["pieces"]) == (c["cases"], c["loose"])
    for c in V["toPieces"]:
        assert to_pieces(pk(c["packaging"]), **{snake[k]: n for k, n in c["entry"].items()}) == c["pieces"]
    for c in V["lineAmountPaise"]:
        assert line_amount(c["casePricePaise"], pk(c["packaging"]), c["pieces"]) == c["amountPaise"]
        assert line_amount_decimal(Decimal(c["casePricePaise"]) / 100, c["packaging"]["piecesPerCase"], c["pieces"]) == Decimal(c["amountPaise"]) / 100
    for c in V["formatINR"]:
        assert format_inr(c["paise"]) == c["text"]


def test_owner_examples_with_decimal_money():
    nine = Packaging(9, 5, 3)
    assert format_quantity(nine, 18) == "2 cases 0 pieces" and format_quantity(nine, 19) == "2 cases 1 piece" and to_pieces(nine, cases=18) == 162
    assert [line_amount_decimal(Decimal("300.00"), 9, n) for n in (9, 5, 3, 1)] == [Decimal("300.00"), Decimal("166.67"), Decimal("100.00"), Decimal("33.33")]
    assert [o["amount_paise"] for o in unit_options(nine, 30000)] == [30000, 16667, 10000, 3333]
    assert piece_price(Decimal("300.00"), 9) == Decimal("33.3333")


def test_a_line_is_computed_once_never_from_a_rounded_piece_price():
    assert line_amount_decimal(Decimal("300.00"), 9, 9) == Decimal("300.00")
    assert 9 * Decimal("33.33") == Decimal("299.97")
    assert isinstance(line_amount_decimal(Decimal("1.10"), 3, 1), Decimal)


def test_invalid_input_is_rejected():
    nine = Packaging(9, 5, 3)
    for bad in (lambda: to_pieces(nine, pieces=-1), lambda: to_pieces(nine, pieces=1.5), lambda: normalize(nine, 2.5), lambda: line_amount_decimal(Decimal("1"), 9, -1),
                lambda: validate_packaging(Packaging(0)), lambda: validate_packaging(Packaging(9, 9)), lambda: validate_packaging(Packaging(9, 3, 5)),
                lambda: to_pieces(Packaging(12), half_cases=1)):
        with pytest.raises(PackagingError):
            bad()
    with pytest.raises(PackagingError):
        parse_rupees("12.345")
    assert (InsufficientStock(5, 2).requested, InsufficientStock(5, 2).available) == (5, 2)
