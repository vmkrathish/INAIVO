"""Manual HSN code on the product, and the brand -> manufacturer rule (create and edit)."""
import uuid

from tests.conftest import osql
from tests.test_admin_features import H, body, category  # noqa: F401


def _maker_and_brand(world, with_maker=True):
    s = uuid.uuid4().hex[:6]
    m = osql("insert into manufacturers (name) values (:n) returning id", n=f"Maker {s}")[0][0] if with_maker else None
    b = osql("insert into brands (name, manufacturer_id) values (:n, :m) returning id", n=f"Brand {s}", m=m)[0][0]
    return str(m) if m else None, str(b)


def _make(client, world, **kw):
    r = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, **kw))
    assert r.status_code == 201, r.text
    return r.json()


# ---- HSN -------------------------------------------------------------------------------------------------------------------------------------------
def test_hsn_is_optional_validated_stored_and_shown(client, world):
    assert _make(client, world)["hsnCode"] is None
    assert _make(client, world, hsnCode="  ")["hsnCode"] is None
    for ok in ("2202", "220299", "22029990"):
        p = _make(client, world, hsnCode=ok)
        assert p["hsnCode"] == ok
        assert osql("select hsn_code from products where id = :p", p=p["id"])[0][0] == ok
    a = H(client, world, "admin")
    for bad in ("22", "220", "22029", "2202999", "220299901", "22A2", "22.02", "HSN-2202"):
        r = client.post("/api/v1/products", headers=a, json=body(world, hsnCode=bad))
        assert r.status_code == 422, (bad, r.status_code)
        assert "HSN" in r.text


def test_hsn_can_be_edited_cleared_and_survives_other_edits(client, world):
    p = _make(client, world, hsnCode="2202")
    a = H(client, world, "admin")
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"name": "Renamed " + p["name"]})
    assert r.status_code == 200 and r.json()["hsnCode"] == "2202"                      # an unrelated edit keeps it
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"hsnCode": "220299"})
    assert r.status_code == 200 and r.json()["hsnCode"] == "220299"
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"hsnCode": "12"}).status_code == 422
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"clearHsn": True})
    assert r.status_code == 200 and r.json()["hsnCode"] is None


def test_the_database_refuses_a_malformed_hsn_even_if_the_application_is_bypassed(world):
    import pytest
    from sqlalchemy.exc import DBAPIError
    with pytest.raises(DBAPIError):
        osql("update products set hsn_code = 'ABC' where id = :p", p=world.product)
    osql("update products set hsn_code = '220299' where id = :p", p=world.product)       # a code with no tax rule is accepted now (no foreign key)
    osql("update products set hsn_code = null where id = :p", p=world.product)


def test_hsn_snapshot_reaches_an_invoice_line_source(client, world):
    p = _make(client, world, hsnCode="2202", approveNow=True)
    assert osql("select hsn_code from products where id = :p", p=p["id"])[0][0] == "2202"
    rows = client.get("/api/v1/products", headers=H(client, world, "office"), params={"search": p["productCode"]}).json()
    assert [x["hsnCode"] for x in rows if x["id"] == p["id"]] == ["2202"]


def test_a_salesman_does_not_receive_the_hsn(client, world):
    p = _make(client, world, hsnCode="2202", approveNow=True)
    s = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "salesman")).json()
    assert "hsnCode" not in s


# ---- brand -> manufacturer -----------------------------------------------------------------------------------------------------------------------
def test_create_takes_the_brands_manufacturer_unless_one_is_chosen(client, world):
    m1, b1 = _maker_and_brand(world)
    m2, _ = _maker_and_brand(world)
    assert _make(client, world, brandId=b1)["manufacturerId"] == m1
    assert _make(client, world, brandId=b1, manufacturerId=m2)["manufacturerId"] == m2   # an intentional manual choice is kept
    assert _make(client, world)["manufacturerId"] is None
    _, nb = _maker_and_brand(world, with_maker=False)
    assert _make(client, world, brandId=nb)["manufacturerId"] is None                  # a brand without a manufacturer leaves it empty


def test_edit_moves_the_manufacturer_with_the_brand_unless_it_was_set_by_hand(client, world):
    a = H(client, world, "admin")
    m1, b1 = _maker_and_brand(world)
    m2, b2 = _maker_and_brand(world)
    manual, _ = _maker_and_brand(world)
    p = _make(client, world, brandId=b1)
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": b2})
    assert r.status_code == 200 and r.json()["manufacturerId"] == m2                    # it followed the brand
    q = _make(client, world, brandId=b1, manufacturerId=manual)
    r = client.patch(f"/api/v1/products/{q['id']}", headers=a, json={"brandId": b2})
    assert r.json()["manufacturerId"] == manual                                           # a hand-picked manufacturer is never overwritten
    n = _make(client, world)
    r = client.patch(f"/api/v1/products/{n['id']}", headers=a, json={"brandId": b1})
    assert r.json()["manufacturerId"] == m1                                              # an empty manufacturer is filled from the brand
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": b1, "manufacturerId": manual})
    assert r.json()["manufacturerId"] == manual                                           # an explicit choice in the same request wins


def test_production_backfill_fills_only_empty_manufacturers(world):
    m1, b1 = _maker_and_brand(world)
    m2, _ = _maker_and_brand(world)
    keep = osql("select id from products where id = :p", p=world.product)[0][0]
    osql("update products set brand_id = :b, manufacturer_id = :m where id = :p", b=b1, m=m2, p=keep)
    sql = open("alembic/proposed/0031_backfill_product_manufacturer.up.sql", encoding="utf-8").read()
    osql(sql)
    assert str(osql("select manufacturer_id from products where id = :p", p=keep)[0][0]) == m2   # already set: untouched
    osql("update products set manufacturer_id = null where id = :p", p=keep)
    osql(sql)
    assert str(osql("select manufacturer_id from products where id = :p", p=keep)[0][0]) == m1   # empty: taken from the brand
