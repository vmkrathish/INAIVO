"""Shared quantity conversion, vehicle load stock validation, godown low-stock threshold in cases + pieces, shop validation. Test database only."""
import threading

import pytest

from app.core import quantity as q
from tests.conftest import osql
from tests.test_customer_features import place
from tests.test_inventory import bal, H
from tests.test_phase2 import INV, API, confirm, stock_godown, stock_row


# ---- the pure conversion (same cases the React and Flutter copies are tested with) ----------------------------------------------------------------------------------
@pytest.mark.parametrize("cases,loose,per,expect", [
    (1, 456, 24, (20, 0, 480)),      # Bisleri 250ml
    (2, 6, 12, (2, 6, 30)),          # Bisleri 1L
    (2, 5, 1, (7, 0, 7)),            # Bisleri 10L: every piece is a case
    (2, 6, 40, (2, 6, 86)),          # 40 per case
    (0, 0, 24, (0, 0, 0)),
    (0, 25, 24, (1, 1, 25)),
    (3, 0, None, None),              # a case without a case size is refused
    (0, 7, None, (0, 7, 7)),         # no case size: loose only
])
def test_normalize(cases, loose, per, expect):
    if expect is None:
        with pytest.raises(q.QuantityError):
            q.normalize(cases, loose, per)
    else:
        n = q.normalize(cases, loose, per)
        assert (n.cases, n.loose, n.total) == expect


@pytest.mark.parametrize("cases,loose", [(-1, 0), (0, -5), (1.5, 0), ("2", 0), (True, 0), (10**9, 10**9)])
def test_invalid_quantities_are_rejected(cases, loose):
    with pytest.raises(q.QuantityError):
        q.normalize(cases, loose, 24)


def test_available_check_and_threshold():
    q.check_available(168, 168)
    with pytest.raises(q.QuantityError) as e:
        q.check_available(169, 168)
    assert e.value.code == "INSUFFICIENT_STOCK"
    with pytest.raises(q.QuantityError):
        q.check_available(0, 10)
    with pytest.raises(q.QuantityError):
        q.check_available(1, -5)            # negative stock never counts as available
    assert q.threshold_pieces(2, 4, 12) == 28 and q.threshold_pieces(0, 0, 12) == 0


