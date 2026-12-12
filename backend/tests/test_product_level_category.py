"""A product keeps its own category: the brand's category is only the default suggested for a new product (migration 0060)."""
import uuid

from tests.conftest import osql
from tests.test_admin_features import H, body  # noqa: F401


def _cat(name=None, active=True):
    return str(osql("insert into categories (name, active) values (:n, :a) returning id", n=name or "Cat " + uuid.uuid4().hex[:6], a=active)[0][0])


def _brand_with(default_cat):
    s = uuid.uuid4().hex[:6]
    m = osql("insert into manufacturers (name) values (:n) returning id", n=f"Maker {s}")[0][0]
    return str(osql("insert into brands (name, manufacturer_id, category_id) values (:n, :m, :c) returning id", n=f"Brand {s}", m=m, c=default_cat)[0][0])


def _product(client, world, brand, **kw):
    r = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, brandId=brand, approveNow=True, **kw))
    assert r.status_code == 201, r.text
    return r.json()


def _cat_of(pid):
    return str(osql("select category_id from products where id = :p", p=pid)[0][0])


def _count(client, a, cat):
    return next(c["productCount"] for c in client.get("/api/v1/masters/categories", headers=a).json() if c["id"] == cat)


def test_one_brand_can_hold_products_of_different_categories_and_only_the_edited_product_moves(client, world):
    a = H(client, world, "admin")
    water, soda = _cat("Water " + uuid.uuid4().hex[:5]), _cat("Soda " + uuid.uuid4().hex[:5])
    bisleri = _brand_with(water)
    tag = uuid.uuid4().hex[:5]   # unique names: the catalogue-import tests that run later refuse a duplicate product name
    one, two, five = (_product(client, world, bisleri, name=f"{n} {tag}") for n in ("Water 1L", "Water 2L", "Water 500ml"))
    club = _product(client, world, bisleri, name=f"Club Soda 300ml {tag}")
    assert [_cat_of(x["id"]) for x in (one, two, five, club)] == [water] * 4
    assert (_count(client, a, water), _count(client, a, soda)) == (4, 0)
    r = client.patch(f"/api/v1/products/{club['id']}", headers=a, json={"categoryId": soda})
    assert r.status_code == 200 and r.json()["categoryId"] == soda and r.json()["brandId"] == bisleri
    assert [_cat_of(x["id"]) for x in (one, two, five)] == [water] * 3 and _cat_of(club["id"]) == soda   # the other products of the brand are unchanged
    assert str(osql("select category_id from brands where id = :b", b=bisleri)[0][0]) == water                 # the brand default is unchanged
    assert (_count(client, a, water), _count(client, a, soda)) == (3, 1)                                      # counts follow the product's own category
    listed = client.get("/api/v1/products", headers=a, params={"categoryId": soda}).json()
    assert [p["id"] for p in listed] == [club["id"]] and listed[0]["category"].startswith("Soda ")
    in_water = {p["id"] for p in client.get("/api/v1/products", headers=a, params={"categoryId": water}).json()}
    assert {one["id"], two["id"], five["id"]} <= in_water and club["id"] not in in_water
    found = client.get("/api/v1/products", headers=a, params={"search": f"Club Soda 300ml {tag}"}).json()
    assert any(p["id"] == club["id"] and p["categoryId"] == soda for p in found)


def test_changing_a_category_touches_nothing_but_that_products_category(client, world):
    a = H(client, world, "admin")
    water, soda = _cat(), _cat()
    p = _product(client, world, _brand_with(water))
    snap = lambda: (osql("select name, product_code, brand_id, manufacturer_id, hsn_code, tax_rate, status::text, barcode from products where id = :p", p=p["id"])[0],
                    osql("select unit_code, piece_quantity, active from product_packaging_options where product_id = :p order by unit_code", p=p["id"]),
                    osql("select full_case_price, piece_price, piece_mrp, pieces_per_case, approval_status::text from product_prices where product_id = :p order by effective_from", p=p["id"]),
                    osql("select count(*) from stock_balances where product_id = :p", p=p["id"])[0][0], osql("select count(*) from stock_inward_items where product_id = :p", p=p["id"])[0][0])
    before = snap()
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": soda}).status_code == 200
    assert snap() == before and _cat_of(p["id"]) == soda
    log = osql("select count(*) from audit_logs where entity_id = :p and action like 'product.%'", p=p["id"])[0][0]
    assert log >= 1   # the change is audited


