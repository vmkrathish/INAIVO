"""Phase 2 on the disposable test database: salesman sales (A), customer orders and reservations (B), cancellation (C), fulfilment (D), partial fulfilment (E),
customer returns (F), damaged returns (G), daily closing (H), concurrency and security (I). Nothing here touches Supabase."""
import threading
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, hdr, login, osql, run

INV = "/api/v1/inventory"
API = "/api/v1"


def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def bal(location, product):
    return int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p", l=location, p=product)[0][0])


def unit(product, code):
    return str(osql("select id from product_packaging_options where product_id = :p and unit_code = :c", p=product, c=code)[0][0])


def key():
    return uuid.uuid4().hex


def stock_row(client, world):
    """This product's row in the godown stock list. Every test adds products with the same name, so a long-lived test database holds hundreds of equal-named rows
    and a single page (200 rows, ordered by name) may not contain this one: read the pages until it turns up."""
    offset = 0
    while True:
        page = client.get(f"{INV}/stock", params={"limit": 500, "offset": offset}, headers=H(client, world, "office")).json()
        for x in page["items"]:
            if x["productId"] == str(world.product):
                return x
        offset += 500
        assert offset < page["total"], "the product is not in the godown stock list"


def stock_godown(client, world, pieces, product=None):
    product = product or world.product
    cases, loose = divmod(pieces, 9)
    r = client.post(f"{INV}/inwards", headers=H(client, world, "office"), json={"items": [{"productId": str(product), "cases": cases, "loose": loose, "unitCost": 20}]})
    assert r.status_code == 201, r.text
    d = client.post(f"{INV}/inwards/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert d.status_code == 200, d.text


def load_vehicle(client, world, pieces, product=None):
    product = product or world.product
    cases, loose = divmod(pieces, 9)
    r = client.post(f"{INV}/loads", headers=H(client, world, "admin"), json={"vehicleId": str(world.vehicle), "direction": "LOAD", "items": [{"productId": str(product), "cases": cases, "loose": loose}]})
    assert r.status_code == 201 and r.json()["status"] == "APPROVED", r.text


def order(client, world, who="cust_user1", cases=2, k=None, product=None):
    product = product or world.product
    return client.post(f"{API}/orders", headers={**H(client, world, who), "Idempotency-Key": k or key()},
                       json={"items": [{"productId": str(product), "packagingOptionId": unit(product, "CASE"), "quantity": cases}]})


def confirm(client, world, oid, who="office"):
    return client.post(f"{API}/orders/{oid}/confirm", headers=H(client, world, who), json={})


def fulfil(client, world, oid, k=None, who="office", body=None):
    return client.post(f"{API}/orders/{oid}/fulfil", headers={**H(client, world, who), "Idempotency-Key": k or key()}, json=body or {"source": "GODOWN"})


def movements(ref_id, mtype=None):
    return osql("select movement_type, quantity_delta_pieces from stock_movements where reference_id = :r" + (" and movement_type = :t" if mtype else ""), r=ref_id, t=mtype)


# ---- Scenario A: salesman sale (a bill request the office approves and posts) -----------------------------------------------------------------------------------

def bill(client, world, items=None, customer=None, k=None, who="salesman"):
    body = {"customerId": str(customer or world.cust1), "items": items or [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1},
                                                                            {"productId": str(world.product), "packagingOptionId": unit(world.product, "PIECE"), "quantity": 2}]}
    return client.post(f"{API}/bill-requests", headers={**H(client, world, who), **({"Idempotency-Key": k} if k else {})}, json=body)


def bill_to_sale(client, world, items=None, customer=None):
    """Salesman drafts and submits, office approves and posts: the only way a field sale reaches the ledger. Returns the posted request."""
    r = bill(client, world, items, customer)
    assert r.status_code == 201, r.text
    rid = r.json()["id"]
    assert client.post(f"{API}/bill-requests/{rid}/submit", headers=H(client, world, "salesman")).status_code == 200
    assert client.post(f"{API}/bill-requests/{rid}/approve", headers=H(client, world, "office"), json={}).status_code == 200
    p = client.post(f"{API}/bill-requests/{rid}/post", headers=H(client, world, "office"))
    assert p.status_code == 200, p.text
    return p.json()


