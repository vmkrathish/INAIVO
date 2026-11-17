"""Combined case + piece Qty notation (migration 0027): the parser / formatter, the amount formula in the database, draft round-trips, the printed PDF columns
and the invoice totals. The encoded Qty ('5.02') is a notation only: every amount here comes from whole cases and loose pieces."""
import itertools
from decimal import Decimal as D

import pytest

from app.domain.invoice_calc import QtyError, describe_product, format_qty, line_amount, parse_qty, piece_rate
from tests.test_invoices import L, agency, draft, drinks, fake, get, issue, pdf_text  # noqa: F401  (fixtures)
from tests.test_phase2 import API, H


# ---------------------------------------------------- the notation -----------------------------------------------------------------------------------------

@pytest.mark.parametrize("text, ppc, expected", [
    ("3", 12, (3, 0, 36)), ("0.03", 12, (0, 3, 3)), ("0.05", 24, (0, 5, 5)), ("5.02", 12, (5, 2, 62)), ("3.05", 9, (3, 5, 32)), ("10.11", 12, (10, 11, 131)),
    (".05", 12, (0, 5, 5)), ("7.", 12, (7, 0, 84)), (" 2.10 ", 12, (2, 10, 34)),
])
def test_the_digits_after_the_point_are_loose_pieces_not_a_fraction_of_a_case(text, ppc, expected):
    assert parse_qty(text, ppc) == expected


@pytest.mark.parametrize("text, ppc, fragment", [
    ("0.12", 12, "fewer than the pack size"), ("5.14", 12, "Enter 6.02"), ("1.09", 9, "fewer than the pack size"), ("0.01", 1, "whole cases"),
    ("0", 12, "greater than zero"), ("0.00", 12, "greater than zero"), ("", 12, "Enter a quantity"), ("-3", 12, "negative"), ("-0.03", 12, "negative"),
    ("1.2.3", 12, "cases.pieces"), ("abc", 12, "cases.pieces"), ("1e3", 12, "cases.pieces"), ("3,5", 12, "cases.pieces"), ("1.0000", 12, "cases.pieces"), (".", 12, "cases.pieces"),
])
def test_invalid_quantities_are_rejected_with_a_clear_message(text, ppc, fragment):
    with pytest.raises(QtyError, match=fragment):
        parse_qty(text, ppc)


def test_formatter_round_trips_every_split_and_never_uses_a_fraction():
    for ppc in (1, 6, 9, 12, 24, 40):
        for cases in (0, 1, 5, 10, 99):
            for loose in range(ppc):
                total = cases * ppc + loose
                if total == 0:
                    continue
                text = format_qty(total, ppc)
                assert parse_qty(text, ppc) == (cases, loose, total), (ppc, cases, loose, text)
    assert [format_qty(n, 12) for n in (36, 3, 62, 131)] == ["3", "0.03", "5.02", "10.11"]
    assert format_qty(32, 9) == "3.05"


def test_product_description_is_catalogue_name_plus_pieces_per_case():
    assert describe_product("Bisleri 1L", 12) == "Bisleri 1L 12qty"
    assert describe_product("Coca-Cola Original 2.25L", 9) == "Coca-Cola Original 2.25L 9qty"
    assert describe_product("Tilo Citrus Lemon 200ml", 24) == "Tilo Citrus Lemon 200ml 24qty"
    assert describe_product("Bisleri Club Soda 300ml", 24) == "Bisleri Club Soda 300ml 24qty"
    assert describe_product("Bisleri 1L 12qty", 12) == "Bisleri 1L 12qty"                      # never doubled
    assert describe_product("Bisleri 1L", 12, True) == "Bisleri 1L 12qty (Complementary)"


# ---------------------------------------------------- the amount ---------------------------------------------------------------------------------------------

def test_amount_is_cases_times_case_rate_plus_loose_times_piece_rate():
    assert line_amount(D("150"), 3 * 12, 12) == D("450.00")                                  # example A: 3 cases
    assert line_amount(D("810"), 3, 9) == D("270.00")                                        # example B: 0.03 at 90 a piece
    assert line_amount(D("150"), 5 * 12 + 2, 12) == D("775.00")                              # example C: 5.02 = 750 + 2 x 12.50
    assert piece_rate(D("150"), 12) == D("12.50") and piece_rate(D("100"), 24) == D("4.17")
    assert line_amount(D("150"), 10 * 12 + 11, 12) == D("1500.00") + D("137.50")             # 10.11
    assert line_amount(D("810"), 3 * 9 + 5, 9) == D("2430.00") + D("450.00")                 # 3.05 in a 9 pack
    assert line_amount(D("0"), 48, 24) == D("0.00")                                          # complementary
    # the encoded value is never multiplied: 5.02 x 150 would be 753.00
    assert line_amount(D("150"), 62, 12) != D("5.02") * D("150")
    with pytest.raises(ValueError):
        line_amount(D("150"), 0, 12)


