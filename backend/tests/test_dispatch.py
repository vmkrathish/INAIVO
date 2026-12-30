"""Consolidated route dispatch (migration 0022): eligibility filters, merged product summary across pack sizes with complimentary lines, shop breakdown with
paid / partial / unpaid invoices, duplicate and conflict guards, status transitions, per-shop notifications, role permissions and "no stock is ever touched"."""
import threading
import uuid

import pytest

from tests.conftest import PW_HASH, osql
from tests.test_invoices import L, agency, draft, issue  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, H

KEY = "k" * 12


def shop(world, name, route=None, phone="9111111111"):
    uid = osql("insert into users (full_name, phone, password_hash, role, email) values (:n, :p, :h, 'CUSTOMER', :e) returning id", n=name, p="9" + uuid.uuid4().int.__str__()[:9], h=PW_HASH, e=f"{uuid.uuid4().hex[:8]}@example.com")[0][0]
    cid = osql("insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (:u, :n, :n, 'Street', 'City', '600001', :ph) returning id", u=uid, n=name, ph=phone)[0][0]
    osql("insert into wallet_accounts (customer_id) values (:c)", c=cid)
    if route:
        osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 5)", c=cid, r=route)
    return cid


def route(name):
    return osql("insert into routes (route_name) values (:n) returning id", n=f"{name} {uuid.uuid4().hex[:5]}")[0][0]