def test_a_salesman_sale_deducts_the_vehicle_once_and_never_the_godown(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    sm = H(client, world, "salesman")
    k = key()
    r = bill(client, world, k=k)
    assert r.status_code == 201, r.text
    rid = r.json()["id"]
    assert r.json()["status"] == "DRAFT" and r.json()["editable"] is True and r.json()["orderId"] is None
    assert bal(world.vloc, world.product) == 40 and osql("select count(*) from invoices where order_id is not null and customer_id = :c", c=world.cust1)[0][0] == 0
    again = bill(client, world, k=k)                                                                      # a retry of the same action
    assert again.status_code == 200 and again.json()["replayed"] is True and again.json()["id"] == rid
    assert client.post(f"{API}/bill-requests/{rid}/submit", headers=sm).status_code == 200
    assert bal(world.vloc, world.product) == 40                                                           # submitted: still nothing deducted
    assert client.post(f"{API}/bill-requests/{rid}/approve", headers=H(client, world, "office"), json={}).status_code == 200
    assert bal(world.vloc, world.product) == 40                                                           # approved: still nothing deducted
    posted = client.post(f"{API}/bill-requests/{rid}/post", headers=H(client, world, "office"))
    assert posted.status_code == 200 and posted.json()["status"] == "FULFILLED", posted.text
    oid = posted.json()["orderId"]
    assert bal(world.vloc, world.product) == 40 - 11 and bal(world.godown, world.product) == 60           # vehicle only: the godown is untouched
    assert movements(oid) == [("SALE_OUT", -11)]
    sale = client.get(f"{API}/orders/{oid}", headers=H(client, world, "office")).json()
    assert sale["orderType"] == "FIELD_SALE" and sale["status"] == "DELIVERED" and sale["grandTotal"] == "366.67"   # 300.00 case + 66.67 for two pieces, each line rounded once
    again = client.post(f"{API}/bill-requests/{rid}/post", headers=H(client, world, "office"))            # posting twice can never deduct twice
    assert again.status_code == 200 and again.json()["orderId"] == oid and bal(world.vloc, world.product) == 29 and len(movements(oid)) == 1

    over = bill(client, world, items=[{"productId": str(world.product), "packagingOptionId": unit(world.product, "PIECE"), "quantity": 500}])
    assert over.status_code == 409 and over.json()["code"] == "INSUFFICIENT_STOCK" and bal(world.vloc, world.product) == 29
    elsewhere = bill(client, world, customer=world.cust2)
    assert elsewhere.status_code in (403, 404) and bal(world.vloc, world.product) == 29                 # not on this salesman's route
    forged = client.post(f"{API}/bill-requests", headers=sm, json={"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"),
                                                                                                       "quantity": 1, "unitPrice": "1.00"}]})
    assert forged.status_code == 422                                                                   # the client can never name a price

    mine = client.get(f"{API}/sales", headers=sm).json()
    assert any(x["id"] == oid for x in mine["items"]) and "grandTotal" not in mine["items"][0]          # the salesman sees his sale, never its value
    dash = client.get(f"{API}/sales/dashboard", headers=sm).json()
    assert dash["today"]["sales"] >= 1 and dash["stock"]["pieces"] == 29 and dash["vehicle"]["id"] == str(world.vehicle) and "total" not in dash["today"]


def test_a_sale_needs_an_assigned_active_vehicle_and_approved_price(client, world):
    stock_godown(client, world, 20)
    load_vehicle(client, world, 18)
    unpriced = world.new_product(approved=False)
    r = bill(client, world, items=[{"productId": str(unpriced), "packagingOptionId": unit(unpriced, "PIECE"), "quantity": 1}])
    assert r.status_code == 400                                                                         # not an approved product, so it cannot be sold
    osql("update vehicle_assignments set assigned_to = now() where vehicle_id = :v", v=world.vehicle)
    r2 = bill(client, world, items=[{"productId": str(world.product), "packagingOptionId": unit(world.product, "PIECE"), "quantity": 1}])
    assert r2.status_code == 409 and r2.json()["code"] == "NO_VEHICLE"


# ---- Scenario B: customer order and reservation ----------------------------------------------------------------------------------------------------------------

