"""Salesman route scope (ALL / SPECIFIC) and optional customer shop coordinates. Real Postgres; authorization is checked through the API and in the database itself."""
import uuid

import pytest
from sqlalchemy.exc import DBAPIError, IntegrityError

from tests.conftest import MIRROR, app_conn, hdr, login, osql, run

PW = "a-Fresh-and-long-passphrase-9"


def phone():
    return "6" + str(uuid.uuid4().int)[:9]


def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def route(name=None, active=True):
    return osql("insert into routes (route_name, active) values (:n, :a) returning id", n=name or "R" + uuid.uuid4().hex[:6], a=active)[0][0]


def new_salesman(client, admin, **kw):
    r = client.post("/api/v1/users", headers=admin, json={"fullName": "Van Seller", "phone": phone(), "password": PW, "role": "SALESMAN", **kw})
    assert r.status_code == 201, r.text
    return r.json()["id"]


def sales_headers(client, uid):
    osql("update users set must_change_password = false where id = :i", i=uid)
    ph = osql("select phone from users where id = :i", i=uid)[0][0]
    return hdr(login(client, ph, PW)["accessToken"])


def stored(uid):
    """The assignment kept on record. The API reports ALL for every salesman since E3, so the history is read from the table."""
    r = osql("select assignment_mode from salesman_route_assignments where salesman_id = :s and (effective_to is null or effective_to >= current_date) order by effective_from desc limit 1", s=uid)
    return r[0][0] if r else "NONE"


def detail(client, admin, uid):
    return client.get(f"/api/v1/users/{uid}", headers=admin).json()["salesman"]


# ---- All routes ---------------------------------------------------------------------------------------------------------------------------------------
def test_all_routes_is_stored_as_a_mode_not_a_route_row(client, world):
    admin = H(client, world, "admin")
    uid = new_salesman(client, admin, routeMode="ALL")
    row = osql("select assignment_mode, route_id from salesman_route_assignments where salesman_id = :s", s=uid)
    assert [tuple(r) for r in row] == [("ALL", None)]
    d = detail(client, admin, uid)
    assert d["routeMode"] == "ALL" and d["routeId"] is None and d["activeRouteCount"] == osql("select count(*) from routes where active")[0][0]
    listed = client.get("/api/v1/users", params={"role": "SALESMAN", "search": "Van Seller"}, headers=admin).json()["items"]
    assert any(i["id"] == uid and i.get("routeName") == "All routes" for i in listed)


def test_an_all_routes_salesman_reaches_every_active_route_including_ones_created_later(client, world):
    admin = H(client, world, "admin")
    uid = new_salesman(client, admin, routeMode="ALL")
    sales = sales_headers(client, uid)
    a, b = route(), route()
    inactive = route(active=False)
    ids = {r["id"] for r in client.get("/api/v1/routes", headers=sales).json()}
    assert {str(a), str(b)} <= ids and str(inactive) not in ids
    later = route()                                                                  # created after the assignment: no change to the salesman needed
    assert str(later) in {r["id"] for r in client.get("/api/v1/routes", headers=sales).json()}
    assert client.get(f"/api/v1/routes/{later}/customers", headers=sales).status_code == 200
    assert client.get(f"/api/v1/routes/{inactive}/customers", headers=sales).status_code == 403   # ALL means every ACTIVE route


# ---- Specific route -----------------------------------------------------------------------------------------------------------------------------------
@pytest.mark.usefixtures("route_limits")
def test_a_specific_route_salesman_is_confined_to_that_route_by_the_backend(client, world):
    admin = H(client, world, "admin")
    a, b = route(), route()
    uid = new_salesman(client, admin, routeId=str(a))
    sales = sales_headers(client, uid)
    assert stored(uid) == "SPECIFIC"
    assert [r["id"] for r in client.get("/api/v1/routes", headers=sales).json()] == [str(a)]
    assert client.get(f"/api/v1/routes/{a}/customers", headers=sales).status_code == 200
    r = client.get(f"/api/v1/routes/{b}/customers", headers=sales)
    assert r.status_code == 403
    assert client.get(f"/api/v1/routes/{uuid.uuid4()}/customers", headers=sales).status_code == 404


