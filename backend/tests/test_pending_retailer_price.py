"""A retailer price that stays empty ("Pending retailer price") until an administrator enters it."""
import pytest
from sqlalchemy.exc import DBAPIError

from tests.test_admin_features import H, body, category  # noqa: F401
from tests.conftest import osql


def _new_pending(client, world, **kw):
    """A product created without a retailer price (what the catalogue import produces): PENDING product, PENDING price."""
    a = H(client, world, "admin")
    r = client.post("/api/v1/products", headers=a, json=body(world, retailerCasePrice=None, **kw))
    assert r.status_code == 201, r.text
    return r.json()


def test_pending_retailer_price_stays_empty_until_entered(client, world):
    p = _new_pending(client, world)
    assert p["status"] == "PENDING" and p["retailerCasePrice"] is None
    assert "distributorCasePrice" not in p
    assert p["pieceMrp"] == "40.00" and p["caseMrp"] == "400.00"  # staff see the pending MRP figures
    assert p["pendingPrice"]["retailerCasePrice"] is None
    row = osql("select full_case_price, piece_price from product_prices where product_id = :p", p=p["id"])[0]
    assert row[0] is None and row[1] is None  # the retailer price is never derived


def test_price_cannot_be_approved_without_a_retailer_price(client, world):
    p = _new_pending(client, world)
    a = H(client, world, "admin")
    r = client.post(f"/api/v1/prices/{p['pendingPrice']['id']}/approve", headers=a)
    assert r.status_code == 400 and r.json()["code"] == "RETAILER_PRICE_REQUIRED"
    r = client.post("/api/v1/products", headers=a, json=body(world, retailerCasePrice=None, approveNow=True))
    assert r.status_code == 400 and r.json()["code"] == "RETAILER_PRICE_REQUIRED"
    with pytest.raises(DBAPIError):  # and the database refuses it even if the application is bypassed
        osql("update product_prices set approval_status = 'APPROVED', approved_by = :u, approved_at = now() where id = :i", u=world.admin, i=p["pendingPrice"]["id"])


def test_admin_sets_retailer_price_within_case_mrp_then_approves(client, world):
    p = _new_pending(client, world)
    a, office = H(client, world, "admin"), H(client, world, "office")
    pid = p["pendingPrice"]["id"]
    assert client.put(f"/api/v1/prices/{pid}/retailer-price", headers=office, json={"retailerCasePrice": "350"}).status_code == 403  # administrator only
    r = client.put(f"/api/v1/prices/{pid}/retailer-price", headers=a, json={"retailerCasePrice": "400.01"})
    assert r.status_code == 400 and r.json()["code"] == "PRICE_ABOVE_MRP"
    assert client.put(f"/api/v1/prices/{pid}/retailer-price", headers=a, json={"retailerCasePrice": "350.123"}).status_code == 422
    r = client.put(f"/api/v1/prices/{pid}/retailer-price", headers=a, json={"retailerCasePrice": "350"})
    assert r.status_code == 200 and r.json()[0]["retailerCasePrice"] == "350.00"
    assert str(osql("select piece_price from product_prices where id = :i", i=pid)[0][0]) == "35.0000"
    assert client.post(f"/api/v1/prices/{pid}/approve", headers=a).status_code == 204
    assert client.post(f"/api/v1/products/{p['id']}/approve", headers=a).status_code == 200
    assert client.put(f"/api/v1/prices/{pid}/retailer-price", headers=a, json={"retailerCasePrice": "360"}).status_code == 409  # history is never edited


def test_approvals_queue_shows_the_pending_retailer_price(client, world):
    p = _new_pending(client, world)
    a = H(client, world, "admin")
    q = client.get("/api/v1/approvals", headers=a)
    assert q.status_code == 200, q.text
    mine = [x for x in q.json()["prices"] if x["productId"] == p["id"]]
    assert mine and mine[0]["retailerCasePrice"] is None and "distributorCasePrice" not in mine[0] and mine[0]["caseMrp"] == "400.00"
    assert client.get("/api/v1/approvals", headers=H(client, world, "cust_user1")).status_code == 403


def test_single_piece_case_is_supported(client, world):
    a = H(client, world, "admin")
    r = client.post("/api/v1/products", headers=a, json=body(world, piecesPerCase=1, pieceMrp="80", retailerCasePrice=None))
    assert r.status_code == 201, r.text
    p = r.json()
    assert (p["piecesPerCase"], p["pieceMrp"], p["caseMrp"]) == (1, "80.00", "80.00")
    assert p["packaging"] == {"piecesPerCase": 1, "halfCasePieces": None, "quarterCasePieces": None}


def test_rollback_is_blocked_while_prices_without_retailer_exist(client, world):
    _new_pending(client, world)
    from tests.conftest import _owner
    sql = open("alembic/sql/0010_distributor_price.down.sql", encoding="utf-8").read()
    raw = _owner.raw_connection()
    try:
        with pytest.raises(Exception, match="rollback blocked"):
            raw.cursor().execute(sql)
    finally:
        raw.rollback()
        raw.close()