def test_b_order_reserves_at_confirmation_and_availability_reflects_it(client, world):
    stock_godown(client, world, 20)
    k = key()
    r = order(client, world, cases=2, k=k)                                                              # 18 pieces
    assert r.status_code == 201, r.text
    o = r.json()
    assert o["status"] == "SUBMITTED" and o["grandTotal"] == "600.00" and o["items"][0]["quantityPieces"] == 18
    assert osql("select count(*) from stock_reservations where order_id = :o", o=o["id"])[0][0] == 0   # placing an order holds nothing
    dup = order(client, world, cases=2, k=k)
    assert dup.status_code == 200 and dup.json()["replayed"] is True and dup.json()["id"] == o["id"]
    assert osql("select count(*) from orders where client_key = :k", k=k)[0][0] == 1

    c = confirm(client, world, o["id"])
    assert c.status_code == 200 and c.json()["status"] == "CONFIRMED", c.text
    res = osql("select reserved_pieces, status from stock_reservations where order_id = :o", o=o["id"])
    assert [(int(x[0]), x[1]) for x in res] == [(18, "ACTIVE")]
    assert bal(world.godown, world.product) == 20                                                       # reserving never moves stock
    row = stock_row(client, world)
    assert (row["totalPieces"], row["reservedPieces"], row["availablePieces"]) == (20, 18, 2)
    second = order(client, world, who="cust_user2", cases=1)                                            # only 2 pieces are unreserved
    assert second.status_code == 201
    cf = confirm(client, world, second.json()["id"])
    assert cf.status_code == 409 and cf.json()["code"] == "INSUFFICIENT_STOCK"
    assert client.get(f"{API}/orders/{second.json()['id']}", headers=H(client, world, "office")).json()["status"] == "SUBMITTED"
    assert client.get(f"{API}/orders/{o['id']}", headers=H(client, world, "cust_user2")).status_code == 404   # other customers cannot see it
    seen = client.get(f"{API}/orders/{o['id']}", headers=H(client, world, "cust_user1")).json()
    assert "reservationEvents" in seen and seen["reservationEvents"] == [] and "reservedPieces" not in seen["items"][0]   # internals are staff-only
    avail = client.get(f"{INV}/availability", headers=H(client, world, "cust_user1")).json()
    assert next(a for a in avail if a["productId"] == str(world.product))["status"] == "AVAILABLE"


def test_b_out_of_stock_products_cannot_be_ordered(client, world):
    r = order(client, world, cases=1)
    assert r.status_code == 409 and r.json()["code"] == "OUT_OF_STOCK"


