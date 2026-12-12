"""Manual HSN code on the product, and the brand -> manufacturer rule (create and edit)."""
import uuid

from tests.conftest import osql
from tests.test_admin_features import H, body, category  # noqa: F401


def _cat():
    s = uuid.uuid4().hex[:6]
    return str(osql("insert into categories (name) values (:n) returning id", n=f"Cat {s}")[0][0])


def _brand(world, *, maker=True, cat=True):
    """-> (manufacturer_id, category_id, brand_id); a missing mapping is None."""
    s = uuid.uuid4().hex[:6]
    m = osql("insert into manufacturers (name) values (:n) returning id", n=f"Maker {s}")[0][0] if maker else None
    c = _cat() if cat else None
    b = osql("insert into brands (name, manufacturer_id, category_id) values (:n, :m, :c) returning id", n=f"Brand {s}", m=m, c=c)[0][0]
    return (str(m) if m else None), c, str(b)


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


# ---- brand -> category + manufacturer ------------------------------------------------------------------------------------------------------------
def test_create_suggests_the_brands_category_but_keeps_the_category_it_is_given_and_ignores_a_sent_manufacturer(client, world):
    m1, c1, b1 = _brand(world)
    m2, c2, _ = _brand(world)
    p = _make(client, world, brandId=b1, categoryId=c2, manufacturerId=m2)
    assert (p["categoryId"], p["manufacturerId"]) == (c2, m1)   # the product's own category; the manufacturer still follows the brand
    q = _make(client, world, brandId=b1)
    assert (q["categoryId"], q["manufacturerId"]) == (c1, m1)   # none chosen: the brand's default category
    a = H(client, world, "admin")
    r = client.post("/api/v1/products", headers=a, json=body(world, brandId=b1, categoryId=str(uuid.uuid4())))
    assert r.status_code == 400 and r.json()["code"] == "REFERENCE_NOT_FOUND"
    dead = str(osql("insert into categories (name, active) values (:n, false) returning id", n="Dead " + uuid.uuid4().hex[:6])[0][0])
    r = client.post("/api/v1/products", headers=a, json=body(world, brandId=b1, categoryId=dead))
    assert r.status_code == 400 and r.json()["code"] == "CATEGORY_INACTIVE"
    _, _, no_default = _brand(world, cat=False)
    ok = client.post("/api/v1/products", headers=a, json=body(world, brandId=no_default, categoryId=c2))
    assert ok.status_code == 201 and ok.json()["categoryId"] == c2   # a brand without a default category is fine when the category is chosen


def test_a_brand_without_a_category_or_manufacturer_is_refused_with_guidance(client, world):
    a = H(client, world, "admin")
    for kw, word in (({"cat": False}, "Category"), ({"maker": False}, "Manufacturer")):
        _, _, b = _brand(world, **kw)
        r = client.post("/api/v1/products", headers=a, json=body(world, brandId=b))
        assert r.status_code == 400 and r.json()["code"] == "BRAND_MAPPING_INCOMPLETE", r.text
        assert word in r.text and "Masters > Brands" in r.text
    r = client.post("/api/v1/products", headers=a, json={k: v for k, v in body(world).items() if k != "brandId"})
    assert r.status_code == 400 and r.json()["code"] == "BRAND_REQUIRED"


def test_edit_changes_the_category_on_its_own_and_a_new_brand_brings_only_its_manufacturer(client, world):
    a = H(client, world, "admin")
    m1, c1, b1 = _brand(world)
    m2, c2, b2 = _brand(world)
    p = _make(client, world, brandId=b1)
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": b2})
    assert r.status_code == 200 and (r.json()["categoryId"], r.json()["manufacturerId"]) == (c1, m2)   # the category is not reassigned silently
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": c2})
    assert r.status_code == 200 and (r.json()["categoryId"], r.json()["manufacturerId"]) == (c2, m2)   # only the category changed
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"name": "Renamed", "manufacturerId": m1})
    assert r.status_code == 200 and (r.json()["categoryId"], r.json()["manufacturerId"]) == (c2, m2)   # unrelated edits keep the category; a sent manufacturer does not stick
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": c2})
    assert r.status_code == 200 and r.json()["categoryId"] == c2   # the same category again is not a change
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": str(uuid.uuid4())}).json()["code"] == "REFERENCE_NOT_FOUND"
    dead = str(osql("insert into categories (name, active) values (:n, false) returning id", n="Dead " + uuid.uuid4().hex[:6])[0][0])
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": dead})
    assert r.status_code == 400 and r.json()["code"] == "CATEGORY_INACTIVE"
    assert str(osql("select category_id from products where id = :p", p=p["id"])[0][0]) == c2
    _, _, no_maker = _brand(world, maker=False)
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": no_maker})
    assert r.status_code == 400 and r.json()["code"] == "BRAND_MAPPING_INCOMPLETE"
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"clearBrand": True}).status_code == 400