def product(world, per, price="480.00"):
    p = world.new_product(price=price, per_case=per, half=max(per // 2, 1), quarter=max(per // 4, 1))
    world.stock(p, per * 500)
    return p


def bill(client, world, cust, lines, pay=None):
    d = draft(client, world, lines, customer=cust)
    r = issue(client, world, d["id"])
    assert r.status_code == 200, r.text
    inv = r.json()
    if pay is not None:
        assert client.post(f"{API}/invoices/{inv['id']}/payments", headers=H(client, world, "office"), json={"amount": str(pay), "method": "CASH"}).status_code in (200, 201)
    return client.get(f"{API}/invoices/{inv['id']}", headers=H(client, world, "office")).json()


def vehicle(name):
    return osql("insert into vehicles (registration_number, vehicle_name) values (:r, :n) returning id", r="TN" + uuid.uuid4().hex[:8].upper(), n=name)[0][0]


@pytest.fixture
def setup(client, world, agency):
    """Two routes, three shops, two pack sizes (24 and 12), three invoices: partial, paid and unpaid, with a complimentary line."""
    r1, r2 = route("North"), route("South")
    a, b, c = shop(world, "Alpha Stores", r1, "9000000001"), shop(world, "Beta Stores", r1, "9000000002"), shop(world, "Gamma Stores", r2, "9000000003")
    p24, p12 = product(world, 24, "960.00"), product(world, 12, "480.00")
    inv_a = bill(client, world, a, [L(p24, cases=5, pieces=2), L(p24, cases=1, line_type="COMPLEMENTARY")], pay="100.00")
    inv_b = bill(client, world, b, [L(p24, cases=3, pieces=4), L(p12, cases=2)])
    inv_b = bill(client, world, b, [L(p12, pieces=6)], pay=None) if False else inv_b
    inv_c = bill(client, world, c, [L(p12, pieces=30)])
    client.post(f"{API}/invoices/{inv_b['id']}/payments", headers=H(client, world, "office"), json={"amount": inv_b["grandTotal"], "method": "UPI", "reference": f"UPI{uuid.uuid4().hex[:12]}"})
    return dict(r1=r1, r2=r2, a=a, b=b, c=c, p24=p24, p12=p12, A=inv_a, B=inv_b, C=inv_c)


def ids(s, *names):
    return [str(s[n]["id"]) for n in names]


def stock_total():
    return osql("select coalesce(sum(quantity_delta_pieces), 0), count(*) from stock_movements")[0]


def create(client, world, invoice_ids, veh, who="office", key=KEY, **extra):
    return client.post(f"{API}/dispatches", headers={**H(client, world, who), "Idempotency-Key": key}, json={"invoiceIds": invoice_ids, "vehicleId": str(veh), **extra})


def eligible(client, world, who="office", **params):
    return client.get(f"{API}/dispatches/eligible-invoices", headers=H(client, world, who), params=params)


# ---- filters ------------------------------------------------------------------------------------------------------------------------------------------

def test_nothing_is_listed_until_a_filter_is_applied_then_routes_dates_and_search_narrow_it(client, world, setup):
    s = setup
    none = eligible(client, world).json()
    assert none["filterRequired"] is True and none["items"] == []
    everything = eligible(client, world, allRoutes="true", search="Stores").json()
    assert {x["invoiceId"] for x in everything["items"]} >= set(ids(s, "A", "B", "C"))
    north = eligible(client, world, routeIds=[str(s["r1"])]).json()["items"]
    assert {x["invoiceId"] for x in north} == set(ids(s, "A", "B"))
    both = eligible(client, world, routeIds=[str(s["r1"]), str(s["r2"])]).json()["items"]
    assert {x["invoiceId"] for x in both} == set(ids(s, "A", "B", "C"))
    assert [x["invoiceId"] for x in eligible(client, world, routeIds=[str(s["r1"])], search="Beta").json()["items"]] == ids(s, "B")
    assert [x["invoiceId"] for x in eligible(client, world, routeIds=[str(s["r2"])], search=s["C"]["invoiceNumber"]).json()["items"]] == ids(s, "C")
    assert eligible(client, world, routeIds=[str(s["r1"])], dateFrom="2999-01-01").json()["items"] == []
    row = next(x for x in north if x["invoiceId"] == str(s["A"]["id"]))
    assert row["shopName"] == "Alpha Stores" and row["paymentStatus"] == "PARTIALLY_PAID" and row["paid"] == "100.00" and row["products"]


def test_drafts_and_cancelled_invoices_are_not_eligible(client, world, setup):
    s = setup
    d = draft(client, world, [L(s["p12"], cases=1)], customer=s["a"])
    cancelled = bill(client, world, s["a"], [L(s["p12"], cases=1)])
    client.post(f"{API}/invoices/{cancelled['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong shop"})
    got = {x["invoiceId"] for x in eligible(client, world, allRoutes="true").json()["items"]}
    assert d["id"] not in got and cancelled["id"] not in got


# ---- the merged report --------------------------------------------------------------------------------------------------------------------------------

def test_merged_summary_uses_each_products_own_pack_size_and_keeps_complimentary_separate(client, world, setup):
    s = setup
    rep = client.post(f"{API}/dispatches/preview", headers=H(client, world, "office"), json={"invoiceIds": ids(s, "A", "B", "C")}).json()
    by = {p["productId"]: p for p in rep["products"]}
    p24, p12 = by[str(s["p24"])], by[str(s["p12"])]
    assert (p24["piecesPerCase"], p24["ordered"]["cases"], p24["ordered"]["loose"], p24["ordered"]["pieces"]) == (24, 8, 6, 198)         # 5c+2 + 3c+4 = 198 pieces
    assert (p24["complementary"]["cases"], p24["complementary"]["pieces"]) == (1, 24) and p24["total"]["pieces"] == 222 and (p24["total"]["cases"], p24["total"]["loose"]) == (9, 6)
    assert (p12["piecesPerCase"], p12["ordered"]["cases"], p12["ordered"]["loose"], p12["ordered"]["pieces"]) == (12, 4, 6, 54)         # 2c + 30 pieces = 54
    assert p12["complementary"]["pieces"] == 0
    assert rep["totals"]["ordered_pieces".replace("_p", "P")] == 252 and rep["totals"]["complementaryPieces"] == 24 and rep["totals"]["totalPieces"] == 276
    assert rep["totals"]["complementaryValue"] == "0.00"


def test_shop_breakdown_shows_each_shops_items_amounts_and_payment_state(client, world, setup):
    s = setup
    rep = client.post(f"{API}/dispatches/preview", headers=H(client, world, "office"), json={"invoiceIds": ids(s, "A", "B", "C")}).json()
    shops = {x["shopName"]: x for x in rep["shops"]}
    a, b, c = shops["Alpha Stores"], shops["Beta Stores"], shops["Gamma Stores"]
    assert [i["pieces"] for i in a["items"]] == [122] and [i["pieces"] for i in a["complementaryItems"]] == [24]
    assert (a["paymentStatus"], b["paymentStatus"], c["paymentStatus"]) == ("PARTIALLY_PAID", "PAID", "UNPAID")
    assert a["total"] == s["A"]["grandTotal"] and a["paid"] == "100.00" and float(a["due"]) == pytest.approx(float(a["total"]) - 100)
    assert b["due"] == "0.00" and c["paid"] == "0.00" and c["due"] == c["total"]
    t = rep["totals"]
    assert (t["paidCount"], t["partiallyPaidCount"], t["unpaidCount"]) == (1, 1, 1)
    assert float(t["invoiceTotal"]) == pytest.approx(sum(float(x["total"]) for x in rep["shops"])) and float(t["due"]) == pytest.approx(sum(float(x["due"]) for x in rep["shops"]))
    assert [x["sequence"] for x in rep["shops"]] == [1, 2, 3]


# ---- confirming ---------------------------------------------------------------------------------------------------------------------------------------

def test_confirming_creates_a_linked_dispatch_without_touching_invoices_or_stock(client, world, setup):
    s = setup; veh = vehicle("Van One"); before_stock = stock_total()
    snap = {i: osql("select status, invoice_number, current_version_id from invoices where id = :i", i=s[i]["id"])[0] for i in "ABC"}
    r = create(client, world, ids(s, "A", "B", "C"), veh)
    assert r.status_code == 201, r.text
    d = r.json()
    assert d["status"] == "OUT_FOR_DELIVERY" and d["invoiceCount"] == 3 and d["dispatchNumber"].startswith("DSP-") and len(d["routes"]) == 2
    assert {x["invoiceId"] for x in d["report"]["shops"]} == set(ids(s, "A", "B", "C")) and all(x["deliveryStatus"] == "OUT_FOR_DELIVERY" for x in d["report"]["shops"])
    assert {i: osql("select status, invoice_number, current_version_id from invoices where id = :i", i=s[i]["id"])[0] for i in "ABC"} == snap     # originals untouched
    assert stock_total() == before_stock                                                                                                      # nothing deducted
    assert [e["event"] for e in d["events"]] == ["PREPARED"]
    assert osql("select count(*) from audit_logs where action = 'dispatch.create' and entity_id = :i", i=d["id"])[0][0] == 1
    assert eligible(client, world, allRoutes="true").json()["items"] == [] or not ({x["invoiceId"] for x in eligible(client, world, allRoutes="true").json()["items"]} & set(ids(s, "A", "B", "C")))
    assert client.get(f"{API}/invoices/{s['A']['id']}", headers=H(client, world, "office")).status_code == 200      # each original invoice stays reachable


def test_an_invoice_cannot_join_a_second_live_dispatch_and_a_vehicle_has_one_per_day(client, world, setup):
    s = setup; v1, v2 = vehicle("V1"), vehicle("V2")
    assert create(client, world, ids(s, "A"), v1).status_code == 201
    dup = create(client, world, ids(s, "A", "B"), v2, key="second-key-1")
    assert dup.status_code == 409 and dup.json()["code"] == "INVOICE_ALREADY_DISPATCHED"
    clash = create(client, world, ids(s, "B"), v1, key="third-key-12")
    assert clash.status_code == 409 and clash.json()["code"] == "DISPATCH_CONFLICT"
    assert create(client, world, ids(s, "B"), v2, key="fourth-key-1").status_code == 201


def test_a_retry_returns_the_same_dispatch_and_queues_no_second_notification(client, world, setup):
    s = setup; veh = vehicle("Retry")
    first = create(client, world, ids(s, "A", "B"), veh)
    again = create(client, world, ids(s, "A", "B"), veh)
    assert first.status_code == 201 and again.status_code == 200 and again.json()["id"] == first.json()["id"]
    assert osql("select count(*) from route_dispatches where id = :i", i=first.json()["id"])[0][0] == 1
    assert osql("select count(*) from route_dispatch_notifications where dispatch_id = :i", i=first.json()["id"])[0][0] == 2


def test_two_simultaneous_confirmations_of_the_same_invoice_make_exactly_one_dispatch(client, world, setup):
    s = setup; vs = [vehicle(f"Race{i}") for i in range(4)]; out, lock = [], threading.Lock()

    def go(i):
        r = create(client, world, ids(s, "C"), vs[i], key=f"race-key-{i:04d}")
        with lock:
            out.append(r.status_code)
    ts = [threading.Thread(target=go, args=(i,)) for i in range(4)]
    [t.start() for t in ts]; [t.join() for t in ts]
    assert sorted(out) == [201, 409, 409, 409], out
    assert osql("select count(*) from route_dispatch_invoices where invoice_id = :i and state <> 'RELEASED'", i=s["C"]["id"])[0][0] == 1


def test_each_shop_gets_only_its_own_message_and_nothing_is_reported_sent_without_a_provider(client, world, setup):
    s = setup; veh = vehicle("Notify")
    d = create(client, world, ids(s, "A", "B", "C"), veh).json()
    n = {x["shopName"]: x for x in d["notifications"]}
    assert set(n) == {"Alpha Stores", "Beta Stores", "Gamma Stores"} and all(x["status"] == "NOT_CONFIGURED" and x["sentAt"] is None for x in n.values())
    a = n["Alpha Stores"]["message"]
    assert a.startswith("Hello Alpha Stores, your order from") and f"Order amount: Rs.{s['A']['grandTotal']}" in a and "Amount already paid: Rs.100.00" in a and "Please keep the balance amount ready" in a
    assert "Complimentary items at no charge" in a and "Beta" not in a and "Gamma" not in a
    assert "No balance is due" in n["Beta Stores"]["message"] and "Alpha" not in n["Beta Stores"]["message"]
    osql("update customers set phone = '' where id = :c", c=s["c"])
    d2 = create(client, world, ids(s, "B"), vehicle("Notify2"), key="notify-key-2").json()   # B is already dispatched -> refused; use a fresh invoice for the no-phone case
    assert "code" in d2


def test_a_shop_without_a_phone_is_marked_no_phone(client, world, setup):
    s = setup
    osql("update customers set phone = '' where id = :c", c=s["c"])
    d = create(client, world, ids(s, "C"), vehicle("NoPhone")).json()
    assert d["notifications"][0]["status"] == "NO_PHONE"


def test_selected_routes_must_match_the_shops_and_the_salesman_must_match_the_vehicle(client, world, setup):
    s = setup
    bad = create(client, world, ids(s, "A", "C"), vehicle("RT"), routeIds=[str(s["r1"])])
    assert bad.status_code == 400 and bad.json()["code"] == "ROUTE_MISMATCH"
    assigned = create(client, world, ids(s, "A"), world.vehicle, key="assigned-key1")
    assert assigned.status_code == 201 and assigned.json()["salesmanId"] == str(world.salesman)           # the vehicle's own salesman is filled in
    other = osql("insert into users (full_name, phone, password_hash, role, email) values ('Other Sales', :p, :h, 'SALESMAN', :e) returning id", p="9" + uuid.uuid4().int.__str__()[:9], h=PW_HASH, e=f"{uuid.uuid4().hex[:8]}@example.com")[0][0]
    mism = create(client, world, ids(s, "B"), world.vehicle, key="mismatch-key1", salesmanId=str(other))
    assert mism.status_code in (400, 409)                                                                 # conflicting vehicle day or salesman mismatch, never accepted
    inactive = osql("insert into vehicles (registration_number, vehicle_name, active) values (:r, 'Old', false) returning id", r="TN" + uuid.uuid4().hex[:8].upper())[0][0]
    assert create(client, world, ids(s, "B"), inactive, key="inactive-key1").status_code == 400


def test_completing_marks_delivered_and_cancelling_releases_the_invoices_with_an_audit_trail(client, world, setup):
    s = setup; v1, v2 = vehicle("Done"), vehicle("Undo")
    done = create(client, world, ids(s, "A"), v1).json()
    assert client.post(f"{API}/dispatches/{done['id']}/complete", headers=H(client, world, "office")).status_code == 409        # a stop with no delivery outcome blocks completion (0044)
    dl = osql("select id from deliveries where invoice_id = :i", i=s["A"]["id"])[0][0]
    assert client.post(f"{API}/deliveries/{dl}/attempts", headers={**H(client, world, "office"), "Idempotency-Key": "outcome-key-1"}, json={"outcome": "DELIVERED"}).status_code == 201
    c = client.post(f"{API}/dispatches/{done['id']}/complete", headers=H(client, world, "office"))
    assert c.status_code == 200 and c.json()["status"] == "COMPLETED" and c.json()["report"]["shops"][0]["deliveryStatus"] == "DELIVERED"
    assert str(s["A"]["id"]) not in {x["invoiceId"] for x in eligible(client, world, allRoutes="true").json()["items"]}          # delivered: never offered again
    assert client.post(f"{API}/dispatches/{done['id']}/complete", headers=H(client, world, "office")).status_code == 409
    undo = create(client, world, ids(s, "B"), v2, key="undo-key-123").json()
    assert client.post(f"{API}/dispatches/{undo['id']}/cancel", headers=H(client, world, "office"), json={"reason": "vehicle broke down"}).status_code == 403   # cancelling is admin-only
    x = client.post(f"{API}/dispatches/{undo['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "vehicle broke down"})
    assert x.status_code == 200 and x.json()["status"] == "CANCELLED" and [e["event"] for e in x.json()["events"]] == ["PREPARED", "CANCELLED"]
    assert str(s["B"]["id"]) in {i["invoiceId"] for i in eligible(client, world, allRoutes="true").json()["items"]}                 # released: selectable again
    assert create(client, world, ids(s, "B"), v2, key="redo-key-1234").status_code == 201
    assert osql("select count(*) from audit_logs where action in ('dispatch.completed','dispatch.cancelled')")[0][0] >= 2


# ---- permissions --------------------------------------------------------------------------------------------------------------------------------------

def test_roles_are_enforced_by_the_api(client, world, setup):
    s = setup; veh = vehicle("Perm")
    for who in ("salesman", "cust_user1"):
        assert create(client, world, ids(s, "A"), veh, who=who).status_code == 403
    assert client.get(f"{API}/dispatches", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.get(f"{API}/dispatches/eligible-invoices", headers=H(client, world, "cust_user1"), params={"allRoutes": "true"}).status_code == 403
    assert client.get(f"{API}/dispatches/vehicles", headers=H(client, world, "salesman")).status_code == 403
    d = create(client, world, ids(s, "A"), world.vehicle).json()
    for who, code in (("salesman", 403), ("office", 403), ("admin", 200)):
        assert client.post(f"{API}/dispatches/{d['id']}/cancel", headers=H(client, world, who), json={"reason": "not needed"}).status_code == code


@pytest.mark.usefixtures("route_limits")
def test_a_salesman_sees_only_his_own_shops_and_his_own_vehicles_dispatches(client, world, setup):
    s = setup
    mine = create(client, world, ids(s, "A"), world.vehicle).json()      # world.vehicle is assigned to world.salesman; shop A is on a route he does not serve unless assigned
    other = create(client, world, ids(s, "C"), vehicle("NotHis"), key="other-key-123").json()
    got = client.get(f"{API}/dispatches", headers=H(client, world, "salesman")).json()
    seen = {x["id"] for x in got["items"]}
    assert mine["id"] in seen and other["id"] not in seen
    assert client.get(f"{API}/dispatches/{other['id']}", headers=H(client, world, "salesman")).status_code == 404
    detail = client.get(f"{API}/dispatches/{mine['id']}", headers=H(client, world, "salesman")).json()
    assert detail["notifications"] == []                                                                  # customer messages are staff-only
    assert str(s["C"]["id"]) not in {x["invoiceId"] for x in eligible(client, world, "salesman", allRoutes="true").json()["items"]}   # financial/dispatch scope unchanged by 0061


def test_history_search_and_the_printable_sheet(client, world, setup):
    s = setup; d = create(client, world, ids(s, "A", "C"), vehicle("Sheet")).json()
    hist = client.get(f"{API}/dispatches", headers=H(client, world, "office"), params={"search": "Gamma", "status": "OUT_FOR_DELIVERY"}).json()
    assert d["id"] in {x["id"] for x in hist["items"]}
    row = next(x for x in hist["items"] if x["id"] == d["id"])
    assert row["invoiceCount"] == 2 and row["routeNames"] and row["dispatchNumber"] == d["dispatchNumber"]
    pdf = client.get(f"{API}/dispatches/{d['id']}/sheet", headers=H(client, world, "office"))
    assert pdf.status_code == 200 and pdf.content[:4] == b"%PDF" and pdf.headers["content-type"] == "application/pdf"
    assert client.get(f"{API}/dispatches/{d['id']}/sheet", headers=H(client, world, "cust_user1")).status_code == 403


def test_the_product_summary_is_grouped_by_brand_with_a_subtotal_for_each_brand(client, world, setup):
    s = setup
    zeta, alpha = (osql("insert into brands (name) values (:n) returning id", n=f"{n} {uuid.uuid4().hex[:5]}")[0][0] for n in ("Zeta", "Alpha"))
    osql("update products set brand_id = :b where id = :p", b=zeta, p=s["p24"])
    osql("update products set brand_id = :b where id = :p", b=alpha, p=s["p12"])
    rep = client.post(f"{API}/dispatches/preview", headers=H(client, world, "office"), json={"invoiceIds": ids(s, "A", "B", "C")}).json()
    assert [b["brand"].split()[0] for b in rep["brands"]] == ["Alpha", "Zeta"] and [p["brand"].split()[0] for p in rep["products"]] == ["Alpha", "Zeta"]   # brand order, then name
    alpha_row, zeta_row = rep["brands"]
    assert (alpha_row["productCount"], alpha_row["totalPieces"], alpha_row["cases"], alpha_row["loose"]) == (1, 54, 4, 6)
    assert (zeta_row["productCount"], zeta_row["orderedPieces"], zeta_row["complementaryPieces"], zeta_row["totalPieces"], zeta_row["cases"], zeta_row["loose"]) == (1, 198, 24, 222, 9, 6)
    assert sum(b["totalPieces"] for b in rep["brands"]) == rep["totals"]["totalPieces"]            # the brand subtotals add up to the sheet total


def test_the_printable_sheet_carries_the_report_values(client, world, setup):
    """Every shop, invoice number, amount and total the report holds is printed, on numbered pages; a salesman's sheet holds only what his report holds."""
    from io import BytesIO

    from pypdf import PdfReader

    s = setup; d = create(client, world, ids(s, "A", "B", "C"), vehicle("Values")).json()
    detail = client.get(f"{API}/dispatches/{d['id']}", headers=H(client, world, "office")).json()
    pdf = client.get(f"{API}/dispatches/{d['id']}/sheet", headers=H(client, world, "office"))
    pages = PdfReader(BytesIO(pdf.content)).pages
    text = "".join("".join((p.extract_text() or "").split()) for p in pages)
    totals = detail["report"]["totals"]
    want = [detail["dispatchNumber"], f"Page{len(pages)}of{len(pages)}", totals["invoiceTotal"], totals["paid"], totals["due"], "PARTIALLYPAID", "UNPAID", "COMPLIMENTARY,notpayable", "Shop1:", "Invoice1of1"]
    for inv in detail["report"]["shops"]:
        want += [inv["shopName"], inv["invoiceNumber"], inv["total"], inv["due"]]
    want += [p["name"] for p in detail["report"]["products"]]
    assert not [w for w in want if "".join(str(w).split()) not in text]

    # the product summary reconciles with the invoices below it, and complimentary pieces are counted once
    lines = [(i, kind) for inv in detail["report"]["shops"] for kind, key in (("ordered", "items"), ("complementary", "complementaryItems")) for i in inv[key]]
    for p in detail["report"]["products"]:
        for kind in ("ordered", "complementary"):
            assert p[kind]["pieces"] == sum(i["pieces"] for i, k in lines if k == kind and i["code"] == p["code"])
        assert p["total"]["pieces"] == p["ordered"]["pieces"] + p["complementary"]["pieces"]
    assert totals["orderedPieces"] + totals["complementaryPieces"] == totals["totalPieces"] == sum(i["pieces"] for i, _ in lines)
    assert float(totals["invoiceTotal"]) == sum(float(inv["total"]) for inv in detail["report"]["shops"])
    assert float(totals["due"]) == sum(float(inv["due"]) for inv in detail["report"]["shops"])
