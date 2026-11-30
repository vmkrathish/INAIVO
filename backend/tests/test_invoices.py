"""Invoice management (migration 0015) on the disposable test database: calculations, numbering, drafts, issue, immutability, tax readiness, cancellation and
re-issue, payments, PDF + storage, secure share links, role / customer isolation and the order / bill-request integration. Nothing here touches Supabase."""
import hashlib
import pathlib
import re
import shutil
import subprocess
import tempfile
import threading
import uuid
from decimal import Decimal as D
from urllib.parse import quote_plus

import pytest
from sqlalchemy.exc import DBAPIError

from app.domain.invoice_calc import amount_in_words, format_qty, line_amount, money, totals
from app.main import app
from app.storage.supabase import get_storage
from tests.conftest import app_conn, hdr, login, osql, run
from tests.fake_storage import Fake
from tests.test_phase2 import API, H, bal, bill_to_sale, confirm, load_vehicle, order, stock_godown, unit

PROFILE = {"legalName": "SRS Agencies", "displayName": "SRS Agencies", "gstin": "33BBUPK9981Q1ZC", "addressLine1": "Vayakkadu", "addressLine2": "Mavelipalayam", "city": "Sankagiri",
           "state": "Tamil Nadu", "postalCode": "637301", "phone": "9865882977", "email": "srsagenciesandco@gmail.com", "invoicePrefix": "INV", "ownerName": "Test Owner", "district": "Salem"}
DECL = "I/We certify that the goods mentioned above are warranted to be of the nature and quality described."


@pytest.fixture
def fake():
    f = Fake()
    app.dependency_overrides[get_storage] = lambda: f.storage
    yield f
    app.dependency_overrides.pop(get_storage, None)


@pytest.fixture
def agency(client, world):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    osql("update agency_profile set tax_enabled = false, upi_id = 'kumarsrs2977@oksbi', upi_payee_name = 'Kumar', fssai_number = null, logo_file_id = null, invoice_declaration = :d where id = 1", d=DECL)
    osql("update products set hsn_code = null where hsn_code like 'TEST%'")
    osql("delete from hsn_tax_codes where hsn_code like 'TEST%'")
    return PROFILE


@pytest.fixture
def drinks(world):
    """Reference-invoice style products: 24 pieces per case, 910 per case (test data only)."""
    out = {n: world.new_product(price="910.00", per_case=24, half=12, quarter=6) for n in ("coca", "fanta", "sprite", "bisleri")}
    for pid in out.values():
        world.stock(pid, 24000)   # a manual bill is checked against the godown, so these tests start with plenty
    return out


def L(product, cases=0, pieces=0, rate=None, line_type="ORDERED", order_item=None):
    d = {"productId": str(product), "cases": cases, "pieces": pieces, "lineType": line_type}
    if rate is not None:
        d["ratePerCase"] = str(rate)
    if order_item:
        d["orderItemId"] = str(order_item)
    return d


def draft(client, world, lines, who="office", customer=None, **extra):
    r = client.post(f"{API}/invoices", headers=H(client, world, who), json={"customerId": str(customer or world.cust1), "lines": lines, **extra})
    assert r.status_code == 201, r.text
    return r.json()


def issue(client, world, iid, who="office"):
    return client.post(f"{API}/invoices/{iid}/issue", headers=H(client, world, who))


def get(client, world, iid, who="office"):
    return client.get(f"{API}/invoices/{iid}", headers=H(client, world, who))


def sql_err(fn):
    with pytest.raises(DBAPIError) as e:
        fn()
    return str(e.value)


# ======================================= 1. calculations ===================================================================================================

def test_pure_calculations_match_the_reference_invoices():
    assert line_amount(D("910"), 3 * 24, 24) == D("2730.00")
    assert line_amount(D("910"), 2 * 24 + 6, 24) == D("2047.52")                        # 2 x 910 + 6 x 37.92 (piece rate = 910 / 24 to the paisa)
    assert line_amount(D("910"), 18, 24) == D("682.56")
    assert line_amount(D("0"), 48, 24) == D("0.00")                                     # complementary
    t = totals([(D("2730.00"), D(0), D(0), D(0)), (D("2047.50"), D(0), D(0), D(0)), (D("682.50"), D(0), D(0), D(0)), (D(0), D(0), D(0), D(0))],
               balance_payable=D("21950"), credit_limit=D("37020"))
    assert t["subtotal"] == D("5460.00") and t["gross"] == D("5460.00") and t["round_off"] == D("0.00")
    assert t["amount_payable"] == D("27410.00") and t["credit_available"] == D("9610.00")   # totals arithmetic is unchanged (reference A figures)
    assert totals([(D("100.40"), D(0), D(0), D(0))])["round_off"] == D("-0.40") and totals([(D("100.50"), D(0), D(0), D(0))])["gross"] == D("101.00")
    assert format_qty(72, 24) == "3" and format_qty(54, 24) == "2.06" and format_qty(18, 24) == "0.18"
    assert format_qty(48, 24, True) == "2" and format_qty(30, 24) == "1.06" and format_qty(0, 24) == "0"
    assert amount_in_words(D("5460")) == "Five Thousand, Four Hundred And Sixty Rupees Only"
    assert amount_in_words(D("30000")) == "Thirty Thousand Rupees Only"
    assert amount_in_words(D("125000.50")) == "One Lakh, Twenty Five Thousand Rupees And Fifty Paise Only"
    assert money(D("109853")) == "Rs.1,09,853.00" and money("5460") == "Rs.5,460.00"


def test_manual_draft_computes_the_reference_totals_in_the_database(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=3), L(drinks["fanta"], cases=2, pieces=6), L(drinks["sprite"], pieces=18), L(drinks["bisleri"], cases=2, line_type="COMPLEMENTARY")])
    assert d["status"] == "DRAFT" and d["invoiceNumber"] is None and d["displayStatus"] == "DRAFT"
    assert [ln["lineTotal"] for ln in d["lines"]] == ["2730.00", "2047.52", "682.56", "0.00"]
    assert d["subtotal"] == "5460.08" and d["grandTotal"] == "5460.00" and d["roundOff"] == "-0.08" and d["balancePayable"] == "0.00" and d["amountPayable"] == "5460.00"
    assert [ln["lineType"] for ln in d["lines"]][-1] == "COMPLEMENTARY" and d["lines"][-1]["ratePerCase"] == "0.00"
    assert [ln["quantityPieces"] for ln in d["lines"]] == [72, 54, 18, 48]
    # a rate that does not divide evenly: loose pieces are billed at the piece rate (100 / 24 = 4.17), and the whole invoice is rounded to the rupee
    odd = draft(client, world, [L(drinks["coca"], pieces=7, rate="100.00")])
    assert odd["lines"][0]["lineTotal"] == "29.19" and odd["subtotal"] == "29.19" and odd["roundOff"] == "-0.19" and odd["grandTotal"] == "29.00"


def test_rates_default_to_the_approved_price_and_are_never_invented(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert d["lines"][0]["ratePerCase"] == "910.00"                                       # the approved price
    pending = world.new_product(price="500.00", per_case=12, approved=False)     # price still awaiting approval
    osql("update products set status = 'APPROVED', approved_by = :a, approved_at = now() where id = :p", p=pending, a=world.admin)   # the product itself is approved, so it can be stocked
    world.stock(pending, 1200)
    r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(pending, cases=1)]})
    assert r.status_code == 400 and r.json()["code"] == "NO_APPROVED_PRICE"
    free = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(pending, cases=1, rate="480.00")]})
    assert free.status_code == 201                                                         # an explicit rate for this invoice only
    assert osql("select count(*) from product_prices where product_id = :p and full_case_price = 480", p=pending)[0][0] == 0   # product prices are never changed
    for bad in ({"ratePerCase": "10.005"}, {"ratePerCase": "-1"}, {"cases": 0, "pieces": 0}):
        body = {**L(drinks["coca"], cases=1), **bad}
        assert client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [body]}).status_code == 422


def test_customer_balance_and_credit_come_from_other_issued_invoices(client, world, agency, drinks):
    osql("update customers set credit_limit = 40000 where id = :c", c=world.cust1)
    first = draft(client, world, [L(drinks["coca"], cases=10)])
    assert issue(client, world, first["id"]).status_code == 200                              # 9100 still due
    second = draft(client, world, [L(drinks["fanta"], cases=2)])
    assert second["balancePayable"] == "9100.00" and second["amountPayable"] == "10920.00" and second["creditAvailable"] == "29080.00"
    done = issue(client, world, second["id"]).json()
    assert done["balancePayable"] == "9100.00" and done["amountPayable"] == "10920.00"      # frozen at issue
    pay = client.post(f"{API}/invoices/{first['id']}/payments", headers=H(client, world, "office"), json={"amount": "9100.00", "method": "CASH"})
    assert pay.status_code == 201 and pay.json()["displayStatus"] == "PAID"
    assert get(client, world, second["id"]).json()["balancePayable"] == "9100.00"            # an issued invoice never recalculates


# ======================================= 2. drafts, numbering, issue =====================================================================================

