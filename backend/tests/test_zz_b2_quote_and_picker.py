"""B2 backend support for the Create Bill screen: the server quote (prices, default discount, final amount; creates nothing), the customer picker that also finds a customer by ID, and the
default discount snapshot shown on an order. Test database only."""
import uuid
from decimal import Decimal

from tests.conftest import osql
from tests.test_zz_b1_common_order_path import body, create, stock_state
from tests.test_zz_p1_order_preparation_api import get, post
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)


def quote(client, world, who, customer=None, **kw):
    return post(client, world, who, "/orders/quote", body(world, customer, **kw))


def set_default(world, typ, val):
    osql("update customers set discount_type = :t, discount_value = :v where id = :c", t=typ, v=val, c=world.cust1)


def test_a_quote_prices_on_the_server_and_creates_nothing(client, world, flow_on):
    world.stock(world.product, 500)
    set_default(world, None, 0)
    before, orders_before = stock_state(world), osql("select count(*) from orders")[0][0]
    invoices_before = osql("select count(*) from invoices")[0][0]
    for who, customer in (("cust_user1", None), ("salesman", world.cust1), ("office", world.cust1), ("admin", world.cust1)):
        r = quote(client, world, who, customer, cases=3)
        assert r.status_code == 200, (who, r.text)
        q = r.json()
        assert Decimal(q["subtotal"]) > 0 and q["unpricedLines"] == 0 and q["productCount"] == 1 and q["totalPieces"] > 0
        assert q["discount"]["state"] == "NONE" and Decimal(q["finalAmount"]) == Decimal(q["subtotal"]).quantize(Decimal("1"))
    assert stock_state(world) == before and osql("select count(*) from orders")[0][0] == orders_before
    assert osql("select count(*) from invoices")[0][0] == invoices_before        # a quote makes no invoice or draft


def test_the_quote_equals_what_the_order_will_be(client, world, flow_on):
    world.stock(world.product, 500)
    q = quote(client, world, "office", world.cust1, cases=4).json()
    o = create(client, world, "office", world.cust1, cases=4).json()
    assert Decimal(q["subtotal"]) == Decimal(o["grandTotal"])
    assert [Decimal(line["lineTotal"]) for line in q["lines"]] == [Decimal(i["lineTotal"]) for i in o["items"]]


def test_client_prices_are_ignored_by_the_quote(client, world, flow_on):
    world.stock(world.product, 500)
    honest = quote(client, world, "office", world.cust1).json()
    forged = post(client, world, "office", "/orders/quote", {**body(world, world.cust1), "unitPrice": "0.01", "subtotal": "1"})
    assert forged.status_code in (200, 422)
    if forged.status_code == 200:
        assert forged.json()["subtotal"] == honest["subtotal"]


def test_the_default_discount_is_previewed_for_every_role_that_may_see_the_customer(client, world, flow_on):
    world.stock(world.product, 500)
    set_default(world, "PERCENT", 10)
    for who, customer in (("cust_user1", None), ("office", world.cust1), ("admin", world.cust1), ("salesman", world.cust1)):
        q = quote(client, world, who, customer, cases=2).json()
        d = q["discount"]
        assert d["state"] in ("DEFAULT_APPLIES", "UNKNOWN"), (who, d)
        if who == "salesman":
            assert set(d) == {"state", "amount"}, d                                      # the amount, never the customer's discount configuration (type, value)
        if d["state"] == "DEFAULT_APPLIES":
            assert Decimal(d["amount"]) == Decimal(q["subtotal"]) / 10
            assert who == "salesman" or d["type"] == "PERCENT"
            assert Decimal(q["finalAmount"]) == (Decimal(q["subtotal"]) - Decimal(d["amount"])).quantize(Decimal("1"))
    assert quote(client, world, "office", world.cust1).json()["discount"]["state"] == "DEFAULT_APPLIES"
    assert quote(client, world, "cust_user1").json()["discount"]["state"] == "DEFAULT_APPLIES"
    set_default(world, "FIXED", 25)
    d = quote(client, world, "admin", world.cust1, cases=2).json()["discount"]
    assert d["type"] == "FIXED" and Decimal(d["amount"]) == Decimal("25")


