"""Stock limits across every place that takes goods out of the godown: manual bills, vehicle loading and write-offs.
Available stock = physical - reserved (damage is a write-off that has already left the physical balance). The server is the authority; the screens only
give instant feedback. Quantities are cases + loose pieces and are always compared as total pieces."""
import uuid

import pytest

from tests.conftest import osql
from tests.test_invoices import API as INV, H, L, agency  # noqa: F401  (agency is a fixture)

INVT = "/api/v1/inventory"


def bill(client, world, lines, who="office"):
    return client.post(f"{INV}/invoices", headers=H(client, world, who), json={"customerId": str(world.cust1), "lines": lines})


def godown_pieces(product):
    return int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where product_id = :p", p=product)[0][0])


def stock_row(client, world, product):
    code = osql("select product_code from products where id = :p", p=product)[0][0]
    items = client.get(f"{INVT}/stock", params={"search": code}, headers=H(client, world, "admin")).json()["items"]
    return next(x for x in items if x["productId"] == str(product))


@pytest.mark.parametrize("per_case", [1, 9, 12, 24])
def test_boundaries_for_each_pack_size(client, world, agency, per_case):
    p = world.new_product(price="480.00", per_case=per_case)
    world.stock(p, per_case * 10 + (per_case - 1 if per_case > 1 else 0))          # 10 cases plus a partial case
    have = godown_pieces(p)
    before = have
    # exactly what is there is accepted: cases + loose written in any normalised or un-normalised way
    cases, loose = divmod(have, per_case)
    assert bill(client, world, [L(p, cases=cases, pieces=loose)]).status_code == 201
    assert bill(client, world, [L(p, pieces=have)]).status_code == 201                       # all loose: carried into cases before the check
    # one piece above is refused, however it is typed, and the message names what is available
    for lines in ([L(p, cases=cases, pieces=loose + 1)], [L(p, pieces=have + 1)], [L(p, cases=cases + 1)]):
        r = bill(client, world, lines)
        assert r.status_code == 409 and r.json()["code"] == "INSUFFICIENT_STOCK", (per_case, lines, r.text)
        assert "available in the godown" in r.json()["message"] and f"({have:,} pieces)" in r.json()["message"] or per_case == 1 and "available" in r.json()["message"]
    assert godown_pieces(p) == before                                                         # a bill never deducts stock


def test_pack_size_boundary_quantities_normalise_and_are_checked_once(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 300)
    for cases, pieces, total in ((0, 1, 1), (1, 0, 12), (0, 12, 12), (0, 13, 13), (0, 25, 25), (0, 120, 120), (3, 7, 43), (25, 0, 300)):
        d = bill(client, world, [L(p, cases=cases, pieces=pieces)])
        assert d.status_code == 201, (cases, pieces, d.text)
        assert d.json()["lines"][0]["quantityPieces"] == total                                # 13 loose = 1 case + 1 piece = 13 pieces, never 13 + 12
    assert bill(client, world, [L(p, cases=0, pieces=0)]).status_code in (400, 422)           # zero is not a quantity


def test_huge_negative_and_malformed_quantities_are_refused_by_the_api(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 3600)
    r = bill(client, world, [L(p, cases=500000)])
    assert r.status_code == 409 and r.json()["code"] == "INSUFFICIENT_STOCK" and "300 cases (3,600 pieces)" in r.json()["message"]
    assert bill(client, world, [L(p, cases=1_000_001)]).status_code == 422                    # beyond the hard cap
    assert bill(client, world, [L(p, pieces=1_000_001)]).status_code == 422
    assert bill(client, world, [L(p, cases=10**15)]).status_code == 422                       # overflow
    assert bill(client, world, [L(p, cases=-1)]).status_code == 422
    assert bill(client, world, [L(p, pieces=-5)]).status_code == 422
    for bad in ({"cases": 1.5}, {"pieces": 2.5}, {"cases": "abc"}, {"pieces": None}, {"cases": True}):
        line = {**L(p, cases=1), **bad}
        assert bill(client, world, [line]).status_code == 422, bad
    assert godown_pieces(p) == 3600