def test_b_pricing_comes_from_approved_prices_only(client, world):
    stock_godown(client, world, 20)
    unpriced = world.new_product(approved=False)
    assert order(client, world, product=unpriced).status_code == 400
    forged = client.post(f"{API}/orders", headers={**H(client, world, "cust_user1"), "Idempotency-Key": key()},
                         json={"items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1, "unitPrice": "1"}]})
    assert forged.status_code == 422


# ---- Scenario C: cancellation --------------------------------------------------------------------------------------------------------------------------------------

def test_c_cancel_releases_the_reservation_exactly_once(client, world):
    stock_godown(client, world, 20)
    o = order(client, world, cases=2).json()
    mine = H(client, world, "cust_user1")
    ok = client.post(f"{API}/orders/{o['id']}/cancel", headers=mine, json={})
    assert ok.status_code == 200 and ok.json()["status"] == "CANCELLED"                                 # a customer may cancel before confirmation

    o2 = order(client, world, cases=2).json()
    confirm(client, world, o2["id"])
    assert client.post(f"{API}/orders/{o2['id']}/cancel", headers=mine, json={}).status_code == 409    # after confirmation the agency decides
    assert client.post(f"{API}/orders/{o2['id']}/cancel", headers=H(client, world, "office"), json={}).status_code == 400   # staff must give a reason
    done = client.post(f"{API}/orders/{o2['id']}/cancel", headers=H(client, world, "office"), json={"reason": "customer asked"})
    assert done.status_code == 200 and done.json()["status"] == "CANCELLED"
    assert osql("select status, released_pieces from stock_reservations where order_id = :o", o=o2["id"])[0] == ("RELEASED", 18)
    again = client.post(f"{API}/orders/{o2['id']}/cancel", headers=H(client, world, "office"), json={"reason": "again"})
    assert again.status_code == 409
    assert osql("select count(*) from stock_reservation_events where order_id = :o and event = 'RELEASED'", o=o2["id"])[0][0] == 1
    row = stock_row(client, world)
    assert (row["totalPieces"], row["reservedPieces"], row["availablePieces"]) == (20, 0, 20)           # stock is available to others again
    assert confirm(client, world, o2["id"]).status_code == 409                                          # a cancelled order cannot be revived
    assert client.post(f"{API}/orders/{o2['id']}/cancel", headers=H(client, world, "salesman"), json={"reason": "x"}).status_code == 403


# ---- Scenario D: fulfilment ------------------------------------------------------------------------------------------------------------------------------------------

def test_d_fulfilment_converts_the_reservation_into_one_deduction(client, world):
    stock_godown(client, world, 30)
    o = order(client, world, cases=2).json()
    confirm(client, world, o["id"])
    k = key()
    f = fulfil(client, world, o["id"], k=k)
    assert f.status_code == 200 and f.json()["status"] == "DELIVERED", f.text
    assert bal(world.godown, world.product) == 12
    assert osql("select status, consumed_pieces from stock_reservations where order_id = :o", o=o["id"])[0] == ("CONSUMED", 18)
    fid = osql("select id from order_fulfilments where order_id = :o", o=o["id"])[0][0]
    assert movements(fid) == [("SALE_ORDER_OUT", -18)]
    replay = fulfil(client, world, o["id"], k=k)
    assert replay.status_code == 200 and replay.json()["replayed"] is True and bal(world.godown, world.product) == 12
    other = fulfil(client, world, o["id"], k=key())
    assert other.status_code == 409 and bal(world.godown, world.product) == 12                         # a delivered order cannot be delivered again
    assert fulfil(client, world, o["id"], who="salesman").status_code == 403
    assert fulfil(client, world, o["id"], who="cust_user1").status_code == 403


def test_d_invoice_never_moves_stock_and_refuses_without_tax_setup(client, world):
    profile = {"legalName": "Test Legal Name", "displayName": "Test Agency", "gstin": "33ABCDE1234F1Z5", "addressLine1": "1 Test Street", "city": "Test City", "state": "Tamil Nadu",
               "postalCode": "600001", "phone": "9000000000", "email": "agency@example.com", "invoicePrefix": "SRS", "ownerName": "Test Owner", "district": "Salem"}
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=profile).status_code == 200
    stock_godown(client, world, 30)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    osql("update agency_profile set tax_enabled = true where id = 1")
    blocked = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office"))
    assert blocked.status_code == 409 and "tax" in blocked.json()["message"].lower()                     # no GST/HSN is invented
    assert osql("select count(*) from invoices where order_id = :o", o=o["id"])[0][0] == 0
    osql("update agency_profile set tax_enabled = false where id = 1")
    before = bal(world.godown, world.product)
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office"))
    assert inv.status_code == 200 and inv.json()["status"] == "INVOICED" and inv.json()["invoice"]["invoiceNumber"].startswith("SRS-")
    assert bal(world.godown, world.product) == before                                                   # generating an invoice deducts nothing
    assert client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office")).status_code == 409
    assert osql("select grand_total from invoice_versions v join invoices i on i.id = v.invoice_id where i.order_id = :o", o=o["id"])[0][0] == 300
    assert fulfil(client, world, o["id"]).json()["status"] == "DELIVERED" and bal(world.godown, world.product) == before - 9
    osql("update agency_profile set tax_enabled = true where id = 1")


# ---- Scenario E: partial fulfilment ------------------------------------------------------------------------------------------------------------------------------------

def test_e_partial_fulfilment_and_vehicle_source(client, world):
    stock_godown(client, world, 40)
    load_vehicle(client, world, 9)
    o = order(client, world, cases=2).json()
    confirm(client, world, o["id"])
    item = o["items"][0]["id"]
    p1 = fulfil(client, world, o["id"], body={"source": "GODOWN", "lines": [{"orderItemId": item, "pieces": 10}]})
    assert p1.status_code == 200 and p1.json()["status"] == "PARTIALLY_DELIVERED" and p1.json()["items"][0]["fulfilledPieces"] == 10
    g = bal(world.godown, world.product)
    assert osql("select status, consumed_pieces from stock_reservations where order_id = :o", o=o["id"])[0] == ("ACTIVE", 10)
    too_much = fulfil(client, world, o["id"], body={"source": "GODOWN", "lines": [{"orderItemId": item, "pieces": 9}]})
    assert too_much.status_code == 400 and bal(world.godown, world.product) == g                        # only 8 pieces remain on the line
    p2 = fulfil(client, world, o["id"], body={"source": "VEHICLE", "vehicleId": str(world.vehicle)})   # the rest from the vehicle: reservation released, vehicle deducted
    assert p2.status_code == 200 and p2.json()["status"] == "DELIVERED", p2.text
    assert bal(world.vloc, world.product) == 1 and bal(world.godown, world.product) == g
    assert osql("select released_pieces, consumed_pieces, status from stock_reservations where order_id = :o", o=o["id"])[0] == (8, 10, "CONSUMED")
    total_out = osql("select -sum(quantity_delta_pieces) from stock_movements where movement_type = 'SALE_ORDER_OUT' and reference_id in (select id from order_fulfilments where order_id = :o)", o=o["id"])[0][0]
    assert int(total_out) == 18                                                                         # exactly the ordered quantity was deducted, once


# ---- Scenario F: customer return ---------------------------------------------------------------------------------------------------------------------------------------

def delivered_order(client, world, cases=2):
    o = order(client, world, cases=cases).json()
    assert confirm(client, world, o["id"]).status_code == 200
    assert fulfil(client, world, o["id"]).status_code == 200
    return o


def request_return(client, world, oid, pieces=5, who="cust_user1"):
    return client.post(f"{API}/returns", headers=H(client, world, who), json={"orderId": oid, "reason": "wrong item", "items": [{"productId": str(world.product), "quantityPieces": pieces}]})


def test_f_customer_return_restocks_once(client, world):
    stock_godown(client, world, 40)
    o = delivered_order(client, world)
    g = bal(world.godown, world.product)
    assert request_return(client, world, o["id"], 19).status_code == 409                                 # only 18 pieces were delivered
    pending = order(client, world, cases=1).json()
    assert request_return(client, world, pending["id"], 1).status_code == 409                            # an undelivered order has nothing to return
    assert request_return(client, world, o["id"], 5, who="cust_user2").status_code == 404                # someone else's order
    r = request_return(client, world, o["id"], 5)
    assert r.status_code == 201, r.text
    ret = r.json()
    assert ret["status"] == "REQUESTED" and bal(world.godown, world.product) == g                        # a request moves nothing
    elig = client.get(f"{API}/returns/eligible", params={"orderId": o["id"]}, headers=H(client, world, "cust_user1")).json()
    assert elig[0]["eligiblePieces"] == 13
    item = ret["items"][0]["id"]
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "cust_user1"), json={"decisions": [{"itemId": item, "outcome": "RESTOCK"}]}).status_code == 403
    done = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": item, "outcome": "RESTOCK"}]})
    assert done.status_code == 200 and done.json()["status"] == "COMPLETED", done.text
    assert bal(world.godown, world.product) == g + 5
    assert movements(item) == [("RETURN_IN", 5)]
    again = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": item, "outcome": "RESTOCK"}]})
    assert again.status_code == 409 and bal(world.godown, world.product) == g + 5                       # never posted twice
    assert client.get(f"{API}/returns/{ret['id']}", headers=H(client, world, "cust_user2")).status_code == 404