def _price(product, mrp):
    from tests.conftest import osql as osql_update
    osql_update("update product_prices set piece_mrp = :m where product_id = :p", m=mrp, p=product)


def test_database_prices_each_line_from_cases_and_loose_pieces(client, world, agency, drinks):
    p12 = world.new_product(price="150.00", per_case=12)
    p9 = world.new_product(price="810.00", per_case=9)
    p9b = world.new_product(price="810.00", per_case=9)
    for pid in (p12, p9, p9b):
        world.stock(pid, 9000)
    _price(p12, "20.00")
    _price(p9, "100.00")
    d = draft(client, world, [L(p12, cases=3), L(p9, pieces=3), L(drinks["fanta"], cases=2, line_type="COMPLEMENTARY"), L(p9b, cases=3, pieces=5)])
    by = {(ln["productId"], ln["lineType"], ln["quantityPieces"]): ln for ln in d["lines"]}
    a = by[(str(p12), "ORDERED", 36)]
    assert a["lineTotal"] == "450.00" and a["ratePerCase"] == "150.00" and a["pieceRate"] == "12.50" and a["pieceMrp"] == "20.00"
    b = by[(str(p9), "ORDERED", 3)]
    assert b["lineTotal"] == "270.00" and b["pieceRate"] == "90.00" and b["pieceMrp"] == "100.00"
    comp = by[(str(drinks["fanta"]), "COMPLEMENTARY", 48)]
    assert comp["lineTotal"] == "0.00" and comp["pieceRate"] == "0.00"
    mixed = by[(str(p9b), "ORDERED", 32)]
    assert mixed["lineTotal"] == "2880.00"                                                  # 3 x 810 + 5 x 90
    # subtotal = sum of the lines; GST off here; payable = rounded total + outstanding
    assert d["subtotal"] == "3600.00" and d["grandTotal"] == "3600.00" and d["roundOff"] == "0.00" and d["amountPayable"] == "3600.00"


def test_mixed_quantity_5_02_costs_775_and_a_pack_overflow_normalises_in_the_api(client, world, agency):
    p = world.new_product(price="150.00", per_case=12)
    world.stock(p, 9000)
    d = draft(client, world, [L(p, cases=5, pieces=2)])
    ln = d["lines"][0]
    assert ln["quantityPieces"] == 62 and ln["lineTotal"] == "775.00" and ln["pieceRate"] == "12.50"
    # 5 cases + 14 loose at 12 a case is the same 74 pieces as 6.02 and is billed exactly like it
    over = draft(client, world, [L(p, cases=5, pieces=14)])
    assert over["lines"][0]["quantityPieces"] == 74 and over["lines"][0]["lineTotal"] == "925.00"


def test_pieces_less_than_a_piece_rate_rounding_stay_within_a_paisa_and_totals_add_up(client, world, agency):
    p = world.new_product(price="100.00", per_case=24)
    q = world.new_product(price="810.00", per_case=9)
    for pid in (p, q):
        world.stock(pid, 9000)
    d = draft(client, world, [L(p, cases=2, pieces=7), L(q, cases=1, pieces=4)])
    lines = [D(ln["lineTotal"]) for ln in d["lines"]]
    assert lines == [D("200.00") + 7 * D("4.17"), D("810.00") + 4 * D("90.00")]
    assert D(d["subtotal"]) == sum(lines) == D("1399.19")
    assert D(d["grandTotal"]) == D("1399.00") and D(d["roundOff"]) == D("-0.19") and D(d["amountPayable"]) == D(d["grandTotal"]) + D(d["balancePayable"])


def test_editing_a_draft_rebuilds_the_same_cases_and_pieces(client, world, agency):
    p = world.new_product(price="150.00", per_case=12)
    world.stock(p, 9000)
    d = draft(client, world, [L(p, cases=5, pieces=2)])
    got = get(client, world, d["id"]).json()["lines"][0]
    assert format_qty(got["quantityPieces"], got["piecesPerCase"]) == "5.02"
    saved = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"),
                       json={"lines": [L(p, cases=10, pieces=11)], "expectedUpdatedAt": d["updatedAt"]})
    assert saved.status_code == 200, saved.text
    ln = saved.json()["lines"][0]
    assert format_qty(ln["quantityPieces"], ln["piecesPerCase"]) == "10.11" and ln["lineTotal"] == "1637.50"
    for bad in ({"cases": 0, "pieces": 0}, {"cases": -1, "pieces": 0}, {"cases": 0, "pieces": -3}):
        r = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"lines": [{**L(p), **bad}]})
        assert r.status_code == 422, bad


