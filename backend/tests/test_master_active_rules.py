"""Deactivating a category, brand or manufacturer: it is never offered for NEW assignments (enforced here, not only in the screens), while existing products,
stock and history stay exactly as they are, and the record can be reactivated. Also: who may change the lists (all four roles)."""
import uuid

from tests.conftest import osql
from tests.test_admin_features import H, body


def _chain(*, brand=True, category=True, maker=True):
    """-> (maker_id, category_id, brand_id) with the requested active flags."""
    s = uuid.uuid4().hex[:6]
    m = osql("insert into manufacturers (name, active) values (:n, :a) returning id", n=f"Maker {s}", a=maker)[0][0]
    c = osql("insert into categories (name, active) values (:n, :a) returning id", n=f"Cat {s}", a=category)[0][0]
    b = osql("insert into brands (name, manufacturer_id, category_id, active) values (:n, :m, :c, :a) returning id", n=f"Brand {s}", m=m, c=c, a=brand)[0][0]
    return str(m), str(c), str(b)


def _create(client, world, brand_id):
    return client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, brandId=brand_id))


def _put(client, world, who, kind, row, **kw):
    payload = {"name": row["name"], "description": row.get("description"), "manufacturerId": row.get("manufacturerId"), "categoryId": row.get("categoryId"), "active": row["active"], **kw}
    return client.put(f"/api/v1/masters/{kind}/{row['id']}", headers=H(client, world, who), json=payload)


def _row(client, world, kind, id_):
    return next(r for r in client.get(f"/api/v1/masters/{kind}", headers=H(client, world, "admin")).json() if r["id"] == id_)


def test_a_new_product_cannot_use_an_inactive_brand(client, world):
    _, _, b = _chain(brand=False)
    r = _create(client, world, b)
    assert r.status_code == 400 and r.json()["code"] == "BRAND_INACTIVE", r.text


def test_a_new_product_cannot_inherit_an_inactive_category_or_manufacturer_through_an_active_brand(client, world):
    _, _, b = _chain(category=False)
    r = _create(client, world, b)
    assert r.status_code == 400 and r.json()["code"] == "CATEGORY_INACTIVE" and "inactive category" in r.json()["message"], r.text
    _, _, b = _chain(maker=False)
    r = _create(client, world, b)
    assert r.status_code == 400 and r.json()["code"] == "MANUFACTURER_INACTIVE" and "inactive manufacturer" in r.json()["message"], r.text


def test_an_active_chain_still_works_and_reactivation_restores_availability(client, world):
    m, c, b = _chain()
    assert _create(client, world, b).status_code == 201
    brand = _row(client, world, "brands", b)
    assert _put(client, world, "admin", "brands", brand, active=False).status_code == 200
    assert _create(client, world, b).json()["code"] == "BRAND_INACTIVE"
    brand = _row(client, world, "brands", b)
    assert brand["active"] is False and _put(client, world, "admin", "brands", brand, active=True).status_code == 200
    assert _create(client, world, b).status_code == 201


def test_deactivating_leaves_existing_products_and_their_edits_untouched(client, world):
    m, c, b = _chain()
    p = _create(client, world, b).json()
    for kind, id_ in (("manufacturers", m), ("categories", c), ("brands", b)):
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=False).status_code == 200
    assert osql("select brand_id::text, category_id::text, manufacturer_id::text from products where id = :p", p=p["id"])[0][:3] == (b, c, m)
    # the product keeps its (now inactive) brand: editing other fields, and re-saving the same brand, are NOT blocked
    a = H(client, world, "admin")
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"name": "Renamed " + p["name"]}).status_code == 200
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": b}).status_code == 200
    assert _row(client, world, "brands", b)["productCount"] == 1
    # switching it TO another inactive brand is a new assignment and is refused
    _, _, other = _chain(brand=False)
    assert client.patch(f"/api/v1/products/{p['id']}", headers=a, json={"brandId": other}).json()["code"] == "BRAND_INACTIVE"


def test_a_brand_cannot_be_pointed_at_an_inactive_category_or_manufacturer_but_may_keep_its_current_one(client, world):
    m, c, b = _chain()
    dead_m, dead_c, _ = _chain(maker=False, category=False)
    brand = _row(client, world, "brands", b)
    assert _put(client, world, "admin", "brands", brand, categoryId=dead_c).json()["code"] == "CATEGORY_INACTIVE"
    assert _put(client, world, "admin", "brands", brand, manufacturerId=dead_m).json()["code"] == "MANUFACTURER_INACTIVE"
    r = client.post("/api/v1/masters/brands", headers=H(client, world, "admin"), json={"name": "B " + uuid.uuid4().hex[:6], "manufacturerId": dead_m, "categoryId": c})
    assert r.status_code == 400 and r.json()["code"] == "MANUFACTURER_INACTIVE"
    # the category the brand already has goes inactive: re-saving the brand (as the app's toggle does) is still allowed
    assert _put(client, world, "admin", "categories", _row(client, world, "categories", c), active=False).status_code == 200
    assert _put(client, world, "admin", "brands", _row(client, world, "brands", b), active=False).status_code == 200


