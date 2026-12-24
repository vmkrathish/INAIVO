"""Security and regression audit of the Direct Route Sale (POST /sales): authorization, route and vehicle scope, server pricing, quantity validation, exactly-once stock
deduction (retry, duplicate key, concurrent duplicate key), consistency with invoice, delivery and closing, and the salesman's limits on office functions."""
import threading
import uuid

import pytest
from tests.conftest import hdr, login, osql
from tests.test_invoices import agency  # noqa: F401  (fixture)
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)
from tests.test_phase2 import API, H, bal, bill, key, load_vehicle, movements, stock_godown, unit
from tests.test_phase2 import INV as INVENTORY

I = f"{API}/invoices"


def _pieces(world):
    return [{"productId": str(world.product), "packagingOptionId": unit(world.product, "PIECE"), "quantity": 1}]


def _second_salesman(world, with_vehicle=True):
    """Another salesman with his OWN route and (optionally) vehicle. Returns (headers-login-phone, customer id on his route)."""
    s = uuid.uuid4().hex[:10]
    phone = "9" + str(int(s, 16))[:9].rjust(9, "1")
    uid = osql("insert into users (full_name, phone, password_hash, role, email) values ('Other Salesman', :p, (select password_hash from users where id = :a), 'SALESMAN', :e) returning id",
               p=phone, a=world.salesman, e=f"other.{s}@example.com")[0][0]
    route = osql("insert into routes (route_name, route_code) values (:n, :c) returning id", n=f"Other Route {s}", c=f"O{s}".upper()[:30])[0][0]
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=uid, r=route)
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 30)", c=world.cust2, r=route)
    if with_vehicle:
        veh = osql("insert into vehicles (registration_number, vehicle_name) values (:r, 'Other Vehicle') returning id", r=f"OT{s}")[0][0]
        osql("insert into stock_locations (name, location_type, vehicle_id) values (:n, 'VEHICLE', :v)", n=f"Other Vehicle {s}", v=veh)
        osql("insert into vehicle_assignments (vehicle_id, salesman_id, assigned_from) values (:v, :s, now() - interval '1 day')", v=veh, s=uid)
    return phone, uid


@pytest.mark.usefixtures("route_limits")
def test_only_a_salesman_can_sell_and_only_to_his_own_route_from_his_own_vehicle(client, world):
    stock_godown(client, world, 60)
    load_vehicle(client, world, 30)
    for who in ("admin", "office", "cust_user1", "cust_user2"):
        assert bill(client, world, who=who).status_code == 403, who
    assert client.post(f"{API}/sales", json={}).status_code == 401
    phone, uid = _second_salesman(world, with_vehicle=False)
    other = hdr(login(client, phone)["accessToken"])
    # an unassigned-vehicle salesman cannot sell, and cannot sell another salesman's customer or vehicle stock
    r = client.post(f"{API}/sales", headers={**other, "Idempotency-Key": key()}, json={"customerId": str(world.cust1), "items": _pieces(world)})
    assert r.status_code in (403, 404, 409) and bal(world.vloc, world.product) == 30
    r = client.post(f"{API}/sales", headers={**other, "Idempotency-Key": key()}, json={"customerId": str(world.cust2), "items": _pieces(world)})
    assert r.status_code == 409 and r.json()["code"] == "NO_VEHICLE" and bal(world.vloc, world.product) == 30      # his own customer, but no vehicle of his own
    # the first salesman: not another salesman's customer
    assert bill(client, world, customer=world.cust2).status_code in (403, 404)
    assert bal(world.vloc, world.product) == 30
    # he sells his own customer; the second salesman can neither see nor replay that sale
    k = key()
    ok = bill(client, world, k=k)
    assert ok.status_code == 201
    mine = client.get(f"{API}/sales", headers=H(client, world, "salesman")).json()["items"]
    theirs = client.get(f"{API}/sales", headers=other).json()["items"]
    assert any(x["id"] == ok.json()["id"] for x in mine) and all(x["id"] != ok.json()["id"] for x in theirs)
    assert client.get(f"{API}/orders/{ok.json()['id']}", headers=other).status_code in (403, 404)
    r = client.post(f"{API}/sales", headers={**other, "Idempotency-Key": k}, json={"customerId": str(world.cust2), "items": _pieces(world)})
    assert r.json().get("id") != ok.json()["id"] and bal(world.vloc, world.product) == 30 - 11     # a key is scoped to the salesman who used it