def test_order_invoice_draft_is_idempotent_editable_and_never_touches_stock(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=3).json()
    confirm(client, world, o["id"])
    before = bal(world.godown, world.product)
    r1 = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": o["id"]})
    r2 = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": o["id"]})
    r3 = client.post(f"{API}/invoices", headers={**H(client, world, "admin"), "Idempotency-Key": "retry-key-1"}, json={"orderId": o["id"]})
    assert r1.status_code == 201 and r2.status_code == 200 and r3.status_code == 200 and r2.headers["Idempotent-Replay"] == "true"
    assert r1.json()["id"] == r2.json()["id"] == r3.json()["id"] and r1.json()["status"] == "DRAFT"
    d = r1.json()
    assert d["orderNumber"] and d["sourceType"] == "ORDER" and d["grandTotal"] == "900.00" and d["lines"][0]["orderItemId"] and d["lines"][0]["ratePerCase"] == "300.00"
    assert osql("select status from orders where id = :o", o=o["id"])[0][0] == "CONFIRMED"   # a draft does not move the order
    item = d["lines"][0]["orderItemId"]
    saved = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"),
                       json={"lines": [L(world.product, cases=2, rate="310.00", order_item=item), L(world.product, cases=1, line_type="COMPLEMENTARY")], "vehicleNumber": "TN 52 L 1392",
                             "notes": "Deliver before noon", "expectedUpdatedAt": d["updatedAt"]})
    assert saved.status_code == 200, saved.text
    s = saved.json()
    assert s["grandTotal"] == "620.00" and s["vehicleNumber"] == "TN 52 L 1392" and len(s["lines"]) == 2
    stale = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"vehicleNumber": "X", "expectedUpdatedAt": d["updatedAt"]})
    assert stale.status_code == 409 and stale.json()["code"] == "STALE_DRAFT"
    over = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"lines": [L(world.product, cases=4, rate="300.00", order_item=item)]})
    assert over.status_code == 409 and "ordered" in over.json()["message"]               # cannot invoice more than was ordered
    loose = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"lines": [L(world.product, cases=1, rate="300.00")]})
    assert loose.status_code == 409                                                       # order invoices keep their lines tied to the order
    done = issue(client, world, d["id"])
    assert done.status_code == 200, done.text
    assert bal(world.godown, world.product) == before                                     # issuing deducts nothing, and does not reserve again
    assert osql("select status from orders where id = :o", o=o["id"])[0][0] == "INVOICED"
    assert client.post(f"{API}/orders/{o['id']}/fulfil", headers={**H(client, world, "office"), "Idempotency-Key": uuid.uuid4().hex}, json={"source": "GODOWN"}).status_code == 200
    assert bal(world.godown, world.product) == before - 27                                # the one and only deduction happens at delivery


def test_invoice_numbers_are_per_day_sequential_and_gap_free(client, world, agency, drinks):
    today = osql("select to_char(now() at time zone 'Asia/Kolkata', 'DD-MM-YYYY')")[0][0]
    base = osql("select coalesce(max(last_no), 0) from invoice_day_counters where day = (now() at time zone 'Asia/Kolkata')::date")[0][0]
    nums = []
    for _ in range(3):
        d = draft(client, world, [L(drinks["coca"], cases=1)])
        nums.append(issue(client, world, d["id"]).json()["invoiceNumber"])
    assert nums == [f"INV-{today}-{base + i:03d}" for i in (1, 2, 3)]
    # a refused issue gives its number back
    osql("update agency_profile set tax_enabled = true where id = 1")
    blocked = draft(client, world, [L(drinks["coca"], cases=1)])
    assert issue(client, world, blocked["id"]).status_code == 409
    osql("update agency_profile set tax_enabled = false where id = 1")
    assert issue(client, world, blocked["id"]).json()["invoiceNumber"] == f"INV-{today}-{base + 4:03d}"
    assert osql("select last_no from invoice_day_counters where day = (now() at time zone 'Asia/Kolkata')::date")[0][0] == base + 4
    osql("update agency_profile set invoice_prefix = 'SRS' where id = 1")
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert issue(client, world, d["id"]).json()["invoiceNumber"] == f"SRS-{today}-{base + 5:03d}"
    osql("update agency_profile set invoice_prefix = 'INV' where id = 1")


def test_parallel_issues_get_distinct_numbers_and_parallel_creates_make_one_invoice(client, world, agency, drinks):
    ids = [draft(client, world, [L(drinks["coca"], cases=1)])["id"] for _ in range(6)]
    results, lock = [], threading.Lock()

    def go(i):
        r = issue(client, world, i)
        with lock:
            results.append(r.json()["invoiceNumber"] if r.status_code == 200 else r.status_code)
    threads = [threading.Thread(target=go, args=(i,)) for i in ids]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert len(set(results)) == 6 and all(isinstance(r, str) for r in results)
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    created = []

    def mk():
        r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": o["id"]})
        with lock:
            created.append((r.status_code, r.json().get("id")))
    ts = [threading.Thread(target=mk) for _ in range(4)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert len({c[1] for c in created}) == 1 and all(c[0] in (200, 201) for c in created)
    assert osql("select count(*) from invoices where order_id = :o and status <> 'CANCELLED'", o=o["id"])[0][0] == 1


def test_issued_invoice_is_an_immutable_snapshot(client, world, agency, drinks):
    osql("update customers set state = 'Tamil Nadu' where id = :c", c=world.cust1)
    d = draft(client, world, [L(drinks["coca"], cases=2)])
    iss = issue(client, world, d["id"]).json()
    assert iss["status"] == "ISSUED" and iss["displayStatus"] == "ISSUED" and iss["isSnapshot"] and iss["agency"]["displayName"] == "SRS Agencies"
    assert iss["buyer"]["customerCode"].startswith("CUS-1000") and iss["issuedAt"]
    # later changes to master data never alter the issued document
    osql("update agency_profile set display_name = 'Renamed Agency', phone = '1111111111' where id = 1")
    osql("update customers set shop_name = 'Renamed Shop' where id = :c", c=world.cust1)
    osql("update products set name = 'Renamed Product' where id = :p", p=drinks["coca"])
    osql("update product_prices set full_case_price = 999 where product_id = :p", p=drinks["coca"])
    again = get(client, world, d["id"]).json()
    assert again["agency"]["displayName"] == "SRS Agencies" and again["agency"]["phone"] == "9865882977" and again["lines"][0]["productName"] == "Sample product"
    assert again["lines"][0]["ratePerCase"] == "910.00" and again["grandTotal"] == "1820.00"
    osql("update agency_profile set display_name = 'SRS Agencies', phone = '9865882977' where id = 1")
    # edits, re-issue and number changes are refused by the API and by the database
    assert client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"vehicleNumber": "X"}).status_code == 409
    assert issue(client, world, d["id"]).status_code == 409
    v = osql("select current_version_id from invoices where id = :i", i=d["id"])[0][0]
    for sql in ("update invoices set invoice_number = 'INV-HACK' where id = :i", "update invoices set customer_id = :c where id = :i", "update invoices set issued_at = now() - interval '9 days' where id = :i",
                "update invoice_versions set subtotal = 1, grand_total = 1 where id = :v", "update invoice_versions set snapshot = '{}' where id = :v",
                "update invoice_items set line_total = 1 where invoice_version_id = :v", "delete from invoice_items where invoice_version_id = :v",
                "insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total) values (:v, :p, 'x', 1, 1, 1)",
                "insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, created_by) values (:i, 2, 1, 1, :u)", "delete from invoices where id = :i"):
        msg = sql_err(lambda s=sql: osql(s, i=d["id"], v=v, c=world.cust2, p=drinks["coca"], u=world.admin))
        assert re.search(r"immutable|never deleted|never edited|no new versions|only payment", msg), (sql, msg)
    assert osql("select invoice_number from invoices where id = :i", i=d["id"])[0][0] == iss["invoiceNumber"]


# ======================================= 3. tax readiness =================================================================================================

def test_issue_is_blocked_until_tax_setup_is_complete_and_nothing_is_invented(client, world, agency, drinks):
    osql("update agency_profile set tax_enabled = true where id = 1")
    d = draft(client, world, [L(drinks["coca"], cases=2)])
    assert d["canIssue"] is False and len(d["blockers"]) >= 2 and d["cgstTotal"] == "0.00" and d["grandTotal"] == "1820.00"   # drafts still work, with no tax invented
    r = issue(client, world, d["id"])
    assert r.status_code == 409 and "tax" in r.json()["message"].lower() and "HSN" in r.json()["message"]
    assert osql("select count(*) from invoices where id = :i and invoice_number is not null", i=d["id"])[0][0] == 0
    # state known, product still without an HSN code
    osql("update customers set state = 'Tamil Nadu' where id = :c", c=world.cust1)
    again = get(client, world, d["id"]).json()
    assert len(again["blockers"]) == 1 and "no HSN code" in again["blockers"][0]
    # an HSN code that has no active rule is also refused
    osql("insert into hsn_tax_codes (hsn_code, description, tax_rate, cgst_rate, sgst_rate, igst_rate, active) values ('22021010', 'test', 5, 2.5, 2.5, 5, false) on conflict do nothing")
    osql("update products set hsn_code = '22021010' where id = :p", p=drinks["coca"])
    assert "no active GST rule" in client.post(f"{API}/invoices/{d['id']}/issue", headers=H(client, world, "office")).json()["message"]
    # no real rates are shipped: these are test-only rates in a scratch database
    osql("update hsn_tax_codes set active = true where hsn_code = '22021010'")
    done = issue(client, world, d["id"])
    assert done.status_code == 200, done.text
    j = done.json()
    # prices include GST: 1820.00 inclusive at 5% -> GST 86.67 (CGST 43.34 + SGST 43.33), taxable 1733.33, and the total stays 1820.00 (tax is never added again)
    assert j["cgstTotal"] == "43.34" and j["sgstTotal"] == "43.33" and j["igstTotal"] == "0.00" and j["grandTotal"] == "1820.00" and j["roundOff"] == "0.00"
    assert D(j["cgstTotal"]) + D(j["sgstTotal"]) == D("86.67") and D(j["subtotal"]) - D(j["cgstTotal"]) - D(j["sgstTotal"]) == D("1733.33")
    assert j["lines"][0]["taxRate"] == "5.00" and j["lines"][0]["cgstAmount"] == "43.34" and j["lines"][0]["hsnCode"] == "22021010"
    # inter-state supply uses IGST only
    osql("update customers set state = 'Kerala' where id = :c", c=world.cust1)
    inter = draft(client, world, [L(drinks["coca"], cases=1, pieces=5)])
    assert issue(client, world, inter["id"]).status_code == 200
    k = get(client, world, inter["id"]).json()
    assert k["cgstTotal"] == "0.00" and k["sgstTotal"] == "0.00" and k["igstTotal"] == D(k["lines"][0]["igstAmount"]).__str__() and D(k["igstTotal"]) > 0
    assert D(k["subtotal"]) + D(k["roundOff"]) == D(k["grandTotal"])      # GST is inside the price: IGST is shown, not added
    assert D(k["igstTotal"]) == (D(k["subtotal"]) * 5 / 105).quantize(D("0.01"), rounding="ROUND_HALF_UP")
    osql("update products set hsn_code = null where id = :p", p=drinks["coca"])
    osql("delete from hsn_tax_codes where hsn_code = '22021010'")
    osql("update customers set state = null where id = :c", c=world.cust1)