def test_f_a_rejected_return_posts_nothing_and_needs_a_reason(client, world):
    stock_godown(client, world, 40)
    o = delivered_order(client, world)
    g = bal(world.godown, world.product)
    ret = request_return(client, world, o["id"], 4).json()
    d = [{"itemId": ret["items"][0]["id"], "outcome": "REJECTED"}]
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": d}).status_code == 400
    ok = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": d, "note": "not our product"})
    assert ok.status_code == 200 and ok.json()["status"] == "REJECTED" and bal(world.godown, world.product) == g
    assert request_return(client, world, o["id"], 18).status_code == 201                                  # a rejected return frees the quantity again


# ---- Scenario G: damaged return ------------------------------------------------------------------------------------------------------------------------------------------

def test_g_damaged_return_is_admin_only_and_never_becomes_sellable(client, world):
    stock_godown(client, world, 40)
    o = delivered_order(client, world)
    g = bal(world.godown, world.product)
    ret = request_return(client, world, o["id"], 3).json()
    item = ret["items"][0]["id"]
    dmg = [{"itemId": item, "outcome": "DAMAGED"}]
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": dmg}).status_code == 403
    assert bal(world.godown, world.product) == g
    ok = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "admin"), json={"decisions": dmg})
    assert ok.status_code == 200 and ok.json()["status"] == "COMPLETED", ok.text
    assert sorted(movements(item)) == [("DAMAGE_WRITE_OFF", -3), ("RETURN_IN", 3)]                       # received, then written off: net zero sellable stock
    assert bal(world.godown, world.product) == g