@pytest.mark.usefixtures("route_limits")
def test_existing_assignments_without_a_mode_are_specific_and_still_work(client, world):
    sales = H(client, world, "salesman")                                             # the fixture inserts a row with no mode, as every pre-0008 row is
    assert osql("select assignment_mode from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0] == "SPECIFIC"
    assert len(client.get("/api/v1/routes", headers=sales).json()) == 1


def test_customers_and_nobody_else_cannot_read_routes(client, world):
    r = route()
    assert client.get("/api/v1/routes", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.get(f"/api/v1/routes/{r}/customers", headers=H(client, world, "cust_user1")).status_code == 403
    staff = client.get("/api/v1/routes", headers=H(client, world, "office")).json()
    assert str(r) in {x["id"] for x in staff}


@pytest.mark.usefixtures("route_limits")
def test_a_salesman_with_no_assignment_reaches_nothing(client, world):
    admin = H(client, world, "admin")
    uid = new_salesman(client, admin)
    sales = sales_headers(client, uid)
    assert client.get("/api/v1/routes", headers=sales).json() == []
    assert stored(uid) == "NONE"
    assert client.get(f"/api/v1/routes/{route()}/customers", headers=sales).status_code == 403


# ---- switching keeps history --------------------------------------------------------------------------------------------------------------------------
@pytest.mark.usefixtures("route_limits")
def test_switching_between_all_and_specific_closes_the_old_row_and_keeps_one_current(client, world):
    admin = H(client, world, "admin")
    a = route()
    uid = new_salesman(client, admin, routeId=str(a))
    osql("update salesman_route_assignments set effective_from = current_date - 10 where salesman_id = :s", s=uid)
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"routeMode": "ALL"}).json()["salesman"]["routeMode"] == "ALL"
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"routeId": str(a)}).status_code == 200 and stored(uid) == "SPECIFIC"
    rows = osql("select assignment_mode, route_id, effective_to from salesman_route_assignments where salesman_id = :s order by effective_from, assignment_mode", s=uid)
    current = [r for r in rows if r[2] is None]
    assert len(current) == 1 and current[0][0] == "SPECIFIC"
    assert any(r[0] == "SPECIFIC" and r[2] is not None for r in rows)                  # the original assignment was closed, not rewritten
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"clearRoute": True}).status_code == 200 and stored(uid) == "NONE"
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"routeMode": "ALL"}).json()["salesman"]["routeMode"] == "ALL"


def test_choosing_the_same_scope_again_changes_nothing(client, world):
    admin = H(client, world, "admin")
    uid = new_salesman(client, admin, routeMode="ALL")
    before = osql("select count(*) from salesman_route_assignments where salesman_id = :s", s=uid)[0][0]
    client.patch(f"/api/v1/users/{uid}", headers=admin, json={"routeMode": "ALL"})
    assert osql("select count(*) from salesman_route_assignments where salesman_id = :s", s=uid)[0][0] == before


# ---- validation ---------------------------------------------------------------------------------------------------------------------------------------
@pytest.mark.parametrize("extra", [{"routeMode": "ALL", "routeId": str(uuid.uuid4())}, {"routeMode": "SPECIFIC"}, {"routeMode": "EVERY"}])
def test_bad_scope_combinations_are_refused(client, world, extra):
    r = client.post("/api/v1/users", headers=H(client, world, "admin"), json={"fullName": "x", "phone": phone(), "password": PW, "role": "SALESMAN", **extra})
    assert r.status_code == 422


def test_a_route_mode_on_a_non_salesman_is_refused(client, world):
    r = client.post("/api/v1/users", headers=H(client, world, "admin"), json={"fullName": "x", "phone": phone(), "password": PW, "role": "OFFICE_STAFF", "routeMode": "ALL"})
    assert r.status_code == 422


def test_a_specific_route_that_does_not_exist_is_refused(client, world):
    r = client.post("/api/v1/users", headers=H(client, world, "admin"), json={"fullName": "x", "phone": phone(), "password": PW, "role": "SALESMAN", "routeId": str(uuid.uuid4())})
    assert r.status_code == 400 and r.json()["code"] == "ROUTE_NOT_FOUND"


# ---- the database enforces it too ---------------------------------------------------------------------------------------------------------------------
def test_database_constraints_reject_a_fake_or_inconsistent_assignment(world):
    r = route()
    for sql in ("insert into salesman_route_assignments (salesman_id, route_id, assignment_mode, effective_from) values (:s, :r, 'ALL', current_date)",       # ALL with a route
                "insert into salesman_route_assignments (salesman_id, route_id, assignment_mode, effective_from) values (:s, null, 'SPECIFIC', current_date)",  # SPECIFIC without
                "insert into salesman_route_assignments (salesman_id, route_id, assignment_mode, effective_from) values (:s, null, 'WHATEVER', current_date)"):
        with pytest.raises((IntegrityError, DBAPIError)):
            osql(sql, s=world.salesman, r=r)
    osql("insert into salesman_route_assignments (salesman_id, assignment_mode, effective_from) values (:s, 'ALL', current_date)", s=world.salesman)
    with pytest.raises((IntegrityError, DBAPIError)):                                  # two overlapping ALL periods for one salesman
        osql("insert into salesman_route_assignments (salesman_id, assignment_mode, effective_from) values (:s, 'ALL', current_date)", s=world.salesman)