def test_a_quote_has_the_same_rules_as_an_order(client, world, flow_on):
    world.stock(world.product, 500)
    assert quote(client, world, "cust_user1", world.cust1).status_code == 403
    assert post(client, world, "office", "/orders/quote", body(world)).status_code == 400
    assert quote(client, world, "salesman", uuid.uuid4()).status_code in (400, 403, 404)
    assert client.post("/api/v1/orders/quote", json=body(world, world.cust1)).status_code == 401


def test_staff_quotes_are_off_while_the_flow_is_off_but_customers_are_not(client, world):
    world.stock(world.product, 500)
    r = quote(client, world, "office", world.cust1)
    assert r.status_code == 409 and r.json()["code"] == "FEATURE_OFF"
    assert quote(client, world, "cust_user1").status_code == 200


def test_the_picker_finds_a_customer_by_id_shop_owner_or_phone(client, world, flow_on):
    import random
    import uuid
    # The shared test database holds many customers called "Test Shop One", so this customer gets values no other row has, and gets its own back afterwards.
    old = osql("select shop_name, owner_name, phone from customers where id = :c", c=world.cust1)[0]
    tag = uuid.uuid4().hex[:8]
    shop, owner, phone = f"B2 Shop {tag}", f"B2 Owner {tag}", "9" + "".join(random.choice("0123456789") for _ in range(9))
    osql("update customers set shop_name = :s, owner_name = :o, phone = :p where id = :c", s=shop, o=owner, p=phone, c=world.cust1)
    try:
        code = osql("select customer_code from customers where id = :c", c=world.cust1)[0][0]
        for who in ("office", "admin", "salesman"):
            for term in (code, shop, owner, phone):
                r = get(client, world, who, "/orders/customer-picker", search=term)
                assert r.status_code == 200, (who, term, r.text)
                hit = [c for c in r.json() if c["id"] == str(world.cust1)]
                assert hit and hit[0]["customerCode"] == code, (who, term)
        assert get(client, world, "cust_user1", "/orders/customer-picker", search=code).status_code == 403
    finally:
        osql("update customers set shop_name = :s, owner_name = :o, phone = :p where id = :c", s=old[0], o=old[1], p=old[2], c=world.cust1)


def test_the_default_discount_snapshot_on_an_order_is_staff_only(client, world, flow_on):
    world.stock(world.product, 500)
    set_default(world, "PERCENT", 12)
    oid = create(client, world, "salesman", world.cust1).json()["id"]
    set_default(world, None, 0)
    d = get(client, world, "office", f"/orders/{oid}").json()
    assert (d["defaultDiscountType"], Decimal(d["defaultDiscountValue"])) == ("PERCENT", Decimal("12"))      # staff see what the order was created with
    for who in ("salesman", "cust_user1"):                                                                        # the configuration itself is never shown to them
        d = get(client, world, who, f"/orders/{oid}").json()
        assert "defaultDiscountType" not in d and "defaultDiscountValue" not in d, who


def test_the_salesman_sees_exactly_the_three_quote_figures_and_nothing_else_is_released():
    import json

    from app.security.redact import redact_body
    payload = json.dumps({"subtotal": "9", "lineTotal": "9", "amount": "1", "grandTotal": "9", "pieceMrp": "5", "caseMrp": "5", "creditLimit": "9", "taxAmount": "1", "finalAmount": "8"}).encode()
    on_quote = json.loads(redact_body(payload, "/api/v1/orders/quote"))
    assert set(on_quote) == {"subtotal", "lineTotal", "amount", "finalAmount"}
    elsewhere = json.loads(redact_body(payload, "/api/v1/orders"))
    assert "subtotal" not in elsewhere and "lineTotal" not in elsewhere and "amount" not in elsewhere and "grandTotal" not in elsewhere
    assert "subtotal" not in json.loads(redact_body(payload, "/api/v1/orders/quote/extra"))