def test_complementary_lines_never_carry_a_price_or_tax(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1), L(drinks["bisleri"], cases=2, rate="999.00", line_type="COMPLEMENTARY")])
    assert d["lines"][1]["ratePerCase"] == "0.00" and d["lines"][1]["lineTotal"] == "0.00" and d["subtotal"] == "910.00"
    assert "ck_invoice_item_complementary" in sql_err(lambda: osql("insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total, line_type) "
                                                                  "values (:v, :p, 'x', 1, 5, 5, 'COMPLEMENTARY')", v=d["versionId"], p=drinks["coca"]))


# ======================================= 4. cancel / re-issue / payments ===================================================================================

def test_only_the_administrator_cancels_an_issued_invoice_and_reissue_replaces_it(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    d = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": o["id"]}).json()
    num = issue(client, world, d["id"]).json()["invoiceNumber"]
    assert client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "office"), json={"reason": "wrong rate"}).status_code == 403
    assert client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "salesman"), json={"reason": "x"}).status_code == 403
    assert client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "admin"), json={}).status_code == 400          # a reason is required
    c = client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong rate"})
    assert c.status_code == 200 and c.json()["displayStatus"] == "CANCELLED" and c.json()["cancelReason"] == "wrong rate" and c.json()["invoiceNumber"] == num
    assert client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong rate"}).status_code == 200   # repeating is harmless
    assert client.post(f"{API}/invoices/{d['id']}/payments", headers=H(client, world, "office"), json={"amount": "1.00", "method": "CASH"}).status_code == 409
    r1 = client.post(f"{API}/invoices/{d['id']}/reissue", headers=H(client, world, "office"))
    r2 = client.post(f"{API}/invoices/{d['id']}/reissue", headers=H(client, world, "office"))
    assert r1.status_code == 201 and r1.json()["id"] == r2.json()["id"] and r1.json()["status"] == "DRAFT" and r1.json()["replacesNumber"] == num
    assert get(client, world, d["id"]).json()["replacedById"] == r1.json()["id"]
    new = issue(client, world, r1.json()["id"]).json()
    assert new["invoiceNumber"] != num and new["grandTotal"] == "300.00"
    assert client.post(f"{API}/invoices/{new['id']}/reissue", headers=H(client, world, "office")).status_code == 409               # only a cancelled invoice is re-issued
    assert osql("select count(*) from invoices where order_id = :o and status <> 'CANCELLED'", o=o["id"])[0][0] == 1


def test_a_draft_can_be_cancelled_by_office_and_is_never_numbered(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    c = client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "office"), json={})
    assert c.status_code == 200 and c.json()["status"] == "CANCELLED" and c.json()["invoiceNumber"] is None
    assert client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"vehicleNumber": "X"}).status_code == 409


def test_payments_move_an_invoice_to_partially_paid_then_paid(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert client.post(f"{API}/invoices/{d['id']}/payments", headers=H(client, world, "office"), json={"amount": "10", "method": "CASH"}).status_code == 409   # not issued yet
    issue(client, world, d["id"])
    pay = lambda amt, who="office", m="CASH": client.post(f"{API}/invoices/{d['id']}/payments", headers=H(client, world, who), json={"amount": amt, "method": m, "reference": "ref-1"})  # noqa: E731
    assert pay("100.00", "salesman").status_code == 403 and pay("100.00", "cust_user1").status_code == 403
    p1 = pay("400.00", m="UPI")
    assert p1.status_code == 201 and p1.json()["displayStatus"] == "PARTIALLY_PAID" and p1.json()["outstanding"] == "510.00" and p1.json()["paidTotal"] == "400.00"
    assert pay("510.01").status_code == 409 and pay("0").status_code == 422 and pay("1.005").status_code == 422
    p2 = pay("510.00")
    assert p2.json()["displayStatus"] == "PAID" and p2.json()["outstanding"] == "0.00" and len(p2.json()["payments"]) == 2
    assert pay("1.00").status_code == 409
    assert client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "late"}).status_code == 409   # paid invoices are not cancelled
    assert client.get(f"{API}/invoices?status=PAID", headers=H(client, world, "office")).json()["total"] >= 1


# ======================================= 5. PDF ============================================================================================================

def pdf_text(data: bytes) -> str:
    if not shutil.which("pdftotext"):
        pytest.skip("pdftotext not installed")
    with tempfile.NamedTemporaryFile(suffix=".pdf") as f:
        f.write(data)
        f.flush()
        return subprocess.run(["pdftotext", "-layout", f.name, "-"], capture_output=True, text=True, check=True).stdout


def test_pdf_is_rendered_on_demand_never_stored_and_matches_the_reference_layout(client, world, agency, drinks, fake):
    osql("update customers set shop_name = 'KONGU MAHAL', owner_name = 'SSS', phone = '9442655108', address = 'Kallakurichi-Salem bypass, Attur, Salem.' where id = :c", c=world.cust1)
    d = draft(client, world, [L(drinks["coca"], cases=3), L(drinks["fanta"], cases=2, pieces=6), L(drinks["sprite"], pieces=18), L(drinks["bisleri"], cases=2, line_type="COMPLEMENTARY")],
              vehicleNumber="TN 52 L 1392")
    preview = client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office"))
    assert preview.status_code == 200 and preview.content[:5] == b"%PDF-" and "DRAFT" in pdf_text(preview.content)
    iss = issue(client, world, d["id"]).json()
    assert "hasPdf" not in iss and not fake.data and not fake.objects                    # nothing is uploaded: no PDF is ever stored
    assert osql("select count(*) from information_schema.columns where table_name = 'invoices' and column_name like 'pdf%'")[0][0] == 0
    r = client.get(f"{API}/invoices/{d['id']}/pdf?download=true", headers=H(client, world, "office"))
    assert r.status_code == 200 and r.headers["content-type"] == "application/pdf" and r.headers["content-disposition"].startswith("attachment") and iss["invoiceNumber"] in r.headers["content-disposition"]
    assert "no-store" in r.headers["cache-control"] and not fake.data
    text_ = pdf_text(r.content)
    for expected in (iss["invoiceNumber"], "KONGU MAHAL", "Retailer ID : CUS-1000", "Owner", "Vehicle no.: TN 52 L 1392", "GSTIN NO: 33BBUPK9981Q1ZC", "FSSAI NO: \u2014", "Sno.", "Product Description",
                     "Qty", "Piece MRP", "Piece Rate", "Case Rate", "Amount", "24qty", "2.06", "0.18", "Complementary", "Rs.5,460.00", "Gross Product Amount", "Round Off", "Current Invoice Amount",
                     "Previous Outstanding", "Total Payable", "Five Thousand, Four Hundred And Sixty Rupees Only", "Declaration:", DECL[:40], "Authorized Signatory", "Recipient's Signature",
                     "Page: 1 of 1", "This is a Computer generated document", "UPI ID:", "kumarsrs2977@oksbi"):
        assert expected in text_, expected
    assert "Time:" in text_ and "Date:" in text_
    # an issued invoice regenerates identically from its saved data (same text), and nothing is stored
    again = client.get(f"{API}/invoices/{d['id']}/pdf?download=true", headers=H(client, world, "office"))
    strip = lambda t: re.sub(r"(Time|Date):.*", "", t)   # noqa: E731
    assert again.content[:5] == b"%PDF-" and strip(pdf_text(again.content)) == strip(text_) and not fake.data
    # cancelling re-stamps the regenerated copy
    client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "test"})
    assert "CANCELLED" in pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)


def test_declaration_and_upi_print_only_when_the_agency_configured_them(client, world, agency, drinks, fake):
    osql("update agency_profile set invoice_declaration = null, upi_id = null where id = 1")
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    issue(client, world, d["id"])
    t = pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)
    assert "Declaration" not in t and "UPI ID" not in t                                      # no legal wording or QR is invented


def test_many_lines_paginate_with_the_totals_on_the_last_page(client, world, agency, drinks, fake):
    many = [world.new_product(price="100.00", per_case=6) for _ in range(45)]
    for pid in many:
        world.stock(pid, 60)
    d = draft(client, world, [L(pid, cases=1) for pid in many])
    iss = issue(client, world, d["id"]).json()
    t = pdf_text(client.get(f"{API}/invoices/{iss['id']}/pdf", headers=H(client, world, "office")).content)
    pages = re.findall(r"Page: (\d+) of (\d+)", t)
    assert len(pages) >= 2 and pages[-1][0] == pages[-1][1] == str(len(pages))
    assert t.count("Total Payable") == 1 and "Rs.4,500.00" in t and t.count("6qty") == 45


