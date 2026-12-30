"""Line sales: a salesman bills the extra stock on his own vehicle. Stock, money, duplicates, cancel and separation from dispatch."""
from decimal import Decimal

from tests.conftest import osql
from tests.test_dispatch import shop
from tests.test_invoices import agency  # noqa: F401  (fixture)
from tests.test_phase2 import API, H, bal
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (order preparation on, as in production)


def route_of(world):
    return osql("select route_id from customer_route_assignments where customer_id = :c", c=world.cust1)[0][0]


def setup(world, pieces=60, price="480.00"):
    product = world.new_product(price=price, per_case=12, half=6, quarter=3)
    vloc = osql("select id from stock_locations where vehicle_id = :v", v=world.vehicle)[0][0]
    world.stock(product, pieces, vloc)
    return product, vloc


def body(world, product, pieces, paid, customer=None, **extra):
    return {"vehicleId": str(world.vehicle), "customerId": str(customer) if customer else None, "items": [{"productId": str(product), "pieces": pieces}],
            "paid": paid, "method": "CASH" if float(paid) else None, **extra}


def post(client, world, payload, key):
    return client.post(f"{API}/line-sales", headers={**H(client, world, "salesman"), "Idempotency-Key": key}, json=payload)


def test_cash_customer_bill_takes_vehicle_stock_once_and_records_money(client, world, agency, flow_on):
    product, vloc = setup(world)
    s = H(client, world, "salesman")
    listed = client.get(f"{API}/line-sales/setup?vehicleId={world.vehicle}", headers=s)
    assert listed.status_code == 200, listed.text
    assert [p["available"] for p in listed.json()["products"] if p["productId"] == str(product)] == [60]
    assert not [x for x in listed.json()["shops"] if x["shopName"] == "Cash customer"]
    q = client.post(f"{API}/line-sales/quote", headers=s, json={"vehicleId": str(world.vehicle), "customerId": None, "items": [{"productId": str(product), "pieces": 14}]})
    assert q.status_code == 200, q.text
    assert Decimal(str(q.json()["total"])) == Decimal("560")
    # the salesman must see what he is billing: the line amount and subtotal, but still not how a discount is configured
    assert Decimal(str(q.json()["subtotal"])) == Decimal("560") and Decimal(str(q.json()["lines"][0]["amount"])) == Decimal("560")
    assert "discountType" not in q.json()
    r = post(client, world, body(world, product, 14, 560, buyerName="New person", buyerMobile="9876543210", expectedTotal=560), "line-sale-key-1")
    assert r.status_code == 201, r.text
    sale = r.json()
    assert Decimal(str(sale["subtotal"])) == Decimal("560") and Decimal(str(sale["items"][0]["amount"])) == Decimal("560")
    assert __import__("re").fullmatch(r"LS-20\d{6}-\d{5}", sale["saleNumber"]) and sale["buyerMobile"] == "9876543210" and sale["paymentStatus"] == "PENDING"
    assert bal(vloc, product) == 46
    again = post(client, world, body(world, product, 14, 560, buyerName="New person", buyerMobile="9876543210", expectedTotal=560), "line-sale-key-1")
    assert again.json()["id"] == sale["id"] and bal(vloc, product) == 46
    day = client.get(f"{API}/line-sales", headers=s).json()
    assert day["totals"]["bills"] >= 1 and any(x["id"] == sale["id"] for x in day["sales"])
    office = client.get(f"{API}/line-sales", headers=H(client, world, "office"))
    assert office.status_code == 200 and any(x["id"] == sale["id"] for x in office.json()["sales"])


def test_refusals_change_nothing(client, world, agency, flow_on):
    product, vloc = setup(world, pieces=10)
    assert post(client, world, body(world, product, 11, 440), "refuse-key-1").status_code == 409                     # more than on the vehicle
    assert post(client, world, body(world, product, 2, 50), "refuse-key-2").status_code in (400, 409)                # cash customer must pay in full
    assert post(client, world, body(world, product, 2, 80, expectedTotal=70), "refuse-key-3").status_code == 409    # price moved
    assert bal(vloc, product) == 10
    office = client.post(f"{API}/line-sales", headers={**H(client, world, "office"), "Idempotency-Key": "refuse-key-4"}, json=body(world, product, 1, 40))
    assert office.status_code == 403