def test_quantities_are_validated_and_prices_are_never_taken_from_the_client(client, world):
    stock_godown(client, world, 60)
    load_vehicle(client, world, 30)
    sm = H(client, world, "salesman")
    prod, opt = str(world.product), unit(world.product, "PIECE")

    def post(items, **extra):
        return client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": key()}, json={"customerId": str(world.cust1), "items": items, **extra})
    for q in (0, -1, 1.5, "2", None, 1_000_001, True):
        assert post([{"productId": prod, "packagingOptionId": opt, "quantity": q}]).status_code == 422, q
    assert post([]).status_code == 422
    assert post([{"productId": prod, "packagingOptionId": opt, "quantity": 1}] * 2).status_code == 422                 # duplicate line
    assert post([{"productId": prod, "packagingOptionId": opt, "quantity": 1, "unitPrice": "0.01"}]).status_code == 422    # no client price
    assert post([{"productId": prod, "packagingOptionId": opt, "quantity": 1, "lineTotal": "0.01"}]).status_code == 422
    assert post([{"productId": prod, "packagingOptionId": opt, "quantity": 1}], grandTotal="1.00").status_code == 422
    assert post([{"productId": str(uuid.uuid4()), "packagingOptionId": opt, "quantity": 1}]).status_code == 400
    other_unit = unit(world.new_product(), "PIECE")
    assert post([{"productId": prod, "packagingOptionId": other_unit, "quantity": 1}]).status_code == 400              # a unit of another product
    assert client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": key()}, json={"customerId": "not-a-uuid", "items": _pieces(world)}).status_code == 422
    assert client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": "x" * 300}, json={"customerId": str(world.cust1), "items": _pieces(world)}).status_code in (400, 422)
    assert bal(world.vloc, world.product) == 30 and osql("select count(*) from orders where salesman_id = :s", s=world.salesman)[0][0] == 0   # nothing was sold by any of the above
    ok = post([{"productId": prod, "packagingOptionId": opt, "quantity": 3}])
    assert ok.status_code == 201
    assert osql("select unit_price, line_total from order_items where order_id = :o", o=ok.json()["id"])[0][1] == osql("select round(300.00 / 9 * 3, 2)")[0][0]   # the server's approved price
    # the salesman is never shown a value
    assert "grandTotal" not in client.get(f"{API}/sales", headers=sm).json()["items"][0]


def test_stock_leaves_the_vehicle_exactly_once_for_retries_and_concurrent_duplicate_keys(client, world):
    stock_godown(client, world, 60)
    load_vehicle(client, world, 30)
    sm = H(client, world, "salesman")
    k = key()
    body = {"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "PIECE"), "quantity": 4}]}
    res = [None] * 4
    gate = threading.Barrier(4)

    def go(i):
        gate.wait()
        res[i] = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=body)
    ts = [threading.Thread(target=go, args=(i,)) for i in range(4)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    codes = sorted(r.status_code for r in res)
    assert bal(world.vloc, world.product) == 26, codes                                                                  # deducted once, whatever the interleaving
    assert osql("select count(*) from orders where client_key = :k", k=k)[0][0] == 1 and len(movements(osql("select id from orders where client_key = :k", k=k)[0][0])) == 1
    assert codes == [200, 200, 200, 201], codes                                                                           # one business transaction; the others are replays of it
    assert sum(1 for r in res if r.headers.get("Idempotent-Replay") == "true") == 3
    assert len({r.json()["id"] for r in res}) == 1
    again = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=body)
    assert again.status_code == 200 and again.headers.get("Idempotent-Replay") == "true" and bal(world.vloc, world.product) == 26
    # the same key with a DIFFERENT request is a conflict (409): never the first sale's result, never a second sale
    other = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json={**body, "items": [{**body["items"][0], "quantity": 20}]})
    assert other.status_code == 409 and other.json()["code"] == "IDEMPOTENCY_KEY_REUSED" and bal(world.vloc, world.product) == 26