def test_pdf_survives_unconfigured_storage_and_never_blocks_issue(client, world, agency, drinks):
    app.dependency_overrides[get_storage] = lambda: (_ for _ in ()).throw(__import__("app.core.errors", fromlist=["AppError"]).AppError(503, "STORAGE_NOT_CONFIGURED", "x"))
    try:
        d = draft(client, world, [L(drinks["coca"], cases=1)])
        assert issue(client, world, d["id"]).status_code == 200
        r = client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office"))
        assert r.status_code == 200 and r.content[:5] == b"%PDF-"
        sh = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={})
        assert sh.status_code == 201          # sharing needs no storage: the PDF is rendered from the saved invoice
    finally:
        app.dependency_overrides.pop(get_storage, None)


# ======================================= 6. secure sharing =================================================================================================

def test_share_link_is_unguessable_expiring_revocable_and_stores_only_a_hash(client, world, agency, drinks, fake):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).status_code == 409     # a draft cannot be shared
    osql("update customers set phone = '9442655108' where id = :c", c=world.cust1)
    issue(client, world, d["id"])
    s = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={"hours": 24})
    assert s.status_code == 201, s.text
    j = s.json()
    token = j["url"].rsplit("/pdf", 1)[0].rsplit("/", 1)[1]
    assert len(token) >= 40 and j["url"].startswith("http://testserver/api/v1/public/invoices/") and j["whatsappUrl"].startswith("https://wa.me/919442655108?text=")
    assert quote_plus(j["url"]) in j["whatsappUrl"] or j["url"] in j["whatsappUrl"].replace("%3A", ":").replace("%2F", "/")
    rows = osql("select token_hash, access_count from invoice_share_links where invoice_id = :i", i=d["id"])
    assert rows[0][0] == hashlib.sha256(token.encode()).hexdigest() and token not in str(rows)
    anon = client.get(j["url"])                                                          # no Authorization header at all
    assert anon.status_code == 200 and anon.content[:5] == b"%PDF-" and anon.headers["content-type"] == "application/pdf"
    assert osql("select access_count from invoice_share_links where invoice_id = :i", i=d["id"])[0][0] == 1
    assert "kumarsrs2977@oksbi" in pdf_text(anon.content) and not fake.data                 # rendered from the saved snapshot, nothing stored
    for bad in (token[:-1] + ("A" if token[-1] != "A" else "B"), "x" * 43, token + "z", "short"):
        assert client.get(f"{API}/public/invoices/{bad}/pdf").status_code == 404
    osql("update invoice_share_links set expires_at = now() - interval '1 minute', created_at = now() - interval '2 days' where invoice_id = :i", i=d["id"])
    assert client.get(j["url"]).status_code == 404                                        # expired
    osql("update invoice_share_links set expires_at = now() + interval '1 day' where invoice_id = :i", i=d["id"])
    assert client.get(j["url"]).status_code == 200
    assert client.delete(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office")).json()["revoked"] == 1
    assert client.get(j["url"]).status_code == 404                                        # revoked
    again = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "salesman"), json={"hours": 1}).json()
    assert client.get(again["url"]).status_code == 200                                    # the assigned salesman may share what he delivers
    assert client.post(f"{API}/invoices/{d['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "x"}).status_code == 200
    assert client.get(again["url"]).status_code == 404                                    # a cancelled invoice stops resolving
    assert client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).status_code == 409
    for h in (0, 721):
        assert client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={"hours": h}).status_code == 422


def test_share_is_limited_to_people_who_can_see_the_invoice(client, world, agency, drinks, fake):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    issue(client, world, d["id"])
    ok = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "cust_user1"), json={})
    assert ok.status_code == 201                                                          # the customer may share his own invoice
    assert client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "cust_user2"), json={}).status_code == 404
    assert client.post(f"{API}/invoices/{d['id']}/share", json={}).status_code == 401
    assert client.delete(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "cust_user1")).status_code == 403
    assert osql("select count(*) from invoice_share_links where invoice_id = :i", i=d["id"])[0][0] == 1


# ======================================= 7. roles and isolation ============================================================================================

def test_role_permissions_and_customer_isolation(client, world, agency, drinks, fake):
    d1 = draft(client, world, [L(drinks["coca"], cases=1)], customer=world.cust1)
    d2 = draft(client, world, [L(drinks["coca"], cases=2)], customer=world.cust2)
    issue(client, world, d1["id"])
    issue(client, world, d2["id"])
    draft_only = draft(client, world, [L(drinks["coca"], cases=3)], customer=world.cust1)
    ids = lambda who: {i["id"] for i in client.get(f"{API}/invoices?limit=200", headers=H(client, world, who)).json()["items"]}  # noqa: E731
    assert {d1["id"], d2["id"], draft_only["id"]} <= ids("admin") and {d1["id"], d2["id"], draft_only["id"]} <= ids("office")
    assert ids("cust_user1") & {d1["id"], d2["id"], draft_only["id"]} == {d1["id"]}           # own issued invoice only: no other customer's, no drafts
    assert ids("cust_user2") & {d1["id"], d2["id"], draft_only["id"]} == {d2["id"]}
    assert ids("salesman") & {d1["id"], d2["id"], draft_only["id"]} == {d1["id"]}             # only customers on his route, issued only
    assert get(client, world, d2["id"], "cust_user1").status_code == 404 and get(client, world, draft_only["id"], "cust_user1").status_code == 404
    assert get(client, world, draft_only["id"], "salesman").status_code == 404 and get(client, world, d2["id"], "salesman").status_code == 404
    assert client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "cust_user1")).status_code == 404
    assert client.get(f"{API}/invoices/{d1['id']}/pdf", headers=H(client, world, "cust_user1")).status_code == 200
    assert client.get(f"{API}/invoices/{d1['id']}/pdf", headers=H(client, world, "salesman")).status_code == 200
    mine = get(client, world, d1["id"], "cust_user1").json()
    assert "notes" not in mine and mine["payments"] == [] and "blockers" not in mine
    # write permissions
    body = {"customerId": str(world.cust1), "lines": [L(drinks["coca"], cases=1)]}
    for who in ("salesman", "cust_user1"):
        assert client.post(f"{API}/invoices", headers=H(client, world, who), json=body).status_code == 403
        assert client.put(f"{API}/invoices/{draft_only['id']}", headers=H(client, world, who), json={"vehicleNumber": "X"}).status_code == 403
        assert client.post(f"{API}/invoices/{draft_only['id']}/issue", headers=H(client, world, who)).status_code == 403
        assert client.post(f"{API}/invoices/{d1['id']}/cancel", headers=H(client, world, who), json={"reason": "x"}).status_code == 403
        assert client.post(f"{API}/invoices/{d1['id']}/payments", headers=H(client, world, who), json={"amount": "1", "method": "CASH"}).status_code == 403
        assert client.post(f"{API}/invoices/{d1['id']}/reissue", headers=H(client, world, who)).status_code == 403
    for url in (f"{API}/invoices", f"{API}/invoices/{d1['id']}", f"{API}/invoices/{d1['id']}/pdf"):
        assert client.get(url).status_code == 401
    # the database holds the same line even if the API is bypassed
    with app_conn(user_id=world.cust_user1, role="CUSTOMER", auth=True) as c:
        assert {str(r[0]) for r in run(c, "select id from invoices")} & {d1["id"], d2["id"], draft_only["id"]} == {d1["id"]}
        assert run(c, "select count(*) from invoice_items i join invoice_versions v on v.id = i.invoice_version_id join invoices x on x.id = v.invoice_id where x.id = :i", i=d2["id"])[0][0] == 0
        for fn, args in (("invoice_create_draft(:c, null, null, cast(:l as jsonb), null, null)", {"c": world.cust1, "l": '[{"product_id":"%s","quantity_pieces":1,"rate_per_case":"1"}]' % drinks["coca"]}),
                         ("invoice_issue_draft(:i)", {"i": draft_only["id"]}), ("invoice_cancel(:i, 'x')", {"i": d1["id"]}), ("invoice_record_payment(:i, 1, 'CASH', null)", {"i": d1["id"]})):
            with pytest.raises(DBAPIError):
                run(c, "select " + fn, **args)
            c.rollback()
    assert osql("select status from invoices where id = :i", i=d1["id"])[0][0] == "ISSUED"


def test_list_filters_search_and_totals(client, world, agency, drinks):
    a = draft(client, world, [L(drinks["coca"], cases=1)])
    b = draft(client, world, [L(drinks["coca"], cases=2)], customer=world.cust2)
    issue(client, world, a["id"])
    na = get(client, world, a["id"]).json()["invoiceNumber"]
    L_ = lambda q, who="office": client.get(f"{API}/invoices?{q}", headers=H(client, world, who)).json()  # noqa: E731
    assert [i["id"] for i in L_(f"search={na}")["items"]] == [a["id"]]
    assert [i["id"] for i in L_(f"customerId={world.cust2}")["items"]] == [b["id"]] and L_(f"customerId={world.cust2}&status=DRAFT")["total"] == 1
    assert L_(f"customerId={world.cust1}&status=ISSUED")["issuedTotal"] == "910.00" and L_(f"customerId={world.cust2}&status=ISSUED")["total"] == 0
    assert L_("search=Test Shop Two")["total"] >= 1 and L_("source=ORDER&customerId=%s" % world.cust1)["total"] == 0
    today = osql("select (now() at time zone 'Asia/Kolkata')::date")[0][0]
    assert L_(f"dateFrom={today}&dateTo={today}&customerId={world.cust1}")["total"] == 1 and L_(f"dateTo=2000-01-01&customerId={world.cust1}")["total"] == 0
    assert client.get(f"{API}/invoices?status=BOGUS", headers=H(client, world, "office")).status_code == 422
    assert client.get(f"{API}/invoices?limit=1&offset=0", headers=H(client, world, "office")).json()["items"].__len__() == 1