def test_changing_the_brand_default_never_moves_existing_products_and_new_products_follow_the_new_default(client, world):
    a = H(client, world, "admin")
    c1, c2 = _cat(), _cat()
    b = _brand_with(c1)
    old = _product(client, world, b)
    brand = next(x for x in client.get("/api/v1/masters/brands", headers=a).json() if x["id"] == b)
    assert client.put(f"/api/v1/masters/brands/{b}", headers=a, json={"name": brand["name"], "categoryId": c2, "active": True}).status_code == 200
    assert _cat_of(old["id"]) == c1 and _cat_of(_product(client, world, b)["id"]) == c2


def test_staff_ask_for_a_category_change_and_an_administrator_decides(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    c1, c2 = _cat(), _cat("Wanted " + uuid.uuid4().hex[:5])
    p = _product(client, world, _brand_with(c1))
    r = client.patch(f"/api/v1/products/{p['id']}", headers=office, json={"categoryId": c2})
    assert r.status_code == 202 and r.json()["categoryId"] == c1 and r.json()["updateOutcome"]["pending"] == ["category_id"]
    [cr] = [c for c in client.get("/api/v1/approvals", headers=admin).json()["changeRequests"] if c["productId"] == p["id"]]
    [row] = [c for c in cr["changes"] if c["field"] == "category_id"]
    assert row["requested"].startswith("Wanted ") and row["current"] and not row["conflict"]
    assert client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin).status_code == 204
    assert _cat_of(p["id"]) == c2
    q = _product(client, world, _brand_with(c1))                       # a category that went inactive before the decision is refused at approval
    client.patch(f"/api/v1/products/{q['id']}", headers=office, json={"categoryId": (dead := _cat(active=True))})
    [cq] = [c for c in client.get("/api/v1/approvals", headers=admin).json()["changeRequests"] if c["productId"] == q["id"]]
    osql("update categories set active = false where id = :c", c=dead)
    assert client.post(f"/api/v1/change-requests/{cq['id']}/approve", headers=admin).status_code == 400 and _cat_of(q["id"]) == c1


def test_the_product_detail_and_list_report_the_actual_category(client, world):
    a = H(client, world, "admin")
    water, soda = _cat("W " + uuid.uuid4().hex[:5]), _cat("S " + uuid.uuid4().hex[:5])
    p = _product(client, world, _brand_with(water), categoryId=soda)   # created under a different category than the brand's
    assert client.get(f"/api/v1/products/{p['id']}", headers=a).json()["categoryId"] == soda
    row = next(x for x in client.get("/api/v1/products", headers=a, params={"search": p["productCode"]}).json() if x["id"] == p["id"])
    assert row["categoryId"] == soda and row["category"].startswith("S ")


def test_an_inactive_or_unknown_category_is_refused_and_the_products_own_category_is_kept(client, world):
    a = H(client, world, "admin")
    water, closed = _cat("Water " + uuid.uuid4().hex[:5]), _cat("Closed " + uuid.uuid4().hex[:5], active=False)
    brand = _brand_with(water)
    tag = uuid.uuid4().hex[:5]
    p = _product(client, world, brand, name=f"Keeps its category {tag}")
    for bad in (closed, str(uuid.uuid4())):
        r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": bad})
        assert r.status_code in (400, 404, 409, 422), r.text
        assert _cat_of(p["id"]) == water
    r = client.post("/api/v1/products", headers=a, json=body(world, brandId=brand, approveNow=True, name=f"Refused {tag}", categoryId=closed))
    assert r.status_code in (400, 404, 409, 422), r.text
    assert osql("select count(*) from products where name = :n", n=f"Refused {tag}")[0][0] == 0