def test_a_sale_is_delivered_invoiced_and_closed_consistently(client, world, agency):
    stock_godown(client, world, 60)
    load_vehicle(client, world, 30)
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    sale = bill(client, world)
    assert sale.status_code == 201
    oid = sale.json()["id"]
    assert sale.json()["status"] == "DELIVERED" and bal(world.vloc, world.product) == 30 - 11
    # no second deduction by any later step: fulfil / cancel / reserve a delivered sale are refused and stock is untouched
    for path in ("fulfil", "cancel", "confirm"):
        r = client.post(f"{API}/orders/{oid}/{path}", headers={**off, "Idempotency-Key": key()}, json={"source": "GODOWN"})
        assert r.status_code in (400, 403, 404, 409, 422), (path, r.status_code)
    assert bal(world.vloc, world.product) == 19 and bal(world.godown, world.product) == 30
    assert movements(oid) == [("SALE_OUT", -11)]
    # one invoice, no stock effect
    inv = client.post(I, headers={**off, "Idempotency-Key": "audit-" + key()}, json={"orderId": oid})
    assert inv.status_code == 201 and inv.json()["orderNumber"]
    assert bal(world.vloc, world.product) == 19 and movements(oid) == [("SALE_OUT", -11)]
    # closing: the blind count is measured against the ledger after the sale
    prev = client.get(f"{API}/closings/preview", headers=sm).json()
    assert [p["productId"] for p in prev["products"]] == [str(world.product)]
    c = client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.product), "actualPieces": 19}]})
    assert c.status_code == 201 and c.json()["items"][0]["expectedPieces"] == 19 and c.json()["items"][0]["variancePieces"] == 0
    assert osql("select count(*) from stock_adjustments a join vehicle_closing_items i on i.adjustment_id = a.id where i.closing_id = :c", c=c.json()["id"])[0][0] == 0
    # the reconciliation still balances
    recon = client.get(f"{INVENTORY}/reconciliation", headers=H(client, world, "admin")).json()
    assert recon["ok"] is True or all(m["productId"] != str(world.product) for m in recon["mismatches"])


def test_a_salesman_cannot_use_the_office_and_admin_invoice_functions(client, world, agency):
    stock_godown(client, world, 60)
    load_vehicle(client, world, 30)
    sm = H(client, world, "salesman")
    oid = bill(client, world).json()["id"]
    off_inv = client.post(I, headers={**H(client, world, "office"), "Idempotency-Key": "aud-" + key()}, json={"orderId": oid}).json()["id"]
    attempts = [
        ("post", I, {"orderId": oid}), ("post", f"{I}/{off_inv}/issue", {}), ("post", f"{I}/{off_inv}/cancel", {"reason": "x"}), ("put", f"{I}/{off_inv}", {}),
        ("post", f"{I}/{off_inv}/payments", {"amount": "1.00", "method": "CASH"}), ("get", f"{I}/lookup/customers", None), ("get", f"{I}/lookup/products", None), ("get", f"{INVENTORY}/reconciliation", None), ("post", f"{I}/{off_inv}/reissue", {}),
        ("put", f"{API}/agency/profile", {"name": "Hacked"}), ("put", f"{API}/agency/logo", {}), ("get", f"{API}/audit-logs", None),
        ("post", f"{API}/users", {}), ("get", f"{API}/orders/reservations", None), ("post", f"{API}/orders/{oid}/fulfil", {"source": "GODOWN"}),
    ]
    for method, path, body in attempts:
        kw = {"headers": {**sm, "Idempotency-Key": key()}}
        if body is not None:
            kw["json"] = body
        r = getattr(client, method)(path, **kw)
        assert r.status_code in (403, 404, 405), (method, path, r.status_code, r.text[:120])
    assert osql("select status::text from invoices where id = :i", i=off_inv)[0][0] == "DRAFT"                      # nothing above changed the invoice
    assert "billRequest" not in client.get(f"{API}/openapi.json").text if client.get(f"{API}/openapi.json").status_code == 200 else True