# ======================================= 8. bill requests, orders, regression ===============================================================================

def test_a_posted_bill_request_becomes_one_invoice_without_a_second_deduction(client, world, agency):
    stock_godown(client, world, 90)
    load_vehicle(client, world, 45)
    posted = bill_to_sale(client, world)
    vehicle_before = int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p", l=world.vloc, p=world.product)[0][0])
    godown_before = bal(world.godown, world.product)
    r1 = client.post(f"{API}/invoices/from-bill-request/{posted['id']}", headers=H(client, world, "office"))
    r2 = client.post(f"{API}/invoices/from-bill-request/{posted['id']}", headers=H(client, world, "admin"))
    assert r1.status_code == 201 and r2.status_code == 200 and r1.json()["id"] == r2.json()["id"]
    d = r1.json()
    assert d["billRequestNumber"] and d["orderNumber"] and d["subtotal"] == "366.66" and d["grandTotal"] == "367.00" and d["roundOff"] == "0.34" and len(d["lines"]) == 2
    done = issue(client, world, d["id"])
    assert done.status_code == 200
    assert int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p", l=world.vloc, p=world.product)[0][0]) == vehicle_before
    assert bal(world.godown, world.product) == godown_before                                  # the sale already deducted the vehicle once; the invoice adds nothing
    assert client.post(f"{API}/invoices/from-bill-request/{uuid.uuid4()}", headers=H(client, world, "office")).status_code == 404
    unposted = client.post(f"{API}/bill-requests", headers=H(client, world, "salesman"), json={"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}]}).json()
    assert client.post(f"{API}/invoices/from-bill-request/{unposted['id']}", headers=H(client, world, "office")).status_code == 409
    assert client.post(f"{API}/invoices/from-bill-request/{posted['id']}", headers=H(client, world, "salesman")).status_code == 403


def test_the_phase2_order_invoice_endpoint_still_issues_in_one_step(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    r = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office"))
    assert r.status_code == 200 and r.json()["status"] == "INVOICED" and re.match(r"INV-\d\d-\d\d-\d{4}-\d{3,}$", r.json()["invoice"]["invoiceNumber"])
    inv = osql("select id, status from invoices where order_id = :o", o=o["id"])[0]
    assert inv[1] == "ISSUED" and get(client, world, str(inv[0])).json()["isSnapshot"] is True
    assert client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office")).status_code == 409
    assert client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": o["id"]}).json()["id"] == str(inv[0])   # the live invoice is returned, not a second one


def test_every_invoice_action_is_audited(client, world, agency, drinks, fake):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"vehicleNumber": "TN01"})
    issue(client, world, d["id"])
    client.post(f"{API}/invoices/{d['id']}/payments", headers=H(client, world, "office"), json={"amount": "10", "method": "CASH"})
    client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={})
    actions = {r[0] for r in osql("select action from audit_logs where entity_type = 'invoice' and entity_id = :i", i=d["id"])}
    assert {"invoice.draft_created", "invoice.draft_saved", "invoice.issued", "invoice.payment_recorded", "invoice.shared"} <= actions


def test_default_state_and_codes_for_customers(client, world, agency):
    codes = [r[0] for r in osql("select customer_code from customers where id in (:a, :b) order by customer_code", a=world.cust1, b=world.cust2)]
    assert all(re.fullmatch(r"CUS-1\d{11}", c) for c in codes) and len(set(codes)) == 2
    assert osql("select count(*) from customers where customer_code is null")[0][0] == 0


def test_agency_invoice_fields_are_validated_stored_and_returned(client, world, agency):
    admin = H(client, world, "admin")
    body = {**PROFILE, "upiId": "kumarsrs2977@oksbi", "fssaiNumber": "12345678901234", "invoiceDeclaration": DECL}
    r = client.put(f"{API}/agency/profile", headers=admin, json=body)
    assert r.status_code == 200, r.text
    got = client.get(f"{API}/agency/profile", headers=admin).json()
    assert got["upiId"] == "kumarsrs2977@oksbi" and got["fssaiNumber"] == "12345678901234" and got["invoiceDeclaration"] == DECL
    for bad in ({"upiId": "not a upi"}, {"fssaiNumber": "123"}, {"fssaiNumber": "1234567890123A"}):
        assert client.put(f"{API}/agency/profile", headers=admin, json={**PROFILE, **bad}).status_code == 422
    # blank means "not configured": nothing is invented and nothing prints
    assert client.put(f"{API}/agency/profile", headers=admin, json={**PROFILE, "upiId": "", "fssaiNumber": "", "invoiceDeclaration": ""}).status_code == 200
    got = client.get(f"{API}/agency/profile", headers=admin).json()
    assert got["upiId"] is None and got["fssaiNumber"] is None and got["invoiceDeclaration"] is None


def test_customer_state_is_stored_and_editable_by_admin(client, world, agency):
    admin = H(client, world, "admin")
    ph = "9" + str(uuid.uuid4().int)[:9]
    r = client.post(f"{API}/users", headers=admin, json={"fullName": "Stateful Shop", "phone": ph, "password": "a-Fresh-and-long-passphrase-9", "role": "CUSTOMER", "shopName": "Stateful",
                                                       "ownerName": "Owner", "address": "1 Lane", "city": "Town", "postalCode": "600001", "state": "Tamil Nadu"})
    assert r.status_code == 201, r.text
    uid = r.json()["id"]
    assert client.get(f"{API}/users/{uid}", headers=admin).json()["customer"]["state"] == "Tamil Nadu"
    assert client.patch(f"{API}/users/{uid}", headers=admin, json={"state": "Kerala"}).status_code == 200
    assert client.get(f"{API}/users/{uid}", headers=admin).json()["customer"]["state"] == "Kerala"


def test_invoice_lookups_are_staff_only_and_show_only_approved_rates(client, world, agency, drinks):
    office = H(client, world, "office")
    code = osql("select product_code from products where id = :p", p=drinks["coca"])[0][0]
    rows = client.get(f"{API}/invoices/lookup/products", headers=office, params={"search": code}).json()    # searched by code: the list is capped, other tests leave many products behind
    mine = [r for r in rows if r["productId"] == str(drinks["coca"])]
    assert mine and mine[0]["piecesPerCase"] == 24 and D(mine[0]["ratePerCase"]) == D("910.00")
    ccode = osql("select customer_code from customers where id = :c", c=world.cust1)[0][0]
    assert [r["id"] for r in client.get(f"{API}/invoices/lookup/customers", headers=office, params={"search": ccode}).json()] == [str(world.cust1)]   # the list is capped, so search by the unique code
    assert client.get(f"{API}/invoices/lookup/customers", headers=office, params={"search": "zzz-no-such-shop"}).json() == []
    for who in ("salesman", "cust_user1"):
        assert client.get(f"{API}/invoices/lookup/products", headers=H(client, world, who)).status_code == 403
        assert client.get(f"{API}/invoices/lookup/customers", headers=H(client, world, who)).status_code == 403


# ======================================= UPI id: Supabase single source of truth, roles, PDF + QR ==========================================================
UPI = "kumarsrs2977@oksbi"
MIGRATION_DIR = pathlib.Path(__file__).resolve().parents[1] / "alembic" / "proposed"


def qr_payloads(pdf: bytes) -> list[str]:
    """Rasterises the PDF and decodes every QR code on the first page with OpenCV (the test is skipped where OpenCV or pdftoppm is missing)."""
    cv2 = pytest.importorskip("cv2")
    if not shutil.which("pdftoppm"):
        pytest.skip("pdftoppm not installed")
    with tempfile.TemporaryDirectory() as d:
        pathlib.Path(d, "x.pdf").write_bytes(pdf)
        subprocess.run(["pdftoppm", "-r", "200", "-f", "1", "-l", "1", "-png", f"{d}/x.pdf", f"{d}/pg"], check=True)
        img = cv2.imread(next(str(f) for f in sorted(pathlib.Path(d).glob("pg*.png"))))
        ok, texts, _, _ = cv2.QRCodeDetector().detectAndDecodeMulti(img)
        return [t for t in texts if t] if ok else []


def agency_row():
    return osql("select * from agency_profile where id = 1")[0]._asdict()


def test_upi_column_exists_once_and_the_seed_migration_sets_only_that_value_on_the_one_row(client, world, agency):
    assert osql("select count(*) from information_schema.columns where table_name = 'agency_profile' and column_name = 'upi_id'")[0][0] == 1
    assert osql("select count(*) from agency_profile")[0][0] == 1
    osql("update agency_profile set upi_id = null where id = 1")
    before = agency_row()
    osql((MIGRATION_DIR / "0016_srs_upi_id.up.sql").read_text().split("\n", 3)[-1])                       # the data statement itself
    after = agency_row()
    assert after["upi_id"] == UPI and osql("select count(*) from agency_profile")[0][0] == 1
    assert {k: v for k, v in before.items() if k not in ("upi_id", "updated_at")} == {k: v for k, v in after.items() if k not in ("upi_id", "updated_at")}   # nothing else moved (only the audit timestamp)
    # an id the administrator saved is never overwritten by re-running it; the down script only removes the seeded value
    osql("update agency_profile set upi_id = 'someone@okaxis' where id = 1")
    osql((MIGRATION_DIR / "0016_srs_upi_id.up.sql").read_text().split("\n", 3)[-1])
    assert agency_row()["upi_id"] == "someone@okaxis"
    osql((MIGRATION_DIR / "0016_srs_upi_id.down.sql").read_text().split("\n", 1)[-1])
    assert agency_row()["upi_id"] == "someone@okaxis"
    osql("update agency_profile set upi_id = :u where id = 1", u=UPI)
    osql((MIGRATION_DIR / "0016_srs_upi_id.down.sql").read_text().split("\n", 1)[-1])
    assert agency_row()["upi_id"] is None
    osql("update agency_profile set upi_id = :u where id = 1", u=UPI)