def test_registered_shop_discount_credit_and_same_day_cancel(client, world, agency, flow_on):
    product, vloc = setup(world)
    cust = shop(world, "Line Shop", route_of(world), "9000000077")
    osql("update customers set discount_type = 'PERCENT', discount_value = 10 where id = :c returning id", c=cust)
    r = post(client, world, body(world, product, 12, 100, customer=cust, expectedTotal=432), "credit-key-1")
    assert r.status_code == 201, r.text
    sale = r.json()
    assert Decimal(str(sale["discount"])) == Decimal("48") and Decimal(str(sale["credit"])) == Decimal("332")
    owed = osql("select invoice_customer_outstanding(:c, null)", c=cust)[0][0]
    assert owed == Decimal("432")                                      # the cash counts after the office verifies it
    s = H(client, world, "salesman")
    c = client.post(f"{API}/line-sales/{sale['id']}/cancel", headers=s, json={"reason": "wrong quantity"})
    assert c.status_code == 200, c.text
    assert c.json()["cancelled"] is True and c.json()["paymentStatus"] == "REJECTED"
    assert bal(vloc, product) == 60 and osql("select invoice_customer_outstanding(:c, null)", c=cust)[0][0] == 0
    assert client.post(f"{API}/line-sales/{sale['id']}/cancel", headers=s, json={"reason": "again"}).status_code == 200
    assert bal(vloc, product) == 60


def test_line_sale_is_never_offered_for_dispatch(client, world, agency, flow_on):
    product, _ = setup(world)
    cust = shop(world, "No Dispatch Shop", route_of(world), "9000000078")
    assert post(client, world, body(world, product, 1, 0, customer=cust), "dispatch-key-1").status_code == 201
    r = client.get(f"{API}/dispatches/eligible-invoices?allRoutes=true", headers=H(client, world, "office"))
    assert r.status_code == 200, r.text
    assert "LS-" not in r.text
    # the invoice list can show line sales and hand-made bills apart
    hdr = H(client, world, "office")
    line = client.get(f"{API}/invoices?kind=LINE", headers=hdr).json()
    assert line["items"] and all(i["invoiceNumber"].startswith("LS-") for i in line["items"]) and line["total"] == len(line["items"])
    direct = client.get(f"{API}/invoices?kind=DIRECT&limit=200", headers=hdr).json()
    assert not any((i["invoiceNumber"] or "").startswith("LS-") or i["sourceType"] != "MANUAL" for i in direct["items"])
    assert client.get(f"{API}/invoices?kind=OTHER", headers=hdr).status_code == 422


def test_numbers_carry_the_full_date(client, world):
    from app.services import inventory as inv
    import re
    from sqlalchemy import text
    from app.core.db import session_factory
    with session_factory()() as db:
        pay = db.execute(text("select next_doc_number('PAYMENT')")).scalar_one()
        grn = inv._next(db, "seq_inward", "GRN")
    assert re.fullmatch(r"PAY-20\d{6}-\d{6}", pay), pay
    assert re.fullmatch(r"GRN-20\d{6}-\d{5}", grn), grn


def test_accepting_the_closing_confirms_cash_and_leaves_upi_for_the_office(client, world, agency, flow_on):
    product, vloc = setup(world)
    cash = post(client, world, body(world, product, 1, 40), "close-cash-1")
    upi = post(client, world, body(world, product, 1, 40, **{"reference": None}) | {"method": "UPI"}, "close-upi-1")
    assert cash.status_code == 201 and upi.status_code == 201, (cash.text, upi.text)
    assert cash.json()["paymentId"] and upi.json()["paymentId"]
    sm, office = H(client, world, "salesman"), H(client, world, "office")
    seen = client.get(f"{API}/closings/preview?vehicleId={world.vehicle}", headers=sm).json()
    lines = [{"productId": i["productId"], "actualPieces": bal(vloc, i["productId"])} for i in seen["products"]]
    sub = client.post(f"{API}/closings", headers=sm, json={"vehicleId": str(world.vehicle), "lines": lines})
    assert sub.status_code == 201, sub.text
    seen_money = client.get(f"{API}/closings/{sub.json()['id']}", headers=office).json()["money"]
    mine = {p["id"]: p for p in seen_money["payments"]}
    assert mine[cash.json()["paymentId"]]["method"] == "CASH" and mine[upi.json()["paymentId"]]["method"] == "UPI"
    assert float(seen_money["cash"]) == sum(float(p["amount"]) for p in mine.values() if p["method"] == "CASH") > 0
    assert client.post(f"{API}/closings/{sub.json()['id']}/review", headers=office, json={"approve": True}).status_code == 200
    state = lambda r: osql("select status::text from payments where id = :i", i=r.json()["paymentId"])[0][0]
    assert state(cash) == "CONFIRMED" and state(upi) == "PENDING"
    ack = client.post(f"{API}/payments/{upi.json()['paymentId']}/verify", headers=office)
    assert ack.status_code == 200, ack.text
    assert state(upi) == "CONFIRMED"