def test_g_pending_inspection_posts_later_and_only_once(client, world):
    stock_godown(client, world, 40)
    o = delivered_order(client, world)
    g = bal(world.godown, world.product)
    ret = request_return(client, world, o["id"], 6).json()
    item = ret["items"][0]["id"]
    pend = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": item, "outcome": "PENDING_INSPECTION"}]})
    assert pend.status_code == 200 and pend.json()["status"] == "APPROVED" and pend.json()["pendingInspection"] == 1
    assert bal(world.godown, world.product) == g and movements(item) == []
    fin = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": item, "outcome": "RESTOCK", "approvedPieces": 4}]})
    assert fin.status_code == 200 and fin.json()["status"] == "COMPLETED" and bal(world.godown, world.product) == g + 4
    assert fin.json()["items"][0]["approvedQuantityPieces"] == 4
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": item, "outcome": "RESTOCK"}]}).status_code == 409


def test_g_vehicle_to_godown_return_uses_the_load_workflow(client, world):
    stock_godown(client, world, 30)
    load_vehicle(client, world, 18)
    un = client.post(f"{INV}/loads", headers=H(client, world, "admin"), json={"vehicleId": str(world.vehicle), "direction": "UNLOAD", "items": [{"productId": str(world.product), "cases": 0, "loose": 7}]})
    assert un.status_code == 201 and un.json()["status"] == "APPROVED"
    assert bal(world.vloc, world.product) == 11 and bal(world.godown, world.product) == 19


# ---- Scenario H: daily closing -----------------------------------------------------------------------------------------------------------------------------------------------

def test_h_closing_expected_comes_from_the_ledger_and_only_admin_approval_posts(client, world):
    stock_godown(client, world, 40)
    load_vehicle(client, world, 18)
    sm = H(client, world, "salesman")
    prev = client.get(f"{API}/closings/preview", headers=sm).json()
    assert prev["vehicle"]["id"] == str(world.vehicle) and [p["productId"] for p in prev["products"]] == [str(world.product)]
    assert all("expectedPieces" not in p and "totalPieces" not in p for p in prev["products"])           # a blind count
    assert client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.product), "actualPieces": 15, "expectedPieces": 18}]}).status_code == 422
    assert client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.new_product()), "actualPieces": 1}]}).status_code == 400   # the vehicle's own product was not counted
    sub = client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.product), "actualPieces": 16}], "notes": "two cases short"})
    assert sub.status_code == 201, sub.text
    c = sub.json()
    assert c["status"] == "SUBMITTED" and c["items"][0]["expectedPieces"] == 18 and c["items"][0]["actualPieces"] == 16 and c["items"][0]["variancePieces"] == -2
    assert bal(world.vloc, world.product) == 18                                                            # submitting changes nothing
    assert client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.product), "actualPieces": 18}]}).status_code == 409     # one per vehicle per day
    assert client.post(f"{API}/closings/{c['id']}/review", headers=sm, json={"approve": True}).status_code == 403

    rv = client.post(f"{API}/closings/{c['id']}/review", headers=H(client, world, "office"), json={"approve": True})
    assert rv.status_code == 200 and rv.json()["status"] == "REVIEWED" and rv.json()["stage"] == "AWAITING_ADMIN"
    assert bal(world.vloc, world.product) == 18                                                            # office verification does not move stock
    adj = osql("select a.id, a.kind, a.quantity_pieces, a.status from vehicle_closing_items i join stock_adjustments a on a.id = i.adjustment_id where i.closing_id = :c", c=c["id"])
    assert [(a[1], int(a[2]), a[3]) for a in adj] == [("SHORTAGE", 2, "PENDING")]
    assert client.post(f"{API}/closings/{c['id']}/review", headers=H(client, world, "office"), json={"approve": True}).status_code == 409
    ap = client.post(f"{INV}/adjustments/{adj[0][0]}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert ap.status_code == 200
    assert bal(world.vloc, world.product) == 16                                                            # the ledger moves only now
    assert client.get(f"{API}/closings/{c['id']}", headers=sm).json()["stage"] == "CLOSED"


def test_h_a_closing_sent_back_can_be_recounted(client, world):
    stock_godown(client, world, 40)
    load_vehicle(client, world, 18)
    sm = H(client, world, "salesman")
    c = client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.product), "actualPieces": 10}]}).json()
    assert client.post(f"{API}/closings/{c['id']}/review", headers=H(client, world, "office"), json={"approve": False}).status_code == 400   # a reason is required
    back = client.post(f"{API}/closings/{c['id']}/review", headers=H(client, world, "office"), json={"approve": False, "note": "recount please"})
    assert back.status_code == 200 and back.json()["stage"] == "SENT_BACK"
    assert osql("select count(*) from stock_adjustments where reason like :r", r=f"%{c['closingNumber']}%")[0][0] == 0
    ok = client.post(f"{API}/closings", headers=sm, json={"lines": [{"productId": str(world.product), "actualPieces": 18}]})
    assert ok.status_code == 201 and ok.json()["items"][0]["variancePieces"] == 0
    done = client.post(f"{API}/closings/{ok.json()['id']}/review", headers=H(client, world, "admin"), json={"approve": True})
    assert done.json()["stage"] == "CLOSED" and osql("select count(*) from stock_adjustments where reason like :r", r=f"%{ok.json()['closingNumber']}%")[0][0] == 0