def test_customer_requests_still_work_end_to_end(client, world):
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    cnt = client.get(f"{API}/requests/counts", headers=off)
    assert cnt.status_code == 200 and "customerRequestsPending" in cnt.json() and not any("bill" in k.lower() for k in cnt.json())
    assert client.get(f"{API}/requests/counts", headers=sm).status_code == 200
    assert client.get(f"{API}/requests/counts", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.get(f"{API}/customer-requests", headers=off).status_code == 200
    assert client.get(f"{API}/customer-requests", headers=sm).status_code == 200
    assert client.get(f"{API}/bill-requests", headers=off).status_code == 404 and client.post(f"{API}/bill-requests", headers=sm, json={}).status_code in (404, 405)


def _sale_body(world, qty=4, customer=None, notes=None, product=None, code="PIECE"):
    product = product or world.product
    return {"customerId": str(customer or world.cust1), "items": [{"productId": str(product), "packagingOptionId": unit(product, code), "quantity": qty}], **({"notes": notes} if notes else {})}


def test_idempotency_same_key_same_body_replays_and_any_difference_is_a_409(client, world):
    stock_godown(client, world, 80)
    load_vehicle(client, world, 40)
    sm = H(client, world, "salesman")
    k = key()
    first = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=_sale_body(world, notes="  first  "))
    assert first.status_code == 201
    oid = first.json()["id"]
    same = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=_sale_body(world, notes="first"))      # identical (a note's outer spaces do not matter)
    assert same.status_code == 200 and same.json()["id"] == oid and same.headers["Idempotent-Replay"] == "true" and same.json()["orderNumber"] == first.json()["orderNumber"]
    other_product = world.new_product()
    for label, body in (("quantity", _sale_body(world, qty=5, notes="first")), ("unit", _sale_body(world, code="CASE", notes="first")), ("note", _sale_body(world, notes="other")),
                        ("note removed", _sale_body(world)), ("product", _sale_body(world, product=other_product, notes="first")),
                        ("extra line", {**_sale_body(world, notes="first"), "items": _sale_body(world)["items"] + [{"productId": str(other_product), "packagingOptionId": unit(other_product, "PIECE"), "quantity": 1}]})):
        r = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=body)
        assert r.status_code == 409 and r.json()["code"] == "IDEMPOTENCY_KEY_REUSED", (label, r.status_code, r.text[:120])
    assert bal(world.vloc, world.product) == 36 and len(movements(oid)) == 1 and osql("select count(*) from orders where client_key = :k", k=k)[0][0] == 1
    # a different shop on the same key is a conflict too (checked before the route rule can mask it)
    assert client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=_sale_body(world, customer=world.cust2, notes="first")).status_code == 409
    assert bal(world.vloc, world.product) == 36


def test_idempotency_concurrent_identical_sales_make_one_sale_one_movement_and_one_invoice(client, world, agency):
    stock_godown(client, world, 80)
    load_vehicle(client, world, 40)
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    for _ in range(3):                                                                    # repeated rounds: the race must be closed, not merely rare
        k = key()
        res = [None] * 6
        gate = threading.Barrier(6)

        def go(i):
            gate.wait()
            res[i] = client.post(f"{API}/sales", headers={**sm, "Idempotency-Key": k}, json=_sale_body(world, qty=2))
        ts = [threading.Thread(target=go, args=(i,)) for i in range(6)]
        [t.start() for t in ts]
        [t.join() for t in ts]
        assert sorted(r.status_code for r in res) == [200] * 5 + [201], [r.status_code for r in res]
        oid = res[0].json()["id"]
        assert {r.json()["id"] for r in res} == {oid} and len(movements(oid)) == 1
    assert bal(world.vloc, world.product) == 40 - 3 * 2
    # the invoice for that sale: parallel issues with one key create one invoice and add no stock movement
    ik = "audit-inv-" + key()
    inv = [None] * 4
    gate2 = threading.Barrier(4)

    def mk(i):
        gate2.wait()
        inv[i] = client.post(I, headers={**off, "Idempotency-Key": ik}, json={"orderId": oid})
    ts = [threading.Thread(target=mk, args=(i,)) for i in range(4)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert all(r.status_code in (200, 201) for r in inv), [r.status_code for r in inv]
    assert len({r.json()["id"] for r in inv}) == 1 and osql("select count(*) from invoices where order_id = :o and status <> 'CANCELLED'", o=oid)[0][0] == 1
    assert bal(world.vloc, world.product) == 40 - 3 * 2 and len(movements(oid)) == 1


def test_idempotency_applies_to_customer_orders_and_staff_placed_orders_too(client, world, flow_on):
    from tests.test_phase2 import order
    stock_godown(client, world, 80)
    k = key()
    a = order(client, world, cases=2, k=k)
    assert a.status_code == 201
    b = order(client, world, cases=2, k=k)
    assert b.status_code == 200 and b.json()["id"] == a.json()["id"]
    c = order(client, world, cases=3, k=k)
    assert c.status_code == 409 and c.json()["code"] == "IDEMPOTENCY_KEY_REUSED"
    assert osql("select count(*) from orders where client_key = :k", k=k)[0][0] == 1
    # an order placed for a shop by staff (the common Create Bill path of the new workflow)
    off = H(client, world, "office")
    body = {"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}]}
    k2 = key()
    one = client.post(f"{API}/orders/for-customer", headers={**off, "Idempotency-Key": k2}, json=body)
    assert one.status_code == 201, one.text
    assert client.post(f"{API}/orders/for-customer", headers={**off, "Idempotency-Key": k2}, json=body).json()["id"] == one.json()["id"]
    diff = client.post(f"{API}/orders/for-customer", headers={**off, "Idempotency-Key": k2}, json={**body, "customerId": str(world.cust2)})
    assert diff.status_code == 409 and osql("select count(*) from orders where client_key = :k", k=k2)[0][0] == 1