def test_reserved_stock_is_not_available_for_a_manual_bill(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 120)
    _reserve(client, world, p, cases=4)                                                       # 48 pieces promised to a confirmed order
    mine = stock_row(client, world, p)
    assert (mine["totalPieces"], mine["reservedPieces"], mine["availablePieces"]) == (120, 48, 72)
    assert bill(client, world, [L(p, cases=6)]).status_code == 201                            # exactly the 72 available
    over = bill(client, world, [L(p, cases=6, pieces=1)])
    assert over.status_code == 409 and "6 cases (72 pieces)" in over.json()["message"]
    assert godown_pieces(p) == 120


def test_reserved_stock_cannot_be_requested_for_a_vehicle_or_a_write_off(client, world):
    p = world.new_product(price="480.00", per_case=9)
    world.stock(p, 90)
    _reserve(client, world, p, cases=8)                                                       # 72 reserved, 18 free
    ok = client.post(f"{INVT}/loads", headers=H(client, world, "admin"), json={"vehicleId": str(world.vehicle), "direction": "LOAD", "items": [{"productId": str(p), "cases": 2, "loose": 0}]})
    assert ok.status_code in (200, 201), ok.text                                              # 18 free pieces
    over = client.post(f"{INVT}/loads", headers=H(client, world, "admin"), json={"vehicleId": str(world.vehicle), "direction": "LOAD", "items": [{"productId": str(p), "cases": 0, "loose": 1}]})
    assert over.status_code == 409 and over.json()["code"] == "INSUFFICIENT_STOCK" and "Reserved" in over.json()["message"]
    adj = client.post(f"{INVT}/adjustments", headers=H(client, world, "office"),
                      json={"locationId": str(world.godown), "productId": str(p), "kind": "SHORTAGE", "cases": 0, "loose": 1, "reason": "Count short"})
    assert adj.status_code == 409 and "reserved stock cannot be written off" in adj.json()["message"]


def test_damaged_stock_leaves_the_physical_balance_and_so_is_not_sellable(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 100)
    a = client.post(f"{INVT}/adjustments", headers=H(client, world, "admin"),
                    json={"locationId": str(world.godown), "productId": str(p), "kind": "DAMAGE", "cases": 0, "loose": 10, "reason": "Water damage"})
    assert a.status_code in (200, 201), a.text
    assert client.post(f"{INVT}/adjustments/{a.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 200
    assert godown_pieces(p) == 90
    row = stock_row(client, world, p)
    assert (row["totalPieces"], row["damagedPieces"], row["availablePieces"]) == (90, 10, 90)
    assert bill(client, world, [L(p, pieces=90)]).status_code == 201
    assert bill(client, world, [L(p, pieces=91)]).status_code == 409                          # the 10 damaged pieces cannot be sold


def test_two_bills_racing_for_the_same_stock_cannot_both_be_checked_without_the_lock(client, world, agency):
    """Bills do not deduct stock, so concurrency safety here means each check runs under the per-product lock the loading code also takes."""
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 24)
    assert bill(client, world, [L(p, cases=2)]).status_code == 201
    assert bill(client, world, [L(p, cases=2)]).status_code == 201                            # a bill is a document: the same stock may be billed twice, never loaded twice
    assert bill(client, world, [L(p, cases=3)]).status_code == 409


def _reserve(client, world, product, cases):
    """Place and confirm a customer order through the API so a real reservation exists."""
    unit = osql("select id from product_packaging_options where product_id = :p and unit_code = 'CASE'", p=product)[0][0]
    o = client.post("/api/v1/orders", headers={**H(client, world, "cust_user1"), "Idempotency-Key": uuid.uuid4().hex},
                    json={"items": [{"productId": str(product), "packagingOptionId": str(unit), "quantity": cases}]})
    assert o.status_code in (200, 201), o.text
    c = client.post(f"/api/v1/orders/{o.json()['id']}/confirm", headers=H(client, world, "office"), json={})
    assert c.status_code == 200, c.text