# ---- Scenario I: concurrency and security ------------------------------------------------------------------------------------------------------------------------------------

def _race(fn, n=2):
    out, errs = [None] * n, [None] * n
    barrier = threading.Barrier(n)

    def work(i):
        barrier.wait()
        try:
            out[i] = fn(i)
        except DBAPIError as e:
            errs[i] = getattr(getattr(e, "orig", None), "sqlstate", None) or str(e)
    ts = [threading.Thread(target=work, args=(i,)) for i in range(n)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    return out, errs


def test_i_two_confirmations_cannot_reserve_the_same_pieces(client, world):
    stock_godown(client, world, 10)
    a = order(client, world, who="cust_user1", cases=1).json()
    b = order(client, world, who="cust_user2", cases=1).json()
    osql("update orders set status = 'SUBMITTED' where id in (:a, :b)", a=a["id"], b=b["id"])

    def confirm_sql(i):
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            run(c, "select order_confirm(:o, null)", o=(a, b)[i]["id"])
            return True
    out, errs = _race(confirm_sql)
    assert sorted(bool(x) for x in out) == [False, True] and "23514" in [e for e in errs if e]           # exactly one wins; the other is refused as insufficient
    active = osql("select coalesce(sum(reserved_pieces - consumed_pieces - released_pieces), 0) from stock_reservations where status = 'ACTIVE' and product_id = :p", p=world.product)[0][0]
    assert int(active) == 9 and bal(world.godown, world.product) == 10


def test_i_parallel_fulfilment_with_one_key_deducts_once(client, world):
    stock_godown(client, world, 30)
    o = order(client, world, cases=2).json()
    confirm(client, world, o["id"])
    k = key()
    item = o["items"][0]["id"]

    def go(i):
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            return run(c, "select order_fulfil(:o, :k, 'GODOWN', null, cast(:l as jsonb))", o=o["id"], k=k, l='[{"orderItemId": "%s", "pieces": 18}]' % item)[0][0]
    out, errs = _race(go, 3)
    done = [x for x in out if x]
    assert len(set(done)) == 1 and bal(world.godown, world.product) == 12                                # three callers, one fulfilment, one deduction
    assert osql("select count(*) from order_fulfilments where order_id = :o", o=o["id"])[0][0] == 1


def test_i_parallel_sales_with_one_key_deduct_once(client, world):
    stock_godown(client, world, 30)
    load_vehicle(client, world, 18)
    k = key()
    lines = '[{"productId": "%s", "packagingOptionId": "%s", "quantity": 9, "pieces": 9, "unitPrice": "33.3333", "lineTotal": "300.00", "name": "n", "code": "c"}]' % (world.product, unit(world.product, "PIECE"))

    def go(i):
        with app_conn(user_id=world.salesman, role="SALESMAN", commit=True) as c:
            return run(c, "select sale_post(:k, :c, :n, cast(:l as jsonb), null)", k=k, c=world.cust1, n="SAL-" + uuid.uuid4().hex[:10], l=lines)[0][0]
    out, errs = _race(go, 3)
    assert bal(world.vloc, world.product) == 9 and osql("select count(*) from orders where client_key = :k", k=k)[0][0] == 1


def test_i_nothing_can_write_stock_around_the_functions(client, world):
    stock_godown(client, world, 30)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    for who, role in ((world.office, "OFFICE_STAFF"), (world.admin, "ADMIN")):
        for mtype in ("SALE_OUT", "SALE_ORDER_OUT", "RETURN_IN"):
            with pytest.raises(DBAPIError):
                with app_conn(user_id=who, role=role, commit=True) as c:
                    run(c, "insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) values (:p, :l, :t, -1, 'X', :u)",
                        p=world.product, l=world.godown, t=mtype, u=who)
    with pytest.raises(DBAPIError):                                                                      # reservations are not editable by the app
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            run(c, "update stock_reservations set released_pieces = reserved_pieces where order_id = :o", o=o["id"])
    assert osql("select released_pieces from stock_reservations where order_id = :o", o=o["id"])[0][0] == 0
    for who, role, fn, args in ((world.cust_user1, "CUSTOMER", "order_confirm(:o, null)", {"o": o["id"]}), (world.salesman, "SALESMAN", "order_confirm(:o, null)", {"o": o["id"]}),
                                (world.office, "OFFICE_STAFF", "sale_post('k12345678', :c, 'S-1', '[]', null)", {"c": world.cust1})):
        with pytest.raises(DBAPIError) as e:
            with app_conn(user_id=who, role=role, commit=True) as c:
                run(c, f"select {fn}", **args)
        assert getattr(e.value.orig, "sqlstate", None) == "42501"


def test_i_reserved_stock_cannot_be_loaded_or_written_off(client, world):
    stock_godown(client, world, 20)
    o = order(client, world, cases=2).json()
    confirm(client, world, o["id"])                                                                      # 18 of 20 reserved
    r = client.post(f"{INV}/loads", headers=H(client, world, "admin"), json={"vehicleId": str(world.vehicle), "direction": "LOAD", "items": [{"productId": str(world.product), "cases": 0, "loose": 5}]})
    assert r.status_code in (409, 201)
    if r.status_code == 201:
        assert r.json()["status"] != "APPROVED"
    assert bal(world.godown, world.product) == 20 and bal(world.vloc, world.product) == 0
    adj = client.post(f"{INV}/adjustments", headers=H(client, world, "office"), json={"locationId": str(world.godown), "productId": str(world.product), "kind": "DAMAGE", "cases": 0, "loose": 5, "reason": "broken"})
    assert adj.status_code in (201, 409)
    if adj.status_code == 201:
        d = client.post(f"{INV}/adjustments/{adj.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
        assert d.status_code == 409 and bal(world.godown, world.product) == 20


def test_i_role_boundaries_on_the_new_endpoints(client, world):
    for who in ("cust_user1", "salesman"):
        assert client.get(f"{API}/orders/reservations", headers=H(client, world, who)).status_code == 403
    assert client.get(f"{API}/closings", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.post(f"{API}/orders", headers={**H(client, world, "office"), "Idempotency-Key": key()}, json={"items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}]}).status_code == 403
    assert bill(client, world, who="cust_user1").status_code == 403 and bill(client, world, who="office").status_code == 403   # only a salesman raises a bill request
    assert client.post(f"{API}/orders", headers=H(client, world, "cust_user1"), json={"items": []}).status_code in (400, 422)       # the key is mandatory
    assert client.get(f"{API}/orders").status_code == 401
    recon = client.get(f"{INV}/reconciliation", headers=H(client, world, "admin")).json()
    assert recon["ok"] is True or all(m["productId"] != str(world.product) for m in recon["mismatches"])


# ---- Phase 1 regression found during the Phase 2 browser walkthrough ----------------------------------------------------------------------------------------

def test_phase1_inward_and_load_lists_return_integer_totals(client, world):
    """The Stock Inward and Vehicle Load lists once returned totalPieces as a string (a SQL sum is numeric), which the web contract rejects: the page showed an error as soon as one record existed."""
    stock_godown(client, world, 50)
    load_vehicle(client, world, 18)
    for path in ("/inwards", "/loads"):
        r = client.get(f"{INV}{path}", headers=H(client, world, "admin"))
        assert r.status_code == 200 and r.json()["items"], r.text
        assert all(type(i["totalPieces"]) is int and type(i["itemCount"]) is int for i in r.json()["items"]), r.json()["items"][0]