def test_changing_a_brands_mapping_moves_only_the_manufacturer_of_its_products_never_their_category(client, world):
    a = H(client, world, "admin")
    m1, c1, b1 = _brand(world)
    p = _make(client, world, brandId=b1, approveNow=True)
    before = osql("select name, barcode, image_file_id, status from products where id = :p", p=p["id"])[0]
    price = osql("select count(*), max(full_case_price) from product_prices where product_id = :p", p=p["id"])[0]
    m2 = osql("insert into manufacturers (name) values (:n) returning id", n="M" + uuid.uuid4().hex[:6])[0][0]
    c2 = _cat()
    brand = next(x for x in client.get("/api/v1/masters/brands", headers=a).json() if x["id"] == b1)
    assert brand["categoryId"] == c1 and brand["manufacturerId"] == m1
    r = client.put(f"/api/v1/masters/brands/{b1}", headers=a, json={"name": brand["name"], "manufacturerId": str(m2), "categoryId": c2, "active": True})
    assert r.status_code == 200 and r.json()["categoryId"] == c2   # the brand's default category changed
    assert [str(x) for x in osql("select category_id, manufacturer_id from products where id = :p", p=p["id"])[0]] == [c1, str(m2)]   # its product keeps its category; the manufacturer is carried
    assert osql("select name, barcode, image_file_id, status from products where id = :p", p=p["id"])[0] == before
    assert osql("select count(*), max(full_case_price) from product_prices where product_id = :p", p=p["id"])[0] == price
    assert _make(client, world, brandId=b1)["categoryId"] == c2   # a NEW product is suggested the brand's new default


def test_a_new_brand_can_be_given_its_category_and_manufacturer(client, world):
    a = H(client, world, "admin")
    m, c, _ = _brand(world)
    r = client.post("/api/v1/masters/brands", headers=a, json={"name": "NB " + uuid.uuid4().hex[:6], "manufacturerId": m, "categoryId": c})
    assert r.status_code == 201 and (r.json()["categoryId"], r.json()["manufacturerId"]) == (c, m)
    r = client.post("/api/v1/masters/brands", headers=a, json={"name": "NB2 " + uuid.uuid4().hex[:6], "categoryId": str(uuid.uuid4())})
    assert r.status_code == 400


def test_the_database_keeps_the_manufacturer_with_the_brand_but_lets_a_product_hold_its_own_category(world):
    m1, c1, b1 = _brand(world)
    m2, c2, _ = _brand(world)
    osql("update products set brand_id = :b, category_id = :c, manufacturer_id = :m where id = :p", b=b1, c=c2, m=m2, p=world.product)
    assert [str(x) for x in osql("select category_id, manufacturer_id from products where id = :p", p=world.product)[0]] == [c2, m1]   # own category kept; manufacturer follows the brand
    osql("update products set category_id = :c where id = :p", c=c1, p=world.product)
    assert str(osql("select category_id from products where id = :p", p=world.product)[0][0]) == c1
    code = "DB" + uuid.uuid4().hex[:8].upper()
    got = osql("insert into products (product_code, name, brand_id, created_by) values (:c, :n, :b, :u) returning category_id, manufacturer_id", c=code, n="Default " + code, b=b1, u=world.admin)[0]
    assert [str(x) for x in got] == [c1, m1]   # inserted without a category: the brand's default


def test_migration_repairs_inconsistent_products_and_seeds_brand_categories(world):
    m1, c1, b1 = _brand(world, cat=False)
    c2 = _cat()
    osql("alter table products disable trigger trg_brand_classification")
    try:
        ids = [str(osql("select id from products where id = :p", p=world.product)[0][0])]
        osql("update products set brand_id = :b, category_id = :c where id = :p", b=b1, c=c2, p=ids[0])
    finally:
        osql("alter table products enable trigger trg_brand_classification")
    osql(open("alembic/proposed/0034_brand_controls_classification.up.sql", encoding="utf-8").read())   # idempotent: runs again over existing data
    assert str(osql("select category_id from brands where id = :b", b=b1)[0][0]) == c2             # seeded from its products
    assert str(osql("select manufacturer_id from products where id = :p", p=ids[0])[0][0]) == m1   # manufacturer repaired from the brand
    osql(open("alembic/proposed/0060_product_level_category.up.sql", encoding="utf-8").read())   # 0034 restores the old trigger bodies: put 0060 back for the tests that follow