def test_only_the_administrator_can_change_the_upi_id_and_it_persists_without_disturbing_other_fields(client, world, agency):
    admin = H(client, world, "admin")
    before = client.get(f"{API}/agency/profile", headers=admin).json()
    assert before["upiId"] == UPI
    new = {**PROFILE, "taxEnabled": False, "upiId": "newname@okicici"}
    for who in ("office", "salesman", "cust_user1"):
        assert client.put(f"{API}/agency/profile", headers=H(client, world, who), json=new).status_code == 403, who
    assert client.get(f"{API}/agency/profile", headers=admin).json()["upiId"] == UPI                       # the refused writes changed nothing
    assert client.put(f"{API}/agency/profile", headers=admin, json=new).status_code == 200
    after = client.get(f"{API}/agency/profile", headers=admin).json()
    assert after["upiId"] == "newname@okicici" and agency_row()["upi_id"] == "newname@okicici"
    assert {k: v for k, v in before.items() if k not in ("upiId", "updatedAt")} == {k: v for k, v in after.items() if k not in ("upiId", "updatedAt")}
    # saving the other fields without mentioning the UPI id must keep it
    omitted = {k: v for k, v in {**PROFILE, "taxEnabled": False, "phone": "9865882978"}.items() if k != "upiId"}
    assert client.put(f"{API}/agency/profile", headers=admin, json=omitted).status_code == 200
    kept = client.get(f"{API}/agency/profile", headers=admin).json()
    assert kept["upiId"] == "newname@okicici" and kept["phone"] == "9865882978"
    # and now a second session (a fresh login) sees the same stored value
    assert client.get(f"{API}/agency/profile", headers=hdr(login(client, world.users["admin"])["accessToken"])).json()["upiId"] == "newname@okicici"


def test_every_role_can_read_the_upi_id_and_bad_values_are_rejected(client, world, agency):
    for who in ("admin", "office", "salesman", "cust_user1"):
        r = client.get(f"{API}/agency/profile", headers=H(client, world, who))
        assert r.status_code == 200 and r.json()["upiId"] == UPI, who
    admin = H(client, world, "admin")
    for bad in ("not a upi", "name@", "@bank", "na me@bank", "name@bank@bank", "a@b", "x" * 80 + "@oksbi", "name@1bank", "javascript:alert(1)"):
        assert client.put(f"{API}/agency/profile", headers=admin, json={**PROFILE, "upiId": bad}).status_code == 422, bad
    assert client.get(f"{API}/agency/profile", headers=admin).json()["upiId"] == UPI
    assert client.put(f"{API}/agency/profile", headers=admin, json={**PROFILE, "upiId": "  Name.Shop-1@okhdfcbank  "}).status_code == 200      # trimmed, accepted


def test_pdf_shows_and_encodes_the_saved_upi_id_and_issued_invoices_keep_their_own_snapshot(client, world, agency, drinks, fake):
    d1 = draft(client, world, [L(drinks["coca"], cases=1)])
    issue(client, world, d1["id"])
    pdf1 = client.get(f"{API}/invoices/{d1['id']}/pdf?download=true", headers=H(client, world, "office"))
    assert pdf1.status_code == 200 and pdf1.content[:5] == b"%PDF-" and pdf1.headers["content-type"] == "application/pdf"
    assert UPI in pdf_text(pdf1.content)
    inv_no = get(client, world, d1["id"]).json()["invoiceNumber"]
    codes = qr_payloads(pdf1.content)                                                                        # skipped where no decoder is installed
    assert len(codes) == 1
    for q in codes:
        assert q.startswith("upi://pay?") and f"pa={UPI}" in q and "&pn=Kumar&" in q and "cu=INR" in q and "am=" not in q and "tr=" not in q
        assert f"tn={inv_no}" in q
    # the administrator changes the UPI id
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json={**PROFILE, "taxEnabled": False, "upiId": "newname@okicici"}).status_code == 200
    again = client.get(f"{API}/invoices/{d1['id']}/pdf", headers=H(client, world, "office")).content
    assert UPI in pdf_text(again) and "newname@okicici" not in pdf_text(again)                              # an ISSUED invoice's PDF keeps the UPI id frozen in its snapshot
    assert get(client, world, d1["id"]).json()["agency"]["upiId"] == UPI                                     # the saved invoice record itself is never touched
    assert not fake.data and not fake.objects                                                                # and nothing is stored
    # a new invoice uses the new value, in the text and in the QR code
    d2 = draft(client, world, [L(drinks["fanta"], cases=1)])
    assert "newname@okicici" in pdf_text(client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content)
    issue(client, world, d2["id"])
    pdf2 = client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content
    assert "newname@okicici" in pdf_text(pdf2)
    codes2 = qr_payloads(pdf2)
    assert len(codes2) == 1 and "pa=newname@okicici" in codes2[0] and UPI not in codes2[0]


def test_pdf_prints_extended_latin_and_symbols_with_the_bundled_font_and_marks_unsupported_scripts(client, world, agency, drinks, fake):
    osql("update customers set shop_name = :n, owner_name = 'Müller Łukasz' where id = :c", n="Café Šrī Ω ₹ shop", c=world.cust1)
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    t = pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)
    for expected in ("CAFÉ ŠRĪ Ω ₹ SHOP", "Müller Łukasz"):
        assert expected in t, expected
    osql("update customers set shop_name = :n where id = :c", n="தமிழ் Stores", c=world.cust1)                # needs a shaping engine: shown as ?, never a crash
    d2 = draft(client, world, [L(drinks["coca"], cases=1)])
    r = client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office"))
    assert r.status_code == 200 and "????? STORES" in pdf_text(r.content)


PAYEE = "Kumar"


def test_payee_name_migration_is_additive_idempotent_and_never_overwrites_an_edited_value(client, world, agency):
    assert osql("select count(*) from information_schema.columns where table_name = 'agency_profile' and column_name = 'upi_payee_name'")[0][0] == 1
    up = (MIGRATION_DIR / "0017_upi_payee_name.up.sql").read_text()
    seed = up[up.index("update agency_profile"):]
    osql("update agency_profile set upi_payee_name = null where id = 1")
    before = agency_row()
    osql(seed)
    after = agency_row()
    assert after["upi_payee_name"] == PAYEE and osql("select count(*) from agency_profile")[0][0] == 1
    assert {k: v for k, v in before.items() if k not in ("upi_payee_name", "updated_at")} == {k: v for k, v in after.items() if k not in ("upi_payee_name", "updated_at")}
    osql("update agency_profile set upi_payee_name = 'Edited By Admin' where id = 1")
    osql(seed)                                                                                  # running it again keeps the administrator's value
    assert agency_row()["upi_payee_name"] == "Edited By Admin"
    osql("alter table agency_profile add column if not exists upi_payee_name varchar(100)")     # the ADD COLUMN statement is idempotent
    osql("update agency_profile set upi_payee_name = :n where id = 1", n=PAYEE)
    # 0015 is safe when its columns already exist: re-running its first statements changes nothing
    osql("alter table agency_profile add column if not exists upi_id varchar(100), add column if not exists fssai_number varchar(30), add column if not exists invoice_declaration text")
    assert agency_row()["upi_id"] == UPI


def test_payee_name_is_admin_only_visible_to_all_validated_and_kept_when_other_fields_change(client, world, agency):
    admin = H(client, world, "admin")
    base = {**PROFILE, "taxEnabled": False}
    for who in ("admin", "office", "salesman", "cust_user1"):
        got = client.get(f"{API}/agency/profile", headers=H(client, world, who)).json()
        assert got["upiPayeeName"] == PAYEE and got["upiId"] == UPI, who
    for who in ("office", "salesman", "cust_user1"):
        assert client.put(f"{API}/agency/profile", headers=H(client, world, who), json={**base, "upiPayeeName": "Hacker"}).status_code == 403, who
    for bad in ("<script>", "x", "a" * 101, "pa=evil&am=1", "Name\u0000Line"):
        assert client.put(f"{API}/agency/profile", headers=admin, json={**base, "upiPayeeName": bad}).status_code == 422, bad
    assert client.put(f"{API}/agency/profile", headers=admin, json={**base, "upiPayeeName": "  Kumar   Suresh S. "}).status_code == 200       # whitespace tidied
    assert agency_row()["upi_payee_name"] == "Kumar Suresh S."
    omitted = {k: v for k, v in {**base, "phone": "9865882978"}.items() if k != "upiPayeeName"}
    assert client.put(f"{API}/agency/profile", headers=admin, json=omitted).status_code == 200
    assert agency_row()["upi_payee_name"] == "Kumar Suresh S." and agency_row()["upi_id"] == UPI
    assert client.put(f"{API}/agency/profile", headers=admin, json={**base, "upiPayeeName": ""}).status_code == 200
    assert agency_row()["upi_payee_name"] is None                                                # blank clears it; the QR then falls back to the agency name