@pytest.mark.usefixtures("route_limits")
def test_row_level_security_follows_the_scope(world):
    """A salesman's database session sees the customers of routes he is allowed, and only those."""
    r2 = route()
    u = osql("insert into users (full_name, phone, password_hash, role) values ('Far Owner', :p, 'x', 'CUSTOMER') returning id", p=phone())[0][0]
    c_other = osql("insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (:u, 'Far Shop','O','A','C','600001','9000000000') returning id", u=u)[0][0]
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 5)", c=c_other, r=r2)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        assert run(c, "select app_salesman_has_customer(:c)", c=c_other)[0][0] is False
        assert run(c, "select app_salesman_has_customer(:c)", c=world.cust1)[0][0] is True
    osql("update salesman_route_assignments set effective_to = current_date - 1 where salesman_id = :s", s=world.salesman)
    osql("insert into salesman_route_assignments (salesman_id, assignment_mode, effective_from) values (:s, 'ALL', current_date)", s=world.salesman)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        assert run(c, "select app_salesman_has_customer(:c)", c=c_other)[0][0] is True
        assert run(c, "select app_salesman_has_route(:r)", r=r2)[0][0] is True


# ---- customer shop location ---------------------------------------------------------------------------------------------------------------------------
def customer(**extra):
    return {"fullName": "Shop Owner", "phone": phone(), "password": PW, "role": "CUSTOMER", "shopName": f"Corner Shop {phone()}", "ownerName": "Shop Owner",
            "address": "1 Lane", "city": "Town", "postalCode": "600001", **extra}


def test_a_customer_without_a_location_has_null_coordinates_and_nothing_is_invented(client, world):
    admin = H(client, world, "admin")
    uid = client.post("/api/v1/users", headers=admin, json=customer()).json()["id"]
    d = client.get(f"/api/v1/users/{uid}", headers=admin).json()["customer"]
    assert d["latitude"] is None and d["longitude"] is None
    row = osql("select latitude, longitude, location_updated_at from customers where user_id = :u", u=uid)[0]
    assert tuple(row) == (None, None, None)


def test_coordinates_are_saved_to_six_places_and_read_back_from_the_database(client, world):
    admin = H(client, world, "admin")
    r = client.post("/api/v1/users", headers=admin, json=customer(latitude=13.08268412, longitude=80.27069251))
    assert r.status_code == 201, r.text
    uid = r.json()["id"]
    lat, lng, stamp = osql("select latitude, longitude, location_updated_at from customers where user_id = :u", u=uid)[0]
    assert (str(lat), str(lng)) == ("13.082684", "80.270693") and stamp is not None
    d = client.get(f"/api/v1/users/{uid}", headers=admin).json()["customer"]
    assert (d["latitude"], d["longitude"]) == (13.082684, 80.270693)


def test_the_location_can_be_edited_and_cleared_later(client, world):
    admin = H(client, world, "admin")
    uid = client.post("/api/v1/users", headers=admin, json=customer()).json()["id"]
    r = client.patch(f"/api/v1/users/{uid}", headers=admin, json={"latitude": 11.0, "longitude": 77.0})
    assert r.status_code == 200 and r.json()["customer"]["latitude"] == 11.0
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"shopName": "Renamed"}).json()["customer"]["longitude"] == 77.0   # untouched by other edits
    r = client.patch(f"/api/v1/users/{uid}", headers=admin, json={"latitude": 9.5, "longitude": 78.25})
    assert (r.json()["customer"]["latitude"], r.json()["customer"]["longitude"]) == (9.5, 78.25)
    r = client.patch(f"/api/v1/users/{uid}", headers=admin, json={"clearLocation": True})
    assert r.json()["customer"]["latitude"] is None
    assert tuple(osql("select latitude, longitude, location_updated_at from customers where user_id = :u", u=uid)[0]) == (None, None, None)


@pytest.mark.parametrize("bad", [{"latitude": 91, "longitude": 80}, {"latitude": -91, "longitude": 80}, {"latitude": 10, "longitude": 181}, {"latitude": 10},
                                 {"longitude": 80}, {"latitude": "abc", "longitude": 80}])
