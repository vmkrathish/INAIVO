"""The administrator's reset (V5). Runs last: it clears the business records of the test database."""
from tests.conftest import PW, hdr, login
from tests.test_payments_phase1 import API
from tests.test_payments_phase1 import L, agency, drinks, issued, pay  # noqa: F401  (fixtures)

def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def n(osql, table):
    return osql(f"select count(*) from {table}")[0][0]


def test_reset_needs_an_admin_password_and_reason_then_clears_only_records(client, world, agency, drinks):
    from tests.test_delivery_collection import osql
    issued(client, world, [L(drinks["coca"], cases=1)])
    kept = {t: n(osql, t) for t in ("products", "product_prices", "categories", "brands", "manufacturers", "users", "customers", "vehicles", "routes")}
    godown = osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is null")[0][0]
    url = f"{API}/settings/data-reset"
    body = {"password": "definitely-wrong", "reason": "starting again after testing", "godownStock": "KEEP"}
    for who in ("office", "salesman"):
        assert client.get(url, headers=H(client, world, who)).status_code == 403
        assert client.post(url, headers=H(client, world, who), json=body).status_code == 403
    r = client.post(url, headers=H(client, world, "admin"), json=body)
    assert r.status_code == 400 and "WRONG_PASSWORD" in r.text
    assert client.post(url, headers=H(client, world, "admin"), json={**body, "reason": "short"}).status_code == 422
    for _ in range(4):
        client.post(url, headers=H(client, world, "admin"), json=body)
    assert client.post(url, headers=H(client, world, "admin"), json={**body, "password": PW}).status_code == 429   # five wrong passwords lock it
    osql("alter table audit_logs disable trigger trg_append_only")
    osql("delete from audit_logs where action = 'system.data_reset_refused'")
    osql("alter table audit_logs enable trigger trg_append_only")
    assert n(osql, "invoices") > 0

    r = client.post(url, headers=H(client, world, "admin"), json={**body, "password": PW})
    assert r.status_code == 200, r.text
    for t in ("orders", "order_items", "invoices", "invoice_versions", "payments", "deliveries", "route_dispatches", "vehicle_loads", "vehicle_closings", "stock_inwards", "stock_reservations"):
        assert n(osql, t) == 0, t
    assert {t: n(osql, t) for t in kept} == kept
    assert osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is null")[0][0] == godown
    assert osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is not null")[0][0] == 0
    assert osql("select coalesce(sum(quantity_delta_pieces), 0) from stock_movements")[0][0] == godown
    log = client.get(url, headers=H(client, world, "admin")).json()
    assert log["history"][0]["reason"] == "starting again after testing" and log["counts"]["invoices"] == 0

    r = client.post(url, headers=H(client, world, "admin"), json={**body, "password": PW, "godownStock": "ZERO"})
    assert r.status_code == 200, r.text
    assert n(osql, "stock_balances") == 0 and n(osql, "stock_movements") == 0 and n(osql, "data_reset_log") == 2


def test_only_the_chosen_parts_are_reset(client, world, agency, drinks):
    from tests.test_delivery_collection import osql
    inv = issued(client, world, [L(drinks["coca"], cases=1)])
    assert pay(client, world, inv, "10").status_code == 201
    url = f"{API}/settings/data-reset"

    def reset(*parts):
        r = client.post(url, headers=H(client, world, "admin"), json={"password": PW, "reason": "only some parts please", "godownStock": "KEEP", "parts": list(parts)})
        assert r.status_code == 200, r.text
        return r.json()["removed"]

    def godown():
        return osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is null")[0][0]

    def history_agrees():
        return osql("select coalesce(sum(quantity_delta_pieces), 0) from stock_movements")[0][0] == osql("select coalesce(sum(quantity_pieces), 0) from stock_balances")[0][0]

    bills, stock = n(osql, "invoices"), godown()
    assert bills > 0 and stock > 0
    reset("PAYMENTS")                                                   # money only: the bills stay and are unpaid again
    assert n(osql, "payments") == 0 and n(osql, "invoices") == bills and godown() == stock
    for part in ("CLOSINGS", "NOTIFICATIONS", "INWARD", "VEHICLE"):
        reset(part)
        assert n(osql, "invoices") == bills and godown() == stock, part
    reset("HISTORY")
    assert n(osql, "invoices") == bills and godown() == stock and history_agrees()
    before = n(osql, "stock_movements")
    reset("GODOWN")                                                     # only the godown count; the history says why
    assert godown() == 0 and n(osql, "invoices") == bills and n(osql, "stock_movements") > before and history_agrees()
    assert pay(client, world, inv, "10").status_code == 201
    removed = reset("SALES")                                            # bills take their money with them
    assert removed["parts"] == ["PAYMENTS", "SALES"] and n(osql, "invoices") == 0 and n(osql, "payments") == 0 and n(osql, "orders") == 0
    for bad in ([], ["USERS"], ["PRODUCTS", "SALES"]):
        r = client.post(url, headers=H(client, world, "admin"), json={"password": PW, "reason": "only some parts please", "godownStock": "KEEP", "parts": bad})
        assert r.status_code in (409, 422), (bad, r.text)
    assert client.get(url, headers=H(client, world, "admin")).json()["history"][0]["parts"] == ["PAYMENTS", "SALES"]