def test_the_deactivation_is_audited(client, world):
    _, c, _ = _chain()
    assert _put(client, world, "admin", "categories", _row(client, world, "categories", c), active=False).status_code == 200
    assert osql("select count(*) from audit_logs where entity_type = 'category' and entity_id = :i and action = 'category.updated'", i=c)[0][0] >= 1
    assert osql("select after_data->>'availability' from audit_logs where entity_type = 'category' and entity_id = :i order by created_at desc limit 1", i=c)[0][0] == "deactivated"
    assert _put(client, world, "admin", "categories", _row(client, world, "categories", c), active=True).status_code == 200
    assert osql("select after_data->>'availability' from audit_logs where entity_type = 'category' and entity_id = :i order by created_at desc limit 1", i=c)[0][0] == "activated"


def test_who_may_list_and_change_the_master_lists(client, world):
    """Admin and office staff manage the lists (names, mappings); a salesman and a customer can neither read nor change them."""
    _, c, _ = _chain()
    row = _row(client, world, "categories", c)
    for who, ok in (("admin", True), ("office", True), ("salesman", False), ("cust_user1", False)):
        listing = client.get("/api/v1/masters/categories", headers=H(client, world, who)).status_code
        put = _put(client, world, who, "categories", row, active=row["active"]).status_code
        post = client.post("/api/v1/masters/categories", headers=H(client, world, who), json={"name": "N " + uuid.uuid4().hex[:6]}).status_code
        if ok:
            assert (listing, put, post) == (200, 200, 201), (who, listing, put, post)
        else:
            assert (listing, put, post) == (403, 403, 403), (who, listing, put, post)


def test_only_an_administrator_can_activate_or_deactivate_or_create_inactive(client, world):
    m, c, b = _chain()
    for kind, id_ in (("categories", c), ("brands", b), ("manufacturers", m)):
        row = _row(client, world, kind, id_)
        r = _put(client, world, "office", kind, row, active=False)                                   # office staff: refused ...
        assert r.status_code == 403 and "administrator" in r.json()["message"], (kind, r.text)
        assert _row(client, world, kind, id_)["active"] is True                                       # ... and nothing changed
        assert _put(client, world, "office", kind, row, name=row["name"] + " renamed").status_code == 200   # other office edits still work
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=False).status_code == 200
        r = _put(client, world, "office", kind, _row(client, world, kind, id_), active=True)         # activating is admin-only too
        assert r.status_code == 403 and _row(client, world, kind, id_)["active"] is False
        assert _put(client, world, "office", kind, _row(client, world, kind, id_), name=row["name"] + " again").status_code == 200  # renaming an inactive one is fine
        assert _row(client, world, kind, id_)["active"] is False
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=True).status_code == 200
    r = client.post("/api/v1/masters/categories", headers=H(client, world, "office"), json={"name": "Inactive " + uuid.uuid4().hex[:6], "active": False})
    assert r.status_code == 403
    assert client.post("/api/v1/masters/categories", headers=H(client, world, "admin"), json={"name": "Inactive " + uuid.uuid4().hex[:6], "active": False}).status_code == 201


def test_the_capability_is_given_to_the_administrator_only(client, world):
    for who, expected in (("admin", True), ("office", False), ("salesman", False), ("cust_user1", False)):
        perms = client.get("/api/v1/auth/me", headers=H(client, world, who)).json().get("permissions") or []
        assert ("master:deactivate" in perms) is expected, (who, perms)


def _deactivated_product(client, world):
    m, c, b = _chain()
    p = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, brandId=b, approveNow=True))
    assert p.status_code == 201, p.text
    for kind, id_ in (("brands", b), ("categories", c), ("manufacturers", m)):
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=False).status_code == 200
    return p.json()