def test_out_of_range_or_half_a_location_is_refused(client, world, bad):
    assert client.post("/api/v1/users", headers=H(client, world, "admin"), json=customer(**bad)).status_code == 422


def test_only_customers_have_a_shop_location(client, world):
    admin = H(client, world, "admin")
    r = client.post("/api/v1/users", headers=admin, json={"fullName": "x", "phone": phone(), "password": PW, "role": "OFFICE_STAFF", "latitude": 10, "longitude": 10})
    assert r.status_code == 422


def test_the_database_refuses_half_a_location_or_an_impossible_one(world):
    for lat, lng in ((10, None), (None, 10), (95, 10), (10, 190)):
        with pytest.raises((IntegrityError, DBAPIError)):
            osql("update customers set latitude = :a, longitude = :b where id = :c", a=lat, b=lng, c=world.cust1)


def test_route_customer_list_carries_coordinates_for_later_delivery_planning(client, world):
    admin = H(client, world, "admin")
    rid = osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]
    osql("update customers set latitude = 13.0, longitude = 80.0 where id = :c", c=world.cust1)
    rows = client.get(f"/api/v1/routes/{rid}/customers", headers=admin).json()
    mine = [r for r in rows if r["id"] == str(world.cust1)][0]
    assert (mine["latitude"], mine["longitude"]) == (13.0, 80.0)


def test_a_customer_cannot_move_their_own_pin_through_the_admin_api(client, world):
    cust = H(client, world, "cust_user1")
    assert client.patch(f"/api/v1/users/{world.cust_user1}", headers=cust, json={"latitude": 1, "longitude": 1}).status_code == 403


# ---- capabilities (clients hide migration-dependent features when these are false) -----------------------------------------------------------------------
def test_capabilities_reports_migration_features(client, world):
    admin = H(client, world, "admin")
    r = client.get("/api/v1/capabilities", headers=admin)
    assert r.status_code == 200, r.text
    assert r.json() == {"routeScope": True, "shopLocation": True, "agencyAddressDetail": True, "customerRequestDetails": not MIRROR, "deliveryCollection": True}   # the test database has 0008, 0011 and the proposed 0042-0056 applied


def test_capabilities_requires_sign_in(client):
    assert client.get("/api/v1/capabilities").status_code == 401


# ---- address and coordinates are stored independently --------------------------------------------------------------------------------------------------
def _stored(uid):
    return tuple(osql("select address, latitude, longitude from customers where user_id = :u", u=uid)[0])


def test_address_and_coordinates_never_overwrite_each_other(client, world):
    admin = H(client, world, "admin")
    ADDR = "12, Salem Main Road, Near the Temple, Kallakurichi"
    # address with no coordinates
    uid = client.post("/api/v1/users", headers=admin, json=customer(address=ADDR)).json()["id"]
    assert _stored(uid) == (ADDR, None, None)
    # coordinates added later: the typed address is untouched
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"latitude": 11.7401, "longitude": 78.9594}).status_code == 200
    assert _stored(uid)[0] == ADDR and str(_stored(uid)[1]) == "11.740100"
    # the pin moves repeatedly: the address never changes
    for la, lo in ((12.0, 79.0), (13.5, 80.25), (9.0, 77.0)):
        client.patch(f"/api/v1/users/{uid}", headers=admin, json={"latitude": la, "longitude": lo})
        assert _stored(uid)[0] == ADDR
    # the address is edited: the coordinates are untouched
    before = _stored(uid)
    assert client.patch(f"/api/v1/users/{uid}", headers=admin, json={"address": "9 New Street, Salem"}).status_code == 200
    after = _stored(uid)
    assert after[0] == "9 New Street, Salem" and after[1:] == before[1:]
    # both sent together are stored exactly as sent
    client.patch(f"/api/v1/users/{uid}", headers=admin, json={"address": ADDR, "latitude": 13.0827, "longitude": 80.2707})
    a, la, lo = _stored(uid); assert (a, str(la), str(lo)) == (ADDR, "13.082700", "80.270700")
    # clearing the location keeps the address
    client.patch(f"/api/v1/users/{uid}", headers=admin, json={"clearLocation": True})
    assert _stored(uid) == (ADDR, None, None)


def test_coordinates_without_an_address_are_refused_because_the_address_stays_mandatory(client, world):
    admin = H(client, world, "admin")
    body = customer(latitude=13.0827, longitude=80.2707); body.pop("address")
    assert client.post("/api/v1/users", headers=admin, json=body).status_code == 422
    assert client.post("/api/v1/users", headers=admin, json=customer(address="", latitude=13.0827, longitude=80.2707)).status_code == 422