# ---- vehicle loading / unloading -----------------------------------------------------------------------------------------------------------------------------------
def _stock(client, world, product, pieces):
    r = client.post(f"{INV}/inwards", headers=H(client, world, "office"), json={"items": [{"productId": str(product), "cases": 0, "loose": pieces, "unitCost": 5}]})
    assert r.status_code == 201, r.text
    assert client.post(f"{INV}/inwards/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 200


def _load(client, world, who, product, cases, loose, direction="LOAD"):
    return client.post(f"{INV}/loads", headers=H(client, world, who), json={"vehicleId": str(world.vehicle), "direction": direction, "items": [{"productId": str(product), "cases": cases, "loose": loose}]})


def test_load_normalises_validates_and_never_overdraws(client, world):
    p = world.new_product(per_case=24)
    _stock(client, world, p, 168)                                         # 7 cases of 24
    assert _load(client, world, "admin", p, 8, 0).status_code == 409      # 8 cases
    over = _load(client, world, "admin", p, 7, 1)                         # 7 cases + 1 piece
    assert over.status_code == 409 and over.json()["code"] == "INSUFFICIENT_STOCK" and "168" in over.json()["message"] and "169" in over.json()["message"]
    assert bal(world.godown, p) == 168
    for cases, loose in ((-1, 0), (0, -1), (0, 0)):
        assert _load(client, world, "admin", p, cases, loose).status_code == 422
    ok = _load(client, world, "admin", p, 1, 456 - 24 * 0)                # 1 case + 456 loose = 480 pieces: more than the godown holds
    assert ok.status_code == 409
    ok = _load(client, world, "admin", p, 1, 48)                          # 1 case + 48 loose = 72 pieces: fine, stored as 72 pieces
    assert ok.status_code == 201 and ok.json()["items"][0]["totalPieces"] == 72 and ok.json()["items"][0]["cases"] == 3 and ok.json()["items"][0]["loosePieces"] == 0
    assert bal(world.godown, p) == 96 and bal(world.vloc, p) == 72
    back = _load(client, world, "admin", p, 4, 0, direction="UNLOAD")     # the vehicle holds only 72
    assert back.status_code == 409
    assert _load(client, world, "admin", p, 3, 0, direction="UNLOAD").status_code == 201 and bal(world.godown, p) == 168


def test_one_piece_per_case_product_treats_a_loose_piece_as_a_case(client, world):
    p = world.new_product(per_case=1)
    _stock(client, world, p, 10)
    r = _load(client, world, "admin", p, 2, 5)
    assert r.status_code == 201 and r.json()["items"][0]["totalPieces"] == 7 and r.json()["items"][0]["cases"] == 7 and r.json()["items"][0]["loosePieces"] == 0


def test_concurrent_load_requests_cannot_overdraw_stock(client, world):
    p = world.new_product(per_case=24)
    _stock(client, world, p, 168)
    codes = [None, None, None]
    barrier = threading.Barrier(3)

    def go(i):
        barrier.wait()
        codes[i] = _load(client, world, "office", p, 4, 0).status_code     # three requests of 96 pieces for 168 available: at most one may be accepted

    ts = [threading.Thread(target=go, args=(i,)) for i in range(3)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert sorted(codes) == [201, 409, 409], codes
    pending = osql("select coalesce(sum(i.quantity_pieces), 0) from vehicle_load_items i join vehicle_loads l on l.id = i.vehicle_load_id where l.status = 'PENDING' and i.product_id = :p", p=p)[0][0]
    assert int(pending) == 96 and bal(world.godown, p) == 168


# ---- godown low-stock threshold ------------------------------------------------------------------------------------------------------------------------------------
@pytest.mark.parametrize("per_case,cases,loose,expected", [(12, 2, 4, 28), (1, 3, 2, 5), (24, 0, 10, 10), (40, 1, 0, 40)])
def test_low_stock_threshold_in_cases_and_pieces(client, world, per_case, cases, loose, expected):
    p = world.new_product(per_case=per_case)
    adm = H(client, world, "admin")
    assert client.put(f"{INV}/products/{p}/low-stock", headers=adm, json={"cases": cases, "loose": loose}).status_code == 204
    assert osql("select low_stock_pieces from products where id = :i", i=p)[0][0] == expected


def test_low_stock_alert_uses_the_effective_threshold_and_stock_figures_are_distinct(client, world):
    p = world.new_product(per_case=12)
    _stock(client, world, p, 100)
    adm = H(client, world, "admin")
    assert client.put(f"{INV}/products/{p}/low-stock", headers=adm, json={"cases": 2, "loose": 4}).status_code == 204   # 28
    code = osql("select product_code from products where id = :i", i=p)[0][0]   # every test product is named "Sample product", so searching by name finds a different page as the test database fills up
    def row():
        page = client.get(f"{INV}/stock", params={"limit": 500, "search": code}, headers=adm).json()["items"]
        return next(x for x in page if x["productId"] == str(p))
    assert row()["status"] == "IN_STOCK" and row()["lowStockAt"] == 28
    r = row()
    assert (r["totalPieces"], r["reservedPieces"], r["damagedPieces"], r["availablePieces"]) == (100, 0, 0, 100) and (r["cases"], r["loosePieces"]) == (8, 4)
    # take stock down to exactly the threshold: alert fires at "reaches or falls below"
    adj = client.post(f"{INV}/adjustments", headers=adm, json={"locationId": str(world.godown), "productId": str(p), "kind": "DAMAGE", "cases": 6, "loose": 0, "reason": "broken in godown"})
    assert adj.status_code == 201, adj.text
    assert client.post(f"{INV}/adjustments/{adj.json()['id']}/decision", headers=adm, json={"approve": True}).status_code == 200
    r = row()   # physical stock after the write-off is 28 (the 72 damaged pieces are reported separately, never counted as available)
    assert (r["totalPieces"], r["damagedPieces"], r["availablePieces"], r["status"]) == (28, 72, 28, "LOW")
    bad = client.put(f"{INV}/products/{p}/low-stock", headers=adm, json={"cases": -1, "loose": 0})
    assert bad.status_code == 422
    assert client.put(f"{INV}/products/{p}/low-stock", headers=adm, json={"cases": 1, "loose": 0}).status_code == 204 and osql("select low_stock_pieces from products where id = :i", i=p)[0][0] == 12
    assert client.put(f"{INV}/products/{p}/low-stock", headers=adm, json={}).status_code == 204 and osql("select low_stock_pieces from products where id = :i", i=p)[0][0] is None
    assert client.put(f"{INV}/products/{p}/low-stock", headers=H(client, world, "salesman"), json={"pieces": 3}).status_code == 403


# ---- customer shop: case + piece lines against orderable stock ---------------------------------------------------------------------------------------------------------
@pytest.mark.parametrize("per_case", [1, 12, 24, 40])
def test_shop_case_plus_piece_is_validated_against_stock_and_deducts_nothing(client, world, per_case):
    p = world.new_product(per_case=per_case)
    _stock(client, world, p, per_case * 2 + 3)                            # 2 cases + 3 pieces orderable
    before = bal(world.godown, p)
    ok = place(client, world, p, [("CASE", 2), ("PIECE", 3)] if per_case > 1 else [("CASE", 2), ("PIECE", 3)])
    assert ok.status_code == 201, ok.text
    assert ok.json()["items"] and sum(i["quantityPieces"] for i in ok.json()["items"]) == per_case * 2 + 3
    assert bal(world.godown, p) == before                                  # placing deducts nothing
    assert osql("select count(*) from stock_reservations where order_id = :o", o=ok.json()["id"])[0][0] == 0
    # one piece too many is refused by the server even if a screen let it through
    too = place(client, world, p, [("CASE", 2), ("PIECE", 4)], who="cust_user2")
    assert too.status_code == 409 and too.json()["code"] == "INSUFFICIENT_STOCK"


def test_customer_catalogue_gives_the_orderable_pieces_for_early_screen_feedback(client, world):
    p = world.new_product(per_case=12)
    _stock(client, world, p, 30)
    code = osql("select product_code from products where id = :i", i=p)[0][0]
    r = client.get(f"/api/v1/orders/catalogue?inStockOnly=false&search={code}", headers=H(client, world, "cust_user1"))
    assert r.status_code == 200, r.text
    row = next(x for x in r.json() if x["productId"] == str(p))
    assert row["orderablePieces"] == 30 and row["availability"] == "AVAILABLE"
    assert "onVehiclePieces" not in row or row["onVehiclePieces"] is None   # the customer never sees vehicle stock