def test_existing_approved_products_stay_visible_to_every_role_after_their_brand_is_deactivated(client, world):
    p = _deactivated_product(client, world)
    for who in ("admin", "office", "salesman", "cust_user1"):
        r = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, who))
        assert r.status_code == 200, (who, r.status_code, r.text)
        listed = client.get("/api/v1/products", headers=H(client, world, who), params={"search": p["name"]})
        rows = listed.json() if isinstance(listed.json(), list) else listed.json().get("items", [])
        assert any(i["id"] == p["id"] for i in rows), (who, listed.text[:300])


def test_staff_still_see_the_names_of_a_deactivated_brand_category_and_manufacturer_on_a_product(client, world):
    p = _deactivated_product(client, world)
    for who in ("admin", "office"):
        r = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, who)).json()
        assert r["brand"] and r["category"] and r["manufacturer"], (who, r)


def test_salesman_and_customer_still_see_the_brand_names_of_an_existing_product_after_deactivation(client, world):
    p = _deactivated_product(client, world)
    for who in ("salesman", "cust_user1"):
        r = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, who)).json()
        assert r["brand"] and r["category"] and r["manufacturer"], (who, r)


# ---- database level (migration 0042, proposed): policies and trigger, checked with real restricted-role sessions ---------------------------------------
def test_db_non_staff_read_an_inactive_master_only_while_a_visible_product_uses_it(client, world):
    from tests.conftest import app_conn, run
    used_m, used_c, used_b = _chain()
    unused_m, unused_c, unused_b = _chain(brand=False, category=False, maker=False)
    p = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, brandId=used_b, approveNow=True)).json()
    for kind, id_ in (("brands", used_b), ("categories", used_c), ("manufacturers", used_m)):
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=False).status_code == 200
    for uid, role in ((world.salesman, "SALESMAN"), (world.cust_user1, "CUSTOMER")):
        with app_conn(user_id=uid, role=role) as conn:
            for table, used, unused in (("brands", used_b, unused_b), ("categories", used_c, unused_c), ("manufacturers", used_m, unused_m)):
                assert run(conn, f"select count(*) from {table} where id = :i", i=used)[0][0] == 1, (role, table, "used inactive row must stay readable")
                assert run(conn, f"select count(*) from {table} where id = :i", i=unused)[0][0] == 0, (role, table, "unused inactive row must stay hidden")
    # a product that is NOT visible to non-staff (pending) does not make its inactive brand visible
    m2, c2, b2 = _chain(brand=False)
    osql("insert into products (product_code, name, category_id, brand_id, manufacturer_id, status, created_by) values (:c, :n, :cat, :b, :m, 'PENDING', :u)", u=world.admin, c="Z" + uuid.uuid4().hex[:7], n="Hidden " + uuid.uuid4().hex[:5], cat=c2, b=b2, m=m2)
    with app_conn(user_id=world.salesman, role="SALESMAN") as conn:
        assert run(conn, "select count(*) from brands where id = :i", i=b2)[0][0] == 0
    assert p["id"]


def test_db_office_staff_cannot_change_availability_but_admin_and_owner_can(client, world):
    import pytest
    from sqlalchemy.exc import DBAPIError
    from tests.conftest import app_conn, run
    m, c, b = _chain()
    for table, id_ in (("categories", c), ("brands", b), ("manufacturers", m)):
        with pytest.raises(DBAPIError) as e, app_conn(user_id=world.office, role="OFFICE_STAFF") as conn:
            run(conn, f"update {table} set active = false where id = :i", i=id_)
        assert "42501" in str(e.value) or "administrator" in str(e.value)
        with app_conn(user_id=world.office, role="OFFICE_STAFF") as conn:                              # ordinary office edits are still allowed
            assert run(conn, f"update {table} set name = name || ' x' where id = :i returning 1", i=id_)
        with app_conn(user_id=world.admin, role="ADMIN", commit=True) as conn:
            assert run(conn, f"update {table} set active = false where id = :i returning 1", i=id_)
        with pytest.raises(DBAPIError), app_conn(user_id=world.office, role="OFFICE_STAFF") as conn:
            run(conn, f"update {table} set active = true where id = :i", i=id_)
    with pytest.raises(DBAPIError), app_conn(user_id=world.office, role="OFFICE_STAFF") as conn:
        run(conn, "insert into categories (name, active) values (:n, false)", n="Nope " + uuid.uuid4().hex[:5])
    assert osql("select count(*) from pg_trigger where tgname = 'trg_master_availability'")[0][0] == 3