def test_qr_carries_the_saved_payee_name_new_invoices_follow_edits_and_issued_ones_keep_their_snapshot(client, world, agency, drinks, fake):
    d1 = draft(client, world, [L(drinks["coca"], cases=1)])
    draft_codes = qr_payloads(client.get(f"{API}/invoices/{d1['id']}/pdf", headers=H(client, world, "office")).content)       # a draft preview uses the live profile
    assert len(draft_codes) == 1 and f"pa={UPI}" in draft_codes[0] and "&pn=Kumar&" in draft_codes[0]
    issue(client, world, d1["id"])
    assert get(client, world, d1["id"]).json()["agency"]["upiPayeeName"] == PAYEE
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json={**PROFILE, "taxEnabled": False, "upiId": "other@okaxis", "upiPayeeName": "Someone Else"}).status_code == 200
    old = qr_payloads(client.get(f"{API}/invoices/{d1['id']}/pdf", headers=H(client, world, "office")).content)
    assert len(old) == 1 and f"pa={UPI}" in old[0] and "&pn=Kumar&" in old[0] and "other@okaxis" not in old[0] and "Someone" not in old[0]   # an issued invoice's PDF keeps its frozen UPI id and payee name
    assert get(client, world, d1["id"]).json()["agency"]["upiPayeeName"] == PAYEE
    d2 = draft(client, world, [L(drinks["fanta"], cases=1)])
    new = qr_payloads(client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content)
    assert len(new) == 1 and "pa=other@okaxis" in new[0] and "pn=Someone%20Else" in new[0]
    osql("update agency_profile set upi_payee_name = null where id = 1")                         # no payee name saved: the agency name is the fallback, nothing is invented
    fb = qr_payloads(client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content)
    assert len(fb) == 1 and "pn=SRS%20Agencies" in fb[0]


# ======================================= 6. a draft follows the saved Agency Profile; an issued invoice keeps its frozen agency block =======================================

def _png() -> bytes:
    from io import BytesIO
    from PIL import Image
    buf = BytesIO(); Image.new("RGB", (48, 48), (10, 120, 60)).save(buf, "PNG")
    return buf.getvalue()


def _has_image(pdf: bytes) -> bool:
    return b"/Subtype /Image" in pdf


def _save_profile(client, world, **over):
    body = {**PROFILE, "taxEnabled": False, "upiId": UPI, "upiPayeeName": PAYEE, **over}
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=body).status_code == 200, body
    return body


def _upload_logo(client, world, fake, data: bytes | None):
    from tests.test_api_access import uploaded
    admin = H(client, world, "admin")["Authorization"].split()[-1]
    logo = uploaded(client, fake, admin, purpose="agency_logo", name="logo.png", mime="image/png", size=2000)
    if data is not None:
        fake.data[f"{logo['bucket']}/{logo['path']}"] = data
    assert client.put(f"{API}/agency/logo", headers=H(client, world, "admin"), json={"fileId": logo["fileId"]}).status_code == 200
    return logo


def test_without_an_uploaded_logo_every_pdf_leaves_the_logo_area_blank_never_an_old_logo(client, world, agency, drinks, fake):
    osql("update customers set phone = '9442655108' where id = :c", c=world.cust1)
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert osql("select logo_file_id from agency_profile where id = 1")[0][0] is None
    draft_pdf = client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content
    issue(client, world, d["id"])
    issued = client.get(f"{API}/invoices/{d['id']}/pdf?download=true", headers=H(client, world, "office")).content
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    shared = client.get(link).content
    for pdf in (draft_pdf, issued, shared):
        assert pdf[:5] == b"%PDF-" and not _has_image(pdf)
        assert not re.search(r"^\s*SA\s", pdf_text(pdf), re.M)             # no initials or placeholder text either


def test_the_saved_logo_is_used_in_preview_download_and_shared_pdfs_and_a_broken_one_leaves_the_logo_area_blank(client, world, agency, drinks, fake):
    osql("update customers set phone = '9442655108' where id = :c", c=world.cust1)
    logo = _upload_logo(client, world, fake, _png())
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert _has_image(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)                  # draft preview
    issue(client, world, d["id"])
    assert _has_image(client.get(f"{API}/invoices/{d['id']}/pdf?download=true", headers=H(client, world, "office")).content)    # download
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    assert _has_image(client.get(link).content)                                                                                   # shared link
    before = dict(fake.data)
    # the stored file cannot be read as an image: the placeholder, never a bundled or old logo
    fake.data[f"{logo['bucket']}/{logo['path']}"] = b"not an image"
    for url, h in ((f"{API}/invoices/{d['id']}/pdf", H(client, world, "office")), (link, {})):
        pdf = client.get(url, headers=h).content
        assert pdf[:5] == b"%PDF-" and not _has_image(pdf)
    # the file is gone from storage altogether
    fake.data.pop(f"{logo['bucket']}/{logo['path']}")
    assert not _has_image(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)
    assert before and set(fake.data) <= set(before)                                                                              # nothing new was stored by any PDF


def test_a_draft_follows_the_latest_saved_profile_but_an_issued_invoice_keeps_its_frozen_details_in_every_pdf(client, world, agency, drinks, fake):
    osql("update customers set phone = '9442655108' where id = :c", c=world.cust1)
    osql("update agency_profile set fssai_number = '12345678901234' where id = 1")
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    issue(client, world, d["id"])                                        # issued while the OLD profile was saved
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    d2 = draft(client, world, [L(drinks["fanta"], cases=1)])             # and a draft
    _save_profile(client, world, displayName="Nila Traders", legalName="Nila Traders", ownerName="Priya N", addressLine1="99 New Street", addressLine2="Annanagar", city="Madurai",
                  postalCode="625001", phone="9123456780", email="new@nila.example")
    osql("update agency_profile set fssai_number = null where id = 1")   # FSSAI emptied
    new = ("Nila Traders", "99 New Street", "Madurai", "PINCODE: 625001", "Contact: 9123456780", "new@nila.example", "FSSAI NO: \u2014")
    old = ("SRS Agencies", "Vayakkadu", "Sankagiri", "9865882977", "srsagenciesandco", "12345678901234")
    # the ISSUED invoice: preview, download and shared link all print the frozen agency block, none of today's profile
    for url, h in ((f"{API}/invoices/{d['id']}/pdf", H(client, world, "office")), (f"{API}/invoices/{d['id']}/pdf?download=true", H(client, world, "office")), (link, {})):
        r = client.get(url, headers=h)
        assert r.status_code == 200, url
        t = pdf_text(r.content)
        for shown in old:
            assert shown in t, (url, shown)
        for gone in (*new[:6], "None", "Proprietor", "Priya N", "Test Owner"):
            assert gone not in t, (url, gone)
    # the DRAFT follows the latest saved profile and never prints old or invented details
    t = pdf_text(client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content)
    for shown in new:
        assert shown in t, shown
    for gone in (*old, "None", "Proprietor", "Priya N"):
        assert gone not in t, gone
    assert get(client, world, d["id"]).json()["agency"]["phone"] == "9865882977"                          # the saved invoice record keeps its own snapshot
    assert not fake.data and not fake.objects


# ---- Create Bill: stock check on manual bills, shop route filter, richer lookups (no stock is ever moved by a bill) ------------------------------------------------

def pieces_in_godown(product):
    return osql("select coalesce(sum(quantity_delta_pieces), 0) from stock_movements where product_id = :p", p=product)[0][0]


def test_quantity_describe_matches_the_screens():
    from app.core.quantity import describe
    assert describe(600, 12) == "50 cases (600 pieces)" and describe(28, 12) == "2 cases + 4 pieces (28 pieces)" and describe(5, None) == "5 pieces" and describe(12, 12) == "1 case (12 pieces)"


def test_manual_bill_is_limited_to_the_godown_stock_and_never_moves_it(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 600)
    before = pieces_in_godown(p)
    ok = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(p, cases=50)]})
    assert ok.status_code == 201, ok.text                                                       # exactly what is there is accepted
    for lines in ([L(p, cases=51)], [L(p, cases=50, pieces=1)], [L(p, pieces=601)], [L(p, cases=30), L(p, cases=21, line_type="COMPLEMENTARY")]):
        r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": lines})
        assert r.status_code == 409 and r.json()["code"] == "INSUFFICIENT_STOCK", (lines, r.text)
        assert "only 50 cases (600 pieces) are available in the godown. Requested quantity exceeds available stock." in r.json()["message"]
    assert pieces_in_godown(p) == before                                                         # creating bills never deducts stock


def test_partial_case_stock_is_exact_and_a_saved_draft_cannot_be_edited_past_it(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 28)
    assert client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(p, cases=2, pieces=5)]}).status_code == 409   # 29 > 28
    d = draft(client, world, [L(p, cases=2, pieces=4)])                                          # 28 is fine, never rounded up to 3 cases
    bad = client.put(f"{API}/invoices/{d['id']}", headers=H(client, world, "office"), json={"lines": [L(p, cases=3)], "expectedUpdatedAt": d["updatedAt"]})
    assert bad.status_code == 409 and bad.json()["code"] == "INSUFFICIENT_STOCK" and "2 cases + 4 pieces (28 pieces)" in bad.json()["message"]
    assert get(client, world, d["id"]).json()["lines"][0]["quantityPieces"] == 28                # the saved draft was not altered


def test_a_product_with_no_stock_cannot_be_billed_manually_and_absurd_quantities_are_refused_cleanly(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(p, cases=1)]})
    assert r.status_code == 409 and "only 0 cases (0 pieces)" in r.json()["message"]
    for lines in ([L(p, cases=10**12)], [L(p, cases=-1)], [L(p, pieces=-5)]):
        assert client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": lines}).status_code in (409, 422)