def test_moving_club_soda_changes_no_other_bisleri_or_bisberi_product_row(client, world):
    """The production correction in miniature: one Club Soda product among sibling Bisleri-like and BisBeri-like products in the same category."""
    a = H(client, world, "admin")
    water, soda = _cat("Water " + uuid.uuid4().hex[:5]), _cat("Soda and Club Soda " + uuid.uuid4().hex[:5])
    bisleri, bisberi = _brand_with(water), _brand_with(water)
    tag = uuid.uuid4().hex[:5]
    siblings = [_product(client, world, bisleri, name=f"Bisleri {n} {tag}")["id"] for n in ("500ml", "1L", "2L", "20L")]
    siblings += [_product(client, world, bisberi, name=f"BisBeri {n} {tag}")["id"] for n in ("300ml", "500ml", "1L", "2L")]
    club = _product(client, world, bisleri, name=f"Bisleri Club Soda 300ml {tag}")["id"]
    ids = tuple(siblings)

    def snapshot():
        # every column of every sibling row, plus its packaging, prices, stock and the two brand rows: nothing may differ after the move
        return (osql("select id::text, to_jsonb(p)::text from products p where id::text = any(:i) order by id", i=list(ids)),
                osql("select product_id::text, to_jsonb(o)::text from product_packaging_options o where product_id::text = any(:i) order by id", i=list(ids)),
                osql("select product_id::text, to_jsonb(x)::text from product_prices x where product_id::text = any(:i) order by id", i=list(ids)),
                osql("select product_id::text, to_jsonb(s)::text from stock_balances s where product_id::text = any(:i) order by 1, 2", i=list(ids)),
                osql("select id::text, to_jsonb(b)::text from brands b where id::text = any(:i) order by id", i=[bisleri, bisberi]),
                osql("select count(*) from audit_logs where entity_id::text = any(:i)", i=list(ids))[0][0])

    before = snapshot()
    assert len(before[0]) == 8
    r = client.patch(f"/api/v1/products/{club}", headers=a, json={"categoryId": soda})
    assert r.status_code == 200 and r.json()["categoryId"] == soda
    assert snapshot() == before                                   # no sibling product, price, packaging, stock, brand or audit row moved
    assert {_cat_of(i) for i in ids} == {water} and _cat_of(club) == soda
    assert str(osql("select brand_id from products where id = :p", p=club)[0][0]) == bisleri   # the product stays under its brand


def _maker_of(pid):
    return str(osql("select manufacturer_id from products where id = :p", p=pid)[0][0])


def test_a_category_chosen_on_create_overrides_the_brand_default_and_the_manufacturer_still_follows_the_brand(client, world):
    default_cat, chosen = _cat(), _cat()
    b = _brand_with(default_cat)
    brand_maker = str(osql("select manufacturer_id from brands where id = :b", b=b)[0][0])
    r = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, brandId=b, categoryId=chosen, approveNow=True))
    assert r.status_code == 201, r.text
    p = r.json()
    assert _cat_of(p["id"]) == chosen and _maker_of(p["id"]) == brand_maker
    assert _cat_of(_product(client, world, b)["id"]) == default_cat   # no category chosen: the brand default


def test_switching_a_products_brand_keeps_its_category_and_moves_only_the_manufacturer(client, world):
    a = H(client, world, "admin")
    water, soda, other_default = _cat(), _cat(), _cat()
    b1, b2 = _brand_with(water), _brand_with(other_default)
    p = _product(client, world, b1)
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"categoryId": soda}).status_code == 200
    b2_maker = str(osql("select manufacturer_id from brands where id = :b", b=b2)[0][0])
    r = client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": b2})
    assert r.status_code == 200, r.text
    assert _cat_of(p["id"]) == soda and _maker_of(p["id"]) == b2_maker   # category is the product's own; manufacturer follows the new brand
    assert str(osql("select brand_id from products where id = :p", p=p["id"])[0][0]) == b2