def test_issued_invoice_keeps_its_figures_and_the_pdf_prints_the_seven_columns(client, world, agency, drinks, fake):
    p = world.new_product(price="150.00", per_case=12)
    world.stock(p, 9000)
    _price(p, "20.00")
    d = draft(client, world, [L(p, cases=5, pieces=2), L(drinks["coca"], pieces=3)])
    iss = issue(client, world, d["id"]).json()
    before = [(ln["quantityPieces"], ln["lineTotal"], ln["pieceRate"], ln["pieceMrp"]) for ln in get(client, world, iss["id"]).json()["lines"]]
    again = [(ln["quantityPieces"], ln["lineTotal"], ln["pieceRate"], ln["pieceMrp"]) for ln in get(client, world, iss["id"]).json()["lines"]]
    assert before == again and before[0] == (62, "775.00", "12.50", "20.00")
    text = pdf_text(client.get(f"{API}/invoices/{iss['id']}/pdf", headers=H(client, world, "office")).content)
    header = next(line for line in text.splitlines() if "Product Description" in line)
    cols = ["Sno.", "Product Description", "Qty", "Piece MRP", "Piece Rate", "Case Rate", "Amount"]
    assert [header.index(c) for c in cols] == sorted(header.index(c) for c in cols)           # exact left-to-right order
    assert "Product Type" not in text and "HSN" not in text
    row = next(line for line in text.splitlines() if "12qty" in line)
    assert row.split()[-5:] == ["5.02", "20.00", "12.50", "150.00", "775.00"]
    assert "24qty" in text and "0.03" in text and "Rs.775.00" not in row                       # the coca line: 3 loose pieces


# ---------------------------------------------------- the same vectors as React and Flutter ---------------------------------------------------------------

def _vectors():
    import json
    import pathlib
    return json.loads((pathlib.Path(__file__).resolve().parents[2] / "packages" / "contracts" / "qty-vectors.json").read_text(encoding="utf-8"))


def test_backend_agrees_with_the_shared_react_and_flutter_vectors():
    v = _vectors()
    for r in v["parse"]:
        assert parse_qty(r["text"], r["perCase"]) == (r["cases"], r["loose"], r["total"]), r
    for r in v["reject"]:
        with pytest.raises(QtyError, match=r["message"]):
            parse_qty(r["text"], r["perCase"])
    for r in v["format"]:
        assert format_qty(r["total"], r["perCase"]) == r["text"], r
    for r in v["amount"]:
        _, _, total = parse_qty(r["text"], r["perCase"])
        assert piece_rate(D(r["caseRate"]), r["perCase"]) == D(r["pieceRate"]) and line_amount(D(r["caseRate"]), total, r["perCase"]) == D(r["amount"]), r


def test_database_and_python_agree_on_every_shared_vector_and_the_loose_cap(client, world, agency):
    """The amount the database stores for each shared vector equals the Python / React / Flutter figure, including the cap that stops loose pieces costing more than a case."""
    for i, r in enumerate(_vectors()["amount"]):
        p = world.new_product(price=r["caseRate"], per_case=r["perCase"], half=r["perCase"] - 1, quarter=1)
        world.stock(p, 9000)
        _, _, total = parse_qty(r["text"], r["perCase"])
        cases, loose = divmod(total, r["perCase"])
        d = draft(client, world, [L(p, cases=cases, pieces=loose)])
        ln = d["lines"][0]
        assert ln["lineTotal"] == r["amount"] and ln["pieceRate"] == r["pieceRate"], r
        assert D(ln["lineTotal"]) == line_amount(D(r["caseRate"]), total, r["perCase"])


def test_totals_never_fall_as_pieces_are_added_and_loose_never_exceeds_a_case():
    for per, rate in itertools.product((3, 6, 9, 12, 24, 40), (D("0.60"), D("10.00"), D("150.00"), D("910.00"), D("999.99"))):
        last = D(0)
        for total in range(1, per * 3 + 1):
            amount = line_amount(rate, total, per)
            assert amount >= last, (per, rate, total)
            if total % per:
                assert amount - (total // per) * rate <= rate
            last = amount