def test_concurrent_over_limit_bills_are_all_refused_without_errors_or_stock_movement(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 24)
    before, out, lock = pieces_in_godown(p), [], threading.Lock()

    def go(cases):
        r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(p, cases=cases)]})
        with lock:
            out.append((cases, r.status_code))
    ts = [threading.Thread(target=go, args=(c,)) for c in (3, 3, 4, 5, 2, 2)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert all(s == (409 if c > 2 else 201) for c, s in out), out                               # 2 cases fit, anything larger is refused; never a 500
    assert pieces_in_godown(p) == before


def test_order_bills_are_not_limited_by_the_godown_because_the_order_already_reserved_the_stock(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": o["id"]})
    assert r.status_code in (200, 201), r.text


def test_shop_lookup_filters_by_route_together_with_the_search_and_returns_the_summary_fields(client, world, agency):
    tag = uuid.uuid4().hex[:6]
    r1 = osql("insert into routes (route_name) values (:n) returning id", n=f"North {tag}")[0][0]
    r2 = osql("insert into routes (route_name) values (:n) returning id", n=f"South {tag}")[0][0]
    osql("update customers set route_id = :r where id = :c", r=r1, c=world.cust1)
    url = f"{API}/invoices/lookup/customers"
    code, name = osql("select customer_code, shop_name from customers where id = :c", c=world.cust1)[0]
    mine = next(c for c in client.get(url, params={"search": code}, headers=H(client, world, "office")).json() if c["id"] == str(world.cust1))
    assert mine["routeId"] == str(r1) and mine["routeName"] == f"North {tag}" and "customerCode" in mine and "ownerName" in mine and "phone" in mine
    on_r1 = client.get(url, params={"search": "", "routeId": str(r1)}, headers=H(client, world, "office")).json()
    assert [c["id"] for c in on_r1] == [str(world.cust1)] or str(world.cust1) in [c["id"] for c in on_r1]
    assert all(c["routeId"] == str(r1) for c in on_r1)
    assert str(world.cust1) not in [c["id"] for c in client.get(url, params={"search": "", "routeId": str(r2)}, headers=H(client, world, "office")).json()]
    assert str(world.cust1) in [c["id"] for c in client.get(url, params={"search": code, "routeId": str(r1)}, headers=H(client, world, "office")).json()]       # search + route
    assert client.get(url, params={"search": code, "routeId": str(r2)}, headers=H(client, world, "office")).json() == []
    assert str(world.cust1) in [c["id"] for c in client.get(url, params={"search": name, "routeId": str(r1)}, headers=H(client, world, "office")).json()]


def test_product_lookup_carries_brand_picture_pack_price_and_godown_stock(client, world, agency):
    p = world.new_product(price="480.00", per_case=12)
    world.stock(p, 600)
    code = osql("select product_code from products where id = :p", p=p)[0][0]
    hits = client.get(f"{API}/invoices/lookup/products", params={"search": code}, headers=H(client, world, "office")).json()
    hit = next(h for h in hits if h["productId"] == str(p))
    assert hit["piecesPerCase"] == 12 and hit["ratePerCase"] == "480.00" and hit["sellablePieces"] == 600 and "brand" in hit and "imageFileId" in hit


# ======================================= 7. an issued invoice freezes its whole agency block (bank details included) for the sheet and for every PDF =======================================

BANK = {"bankName": "Test Bank", "bankAccountNumber": "100200300400", "bankIfsc": "TEST0ABC123"}
NEW_BANK = {"bankName": "Other Test Bank", "bankAccountNumber": "900800700600", "bankIfsc": "OTHR0XYZ789"}


def _views(client, world, iid, link):
    """The four views of one invoice: the JSON the on-screen sheet renders, the Preview PDF, the Download PDF and the shared-link PDF."""
    o = H(client, world, "office")
    sheet = get(client, world, iid).json()
    preview, download = client.get(f"{API}/invoices/{iid}/pdf", headers=o), client.get(f"{API}/invoices/{iid}/pdf?download=true", headers=o)
    shared = client.get(link) if link else None
    assert preview.status_code == 200 and download.status_code == 200 and (shared is None or shared.status_code == 200)
    return sheet, preview.content, download.content, (shared.content if shared is not None else None)


def _bank_in(text: str, bank: dict) -> bool:
    return all(bank[k] in text for k in ("bankName", "bankAccountNumber", "bankIfsc"))


def test_a_draft_shows_the_live_bank_details_in_the_sheet_and_the_pdf_and_follows_profile_edits(client, world, agency, drinks, fake):
    _save_profile(client, world, **BANK)
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    sheet, preview, download, _ = _views(client, world, d["id"], None)
    assert not sheet["isSnapshot"] and all(sheet["agency"][k] == BANK[k] for k in BANK)
    assert _bank_in(pdf_text(preview), BANK) and _bank_in(pdf_text(download), BANK)
    _save_profile(client, world, **NEW_BANK)                                                           # an edit before issuing is picked up everywhere
    sheet, preview, download, _ = _views(client, world, d["id"], None)
    assert all(sheet["agency"][k] == NEW_BANK[k] for k in NEW_BANK)
    for pdf in (preview, download):
        assert _bank_in(pdf_text(pdf), NEW_BANK) and BANK["bankAccountNumber"] not in pdf_text(pdf)


def test_an_issued_invoice_keeps_the_frozen_agency_and_bank_details_in_the_sheet_and_every_pdf_after_the_profile_is_edited(client, world, agency, drinks, fake):
    _save_profile(client, world, **BANK)
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    iss = issue(client, world, d["id"]).json()
    assert iss["isSnapshot"] and all(iss["agency"][k] == BANK[k] for k in BANK)                        # frozen at issue (needs migration 0041)
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    _save_profile(client, world, displayName="Nila Traders", legalName="Nila Traders", addressLine1="99 New Street", city="Madurai", **NEW_BANK)
    sheet, preview, download, shared = _views(client, world, d["id"], link)
    assert sheet["agency"]["displayName"] == "SRS Agencies" and all(sheet["agency"][k] == BANK[k] for k in BANK)
    for pdf in (preview, download, shared):
        t = pdf_text(pdf)
        assert _bank_in(t, BANK) and "SRS Agencies" in t and "Vayakkadu" in t
        assert NEW_BANK["bankAccountNumber"] not in t and NEW_BANK["bankName"] not in t and "Nila Traders" not in t and "99 New Street" not in t
    d2 = draft(client, world, [L(drinks["fanta"], cases=1)])                                           # a new invoice follows the new profile
    assert _bank_in(pdf_text(client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content), NEW_BANK)
    issue(client, world, d2["id"])
    assert all(get(client, world, d2["id"]).json()["agency"][k] == NEW_BANK[k] for k in NEW_BANK)
    assert all(get(client, world, d["id"]).json()["agency"][k] == BANK[k] for k in BANK)               # and the first one is still untouched


def test_the_sheet_and_all_pdfs_resolve_the_same_invoice_and_the_same_bytes_for_an_issued_version(client, world, agency, drinks, fake):
    _save_profile(client, world, **BANK)
    d = draft(client, world, [L(drinks["coca"], cases=2), L(drinks["fanta"], pieces=5)])
    draft_view = _views(client, world, d["id"], None)
    assert "DRAFT" in pdf_text(draft_view[1]) and draft_view[1] != b"" and draft_view[0]["status"] == "DRAFT"
    iss = issue(client, world, d["id"]).json()
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    sheet, preview, download, shared = _views(client, world, d["id"], link)
    assert sheet["status"] == "ISSUED" and sheet["invoiceNumber"] == iss["invoiceNumber"]
    assert preview == download == client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content      # Preview, Download and a repeat: identical bytes for one issued version
    for pdf in (preview, download, shared):
        t = pdf_text(pdf)
        assert sheet["invoiceNumber"] in t and sheet["buyer"]["shopName"] in t and sheet["agency"]["displayName"] in t and _bank_in(t, BANK) and "Prices Inclusive of GST" in t and "DRAFT" not in t


def test_an_invoice_issued_before_the_bank_details_were_frozen_never_gets_them_from_the_live_profile(client, world, agency, drinks, fake):
    from tests.conftest import _PROPOSED_DIR, _run_sql
    import os
    _save_profile(client, world, **BANK)
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    _run_sql(open(os.path.join(_PROPOSED_DIR, "0041_invoice_snapshot_bank_details.down.sql"), encoding="utf-8").read())      # the issue function as it was before 0041: no bank_* keys in the snapshot
    try:
        issue(client, world, d["id"])
    finally:
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0041_invoice_snapshot_bank_details.up.sql"), encoding="utf-8").read())
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    sheet, preview, download, shared = _views(client, world, d["id"], link)
    assert not any(sheet["agency"].get(k) for k in BANK)                                                 # documented rule: a key the snapshot never had stays absent
    for pdf in (preview, download, shared):
        t = pdf_text(pdf)
        assert "Bank Details" not in t and BANK["bankAccountNumber"] not in t and BANK["bankIfsc"] not in t       # the same on the sheet and on every PDF, although the live profile has bank details
        assert pdf[:5] == b"%PDF-"


def test_missing_bank_details_are_handled_safely_in_drafts_issued_invoices_and_every_pdf(client, world, agency, drinks, fake):
    _save_profile(client, world, bankName="", bankAccountNumber="", bankIfsc="")
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert "Bank Details" not in pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)
    issue(client, world, d["id"])
    link = client.post(f"{API}/invoices/{d['id']}/share", headers=H(client, world, "office"), json={}).json()["url"]
    sheet, preview, download, shared = _views(client, world, d["id"], link)
    assert not any(sheet["agency"].get(k) for k in BANK)
    for pdf in (preview, download, shared):
        assert pdf[:5] == b"%PDF-" and "Bank Details" not in pdf_text(pdf) and "None" not in pdf_text(pdf)