def test_db_the_0042_policies_are_in_place_and_roll_back_cleanly():
    import os
    from tests.conftest import _PROPOSED_DIR, _run_sql
    pol = lambda: {r[0]: r[1].lower() for r in osql("select polrelid::regclass::text, pg_get_expr(polqual, polrelid) from pg_policy where polname = 'catalogue_read' and polrelid::regclass::text in ('brands','categories','manufacturers')")}  # noqa: E731
    assert all("exists" in v for v in pol().values()), pol()
    down = open(os.path.join(_PROPOSED_DIR, "0042_master_visibility_admin_availability.down.sql"), encoding="utf-8").read()
    up = open(os.path.join(_PROPOSED_DIR, "0042_master_visibility_admin_availability.up.sql"), encoding="utf-8").read()
    try:
        _run_sql(down)
        assert all("exists" not in v and "active" in v for v in pol().values()), pol()                  # back to the 0003 policies
        assert osql("select count(*) from pg_trigger where tgname = 'trg_master_availability'")[0][0] == 0
        _run_sql(down)                                                                                   # idempotent
    finally:
        _run_sql(up)
        _run_sql(up)                                                                                     # idempotent
    assert all("exists" in v for v in pol().values())


# ---- the database backstop: SQLSTATE 42501 from the 0042 trigger is a 403, never a 500 ----------------------------------------------------------------------------------
def _app_check_removed(monkeypatch):
    """Make the application-level check pass for everyone, so the request reaches the database trigger (which is what this proves)."""
    from app.security.principal import Principal
    real = Principal.has
    monkeypatch.setattr(Principal, "has", lambda self, *perms: True if perms == ("master:deactivate",) else real(self, *perms))


def test_the_database_backstop_returns_403_for_office_staff_when_the_application_check_is_bypassed(client, world, monkeypatch):
    m, c, b = _chain()
    rows = {k: _row(client, world, k, i) for k, i in (("categories", c), ("brands", b), ("manufacturers", m))}
    _app_check_removed(monkeypatch)
    for kind, row in rows.items():
        r = _put(client, world, "office", kind, row, active=False)                      # deactivate: the trigger refuses
        assert r.status_code == 403 and "administrator" in r.json()["message"], (kind, r.text)
        assert _row(client, world, kind, row["id"])["active"] is True                    # nothing changed
        r = client.post(f"/api/v1/masters/{kind}", headers=H(client, world, "office"), json={"name": "Backstop " + uuid.uuid4().hex[:6], "active": False})
        assert r.status_code == 403 and "inactive" in r.json()["message"], (kind, r.text)
        assert _put(client, world, "office", kind, row, name=row["name"] + " ok").status_code == 200      # an ordinary office edit still works
    # reactivating is refused the same way
    for kind, row in rows.items():
        assert _put(client, world, "admin", kind, _row(client, world, kind, row["id"]), active=False).status_code == 200
        r = _put(client, world, "office", kind, _row(client, world, kind, row["id"]), active=True)
        assert r.status_code == 403 and "activate" in r.json()["message"], (kind, r.text)
        assert _row(client, world, kind, row["id"])["active"] is False


def test_admin_still_activates_and_deactivates_and_existing_products_keep_their_assignment(client, world, monkeypatch):
    m, c, b = _chain()
    p = _create(client, world, b).json()["id"]
    _app_check_removed(monkeypatch)                                                     # the admin path through the database is unaffected by the mapping
    for kind, id_ in (("brands", b), ("categories", c), ("manufacturers", m)):
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=False).status_code == 200
    got = client.get(f"/api/v1/products/{p}", headers=H(client, world, "admin")).json()
    assert got["brand"] and got["category"] and got["manufacturer"]                      # the existing product still carries all three
    for kind, id_ in (("brands", b), ("categories", c), ("manufacturers", m)):
        assert _put(client, world, "admin", kind, _row(client, world, kind, id_), active=True).status_code == 200


def test_other_database_errors_are_not_turned_into_403(client, world, monkeypatch):
    """Only the trigger's own refusal is mapped: a genuine privilege fault (message 'permission denied for ...') keeps the generic 500 handling."""
    from sqlalchemy.exc import ProgrammingError
    from app.services import masters

    class Orig(Exception):
        sqlstate = "42501"

        class diag:
            message_primary = "permission denied for table categories"
    assert masters._refusal(ProgrammingError("x", {}, Orig()), "categories", True) is None

    class Other(Orig):
        sqlstate = "42P01"

        class diag:
            message_primary = "only an administrator can ..."
    assert masters._refusal(ProgrammingError("x", {}, Other()), "categories", True) is None
    assert masters._refusal(ProgrammingError("x", {}, type("T", (Orig,), {"diag": type("d", (), {"message_primary": "only an administrator can activate or deactivate a categories"})})()), "categories", True) is not None
