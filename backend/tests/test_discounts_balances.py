"""Discounts, complementary goods, carry-forward balances, payment allocation, buyer GST and the customer's own shop profile (migration 0029 + the shop API).
Test database only; prices here are test values."""
import pytest
from decimal import Decimal as D

from tests.conftest import osql
from tests.test_invoices import API, H, L, agency, draft, drinks, fake, get, issue, pdf_text  # noqa: F401  (fixtures)


def dsc(kind, value, reason=None):
    return {"type": kind, "value": str(value), "reason": reason}


def put(client, world, iid, who="office", **body):
    return client.put(f"{API}/invoices/{iid}", headers=H(client, world, who), json=body)


def total(client, world, iid):
    j = get(client, world, iid).json()
    return D(str(j["subtotal"])), D(str(j["discountTotal"] or 0)), D(str(j["grandTotal"]))


# ---------------------------------------------------------------- discounts --------------------------------------------------------------------------------------

def test_fixed_discount_is_taken_off_the_bill_and_audited(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=2)], discount=dsc("FIXED", "100.00", "Festival offer"))   # 2 x 910 = 1820
    sub, disc, grand = total(client, world, d["id"])
    assert (sub, disc, grand) == (D("1820.00"), D("100.00"), D("1720.00"))
    j = get(client, world, d["id"]).json()
    assert j["discountType"] == "FIXED" and D(str(j["discountValue"])) == D("100.00") and j["discountReason"] == "Festival offer" and j["discountSource"] == "INVOICE"
    assert j["discountAppliedByName"] == "Office User" and j["discountAppliedAt"]
    rows = osql("select after_data from audit_logs where action = 'invoice.discount_applied' and entity_id = :i", i=d["id"])
    assert rows and rows[-1][0]["type"] == "FIXED" and rows[-1][0]["amount"] == "100.00" and rows[-1][0]["reason"] == "Festival offer"


def test_percentage_discount_rounds_to_the_paisa_and_reaches_the_pdf(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1, pieces=3, rate="910.00")], discount=dsc("PERCENT", "5"))   # 910 + 3 x 37.92 = 1023.76 ; 5% = 51.19
    sub, disc, grand = total(client, world, d["id"])
    assert sub == D("1023.76") and disc == D("51.19") and grand == D("973")     # 972.57 rounds to 973.00 (round-off 0.43)
    iss = issue(client, world, d["id"])
    assert iss.status_code == 200
    t = pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)
    assert "Discount (5%)" in t and "51.19" in t and "Gross Product Amount" in t and "Current Invoice Amount" in t


@pytest.mark.parametrize("disc", [dsc("PERCENT", "100.01"), dsc("PERCENT", "-1"), dsc("FIXED", "-5"), dsc("FIXED", "10.005"), dsc("FIXED", "0")])
def test_bad_discounts_are_rejected_by_the_api(client, world, agency, drinks, disc):
    r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(drinks["coca"], cases=1)], "discount": disc})
    assert r.status_code == 422


def test_fixed_discount_above_the_bill_is_refused_and_nothing_is_stored(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    r = put(client, world, d["id"], discount=dsc("FIXED", "910.01"))
    assert r.status_code in (400, 409, 422), r.text
    assert total(client, world, d["id"])[1] == D("0")


def test_discount_is_not_applied_twice_on_resave_and_issue(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=2)], discount=dsc("FIXED", "100"))
    for _ in range(3):
        assert put(client, world, d["id"], lines=[L(drinks["coca"], cases=2)]).status_code == 200
        assert total(client, world, d["id"]) == (D("1820.00"), D("100.00"), D("1720.00"))
    assert issue(client, world, d["id"]).status_code == 200
    assert total(client, world, d["id"]) == (D("1820.00"), D("100.00"), D("1720.00"))
    assert put(client, world, d["id"], discount=dsc("FIXED", "5")).status_code == 409   # an issued invoice is immutable


def test_none_removes_the_discount(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=2)], discount=dsc("PERCENT", "10"))
    assert total(client, world, d["id"])[1] == D("182.00")
    assert put(client, world, d["id"], discount=dsc("NONE", "0")).status_code == 200
    assert total(client, world, d["id"])[1] == D("0")


def test_only_admin_and_office_can_discount_or_give_free_goods(client, world, agency, drinks):
    body = {"customerId": str(world.cust1), "lines": [L(drinks["coca"], cases=1)]}
    r = client.post(f"{API}/invoices", headers=H(client, world, "salesman"), json={**body, "discount": dsc("FIXED", "10")})
    assert r.status_code in (400, 403), r.text
    r = client.post(f"{API}/invoices", headers=H(client, world, "salesman"), json={"customerId": str(world.cust1), "lines": [L(drinks["coca"], cases=1, line_type="COMPLEMENTARY")]})
    assert r.status_code in (400, 403), r.text
    assert client.post(f"{API}/invoices", headers=H(client, world, "admin"), json={**body, "discount": dsc("FIXED", "10")}).status_code == 201


def test_discount_is_shared_across_lines_and_no_tax_is_worked_out(client, world, agency, drinks):
    osql("insert into hsn_tax_codes (hsn_code, description, tax_rate, cgst_rate, sgst_rate, igst_rate) values ('22029999', 'test', 12, 6, 6, 12) on conflict do nothing")
    osql("update products set hsn_code = '22029999' where id in (:a, :b)", a=drinks["coca"], b=drinks["fanta"])
    osql("update customers set state = 'Tamil Nadu' where id = :c", c=world.cust1)
    try:
        d = draft(client, world, [L(drinks["coca"], cases=1), L(drinks["fanta"], cases=1)], discount=dsc("FIXED", "182.00"))   # 1820 - 182 = 1638
        j = get(client, world, d["id"]).json()
        assert D(str(j["subtotal"])) == D("1820.00") and D(str(j["discountTotal"])) == D("182.00")
        assert D(str(j["cgstTotal"])) == 0 and D(str(j["sgstTotal"])) == 0 and D(str(j["igstTotal"])) == 0     # even with an HSN code and an active rule: there is no tax switch, so no tax
        assert D(str(j["grandTotal"])) == D("1638") and D(str(j["roundOff"])) == D("0.00")
        assert sum(D(str(x["discountShare"])) for x in j["lines"]) == D("182.00")                                 # the discount is still shared across the lines, nothing lost
    finally:
        osql("update products set hsn_code = null where id in (:a, :b)", a=drinks["coca"], b=drinks["fanta"])
        osql("delete from hsn_tax_codes where hsn_code = '22029999'")
        osql("update customers set state = null where id = :c", c=world.cust1)


# ------------------------------------------------------------ customer policy ----------------------------------------------------------------------------------

def test_shop_policy_is_copied_to_new_drafts_but_never_overrides_the_invoices_own_discount(client, world, agency, drinks):
    r = client.put(f"{API}/customers/{world.cust_user1}/discount-policy", headers=H(client, world, "office"), json={"type": "PERCENT", "value": "5"})
    assert r.status_code == 200 and r.json()["type"] == "PERCENT"
    d1 = draft(client, world, [L(drinks["coca"], cases=2)])                                               # no discount given: the policy applies
    j = get(client, world, d1["id"]).json()
    assert j["discountSource"] == "CUSTOMER_POLICY" and D(str(j["discountTotal"])) == D("91.00")
    d2 = draft(client, world, [L(drinks["fanta"], cases=2)], discount=dsc("FIXED", "50"))                  # a negotiated discount wins
    j = get(client, world, d2["id"]).json()
    assert j["discountSource"] == "INVOICE" and D(str(j["discountTotal"])) == D("50.00")
    d3 = draft(client, world, [L(drinks["sprite"], cases=2)], discount=dsc("NONE", "0"))                   # an explicit "no discount" is respected too
    assert D(str(get(client, world, d3["id"]).json()["discountTotal"] or 0)) == D("0")
    assert put(client, world, d1["id"], lines=[L(drinks["coca"], cases=3)]).status_code == 200            # editing lines keeps the stored discount, not a fresh policy lookup
    client.put(f"{API}/customers/{world.cust_user1}/discount-policy", headers=H(client, world, "office"), json={"type": "NONE", "value": "0"})
    assert D(str(get(client, world, d1["id"]).json()["discountTotal"])) == D("136.50")


def test_policy_is_staff_only(client, world, agency):
    assert client.put(f"{API}/customers/{world.cust_user1}/discount-policy", headers=H(client, world, "salesman"), json={"type": "FIXED", "value": "5"}).status_code == 403
    assert client.put(f"{API}/customers/{world.cust_user1}/discount-policy", headers=H(client, world, "cust_user1"), json={"type": "FIXED", "value": "5"}).status_code == 403


# ---------------------------------------------------------- complementary goods --------------------------------------------------------------------------------

def test_complementary_lines_are_free_separate_and_record_who_authorised_them(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=10), L(drinks["coca"], cases=1, pieces=2, line_type="COMPLEMENTARY")])
    j = get(client, world, d["id"]).json()
    paid, free = [ln for ln in j["lines"] if ln["lineType"] == "ORDERED"][0], [ln for ln in j["lines"] if ln["lineType"] == "COMPLEMENTARY"][0]
    assert paid["quantityPieces"] == 240 and free["quantityPieces"] == 26                       # paid and free stay separate, cases and loose pieces both supported
    assert D(str(free["lineTotal"])) == D("0") and D(str(j["subtotal"])) == D("9100.00")
    assert free["authorisedByName"] == "Office User" and free["authorisedAt"] and paid["authorisedAt"] is None
    first = free["authorisedAt"]
    assert put(client, world, d["id"], lines=[L(drinks["coca"], cases=10), L(drinks["coca"], cases=1, pieces=2, line_type="COMPLEMENTARY")]).status_code == 200
    again = [ln for ln in get(client, world, d["id"]).json()["lines"] if ln["lineType"] == "COMPLEMENTARY"][0]
    assert again["authorisedAt"] == first                                                        # re-saving does not re-stamp an unchanged authorisation
    assert issue(client, world, d["id"]).status_code == 200
    kept = [ln for ln in get(client, world, d["id"]).json()["lines"] if ln["lineType"] == "COMPLEMENTARY"][0]
    assert kept["authorisedAt"] == first and kept["authorisedByName"] == "Office User"          # and issuing keeps it
    assert "Complementary" in pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)


def test_manual_bill_stock_check_counts_paid_and_complementary_pieces_together(client, world, agency):
    p = world.new_product(price="910.00", per_case=24, half=12, quarter=6)
    world.stock(p, 24 * 10 + 5)                                                                  # 245 pieces on hand
    ok = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(p, cases=10), L(p, pieces=5, line_type="COMPLEMENTARY")]})
    assert ok.status_code == 201, ok.text
    over = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "lines": [L(p, cases=10), L(p, pieces=6, line_type="COMPLEMENTARY")]})
    assert over.status_code in (400, 409), over.text


# ------------------------------------------------- outstanding balance + payments ----------------------------------------------------------------------------------

def issued(client, world, lines, **kw):
    d = draft(client, world, lines, **kw)
    assert issue(client, world, d["id"]).status_code == 200
    return d["id"]


def pay(client, world, iid, amount, who="office", method="CASH"):
    return client.post(f"{API}/invoices/{iid}/payments", headers=H(client, world, who), json={"amount": str(amount), "method": method})


def test_previous_balance_is_carried_forward_separately_and_never_double_counted(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])                       # 910, unpaid
    b = draft(client, world, [L(drinks["fanta"], cases=2)], discount=dsc("FIXED", "100"))   # 1820 - 100 = 1720
    j = get(client, world, b["id"]).json()
    assert D(str(j["grandTotal"])) == D("1720") and D(str(j["previousOutstanding"])) == D("910") and D(str(j["totalPayable"])) == D("2630")
    assert D(str(j["subtotal"])) == D("1820.00")                                  # the old balance is never merged into the product subtotal
    assert issue(client, world, b["id"]).status_code == 200
    j = get(client, world, b["id"]).json()
    assert D(str(j["remainingBalance"])) == D("2630")
    t = pdf_text(client.get(f"{API}/invoices/{b['id']}/pdf", headers=H(client, world, "office")).content)
    for needle in ("Previous Outstanding", "Rs.910.00", "Current Invoice Amount", "Rs.1,720.00", "Total Payable", "Rs.2,630.00", "Payment Received", "Remaining Balance"):
        assert needle in t, needle
    c = draft(client, world, [L(drinks["sprite"], cases=1)])                       # a third bill sees 910 + 1720, not more
    assert D(str(get(client, world, c["id"]).json()["previousOutstanding"])) == D("2630")
    assert a


def test_partial_payments_reduce_what_is_owed_and_settle_in_full(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    assert pay(client, world, a, "300").status_code == 201
    assert pay(client, world, a, "200").status_code == 201                        # several payments settle one invoice
    j = get(client, world, a).json()
    assert j["displayStatus"] == "PARTIALLY_PAID" and D(str(j["outstanding"])) == D("410") and len(j["payments"]) == 2
    assert pay(client, world, a, "410.01", method="UPI").status_code == 409                     # more than owed is refused
    assert pay(client, world, a, "410").status_code == 201
    assert get(client, world, a).json()["displayStatus"] == "PAID"
    assert pay(client, world, a, "1", method="UPI").status_code == 409                          # nothing left to pay: no duplicate settlement


def test_payment_example_from_the_brief(client, world, agency, drinks):
    """Previous 500, bill 1200 less 100 discount, 300 paid now -> total 1600, remaining 1300."""
    p = world.new_product(price="100.00", per_case=10, half=5, quarter=3)
    world.stock(p, 100000)
    a = issued(client, world, [L(p, cases=5)])                                    # 500
    b = draft(client, world, [L(p, cases=12)], discount=dsc("FIXED", "100"))      # 1200 - 100 = 1100
    assert D(str(get(client, world, b["id"]).json()["totalPayable"])) == D("1600")
    assert issue(client, world, b["id"]).status_code == 200
    assert pay(client, world, b["id"], "300").status_code == 201
    j = get(client, world, b["id"]).json()
    assert D(str(j["remainingBalance"])) == D("1300") and D(str(j["receivedOnInvoice"])) == D("300")
    t = pdf_text(client.get(f"{API}/invoices/{b['id']}/pdf", headers=H(client, world, "office")).content)
    assert "Rs.1,300.00" in t and "Rs.300.00" in t and a


def test_a_payment_beyond_this_invoice_settles_older_invoices_oldest_first(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])      # 910
    b = issued(client, world, [L(drinks["fanta"], cases=1)])     # 910
    assert pay(client, world, b, "1000").status_code == 201      # 910 to b, 90 overflow to a
    assert D(str(get(client, world, b).json()["outstanding"])) == D("0") and get(client, world, b).json()["displayStatus"] == "PAID"
    assert D(str(get(client, world, a).json()["outstanding"])) == D("820") and get(client, world, a).json()["displayStatus"] == "PARTIALLY_PAID"
    rows = osql("select count(*), sum(allocated_amount) from payment_allocations where invoice_id in (:a, :b)", a=a, b=b)[0]
    assert rows[0] == 2 and rows[1] == D("1000.00")
    assert pay(client, world, b, "820.01", method="UPI").status_code == 409                       # cannot pay more than the customer owes in total
    assert pay(client, world, b, "820").status_code == 201
    assert get(client, world, a).json()["displayStatus"] == "PAID"


def test_customer_sees_their_own_balance_and_payments_but_salesman_sees_no_balances(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    pay(client, world, a, "100")
    own = client.get(f"{API}/invoices/{a}", headers=H(client, world, "cust_user1")).json()
    assert D(str(own["totalPayable"])) == D("910") and len(own["payments"]) == 1
    assert client.get(f"{API}/invoices/{a}", headers=H(client, world, "cust_user2")).status_code == 404
    sm = client.get(f"{API}/invoices/{a}", headers=H(client, world, "salesman"))
    if sm.status_code == 200:
        assert sm.json()["totalPayable"] is None and sm.json()["remainingBalance"] is None and sm.json()["payments"] == []


# ---------------------------------------------------------------- GST on invoices --------------------------------------------------------------------------------

def test_buyer_gst_comes_from_the_customer_profile_and_prints_on_the_invoice(client, world, agency, drinks):
    gst = "33AAAPL1234C1Z5"
    assert client.patch(f"{API}/customers/me", headers=H(client, world, "cust_user1"), json={"gstin": gst}).status_code == 200
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert get(client, world, d["id"]).json()["buyer"]["gstin"] == gst
    assert issue(client, world, d["id"]).status_code == 200
    client.patch(f"{API}/customers/me", headers=H(client, world, "cust_user1"), json={"clearGstin": True})   # a later change does not rewrite the issued invoice
    t = pdf_text(client.get(f"{API}/invoices/{d['id']}/pdf", headers=H(client, world, "office")).content)
    assert "GSTIN        : " + gst in t or gst in t
    assert "GSTIN NO: 33BBUPK9981Q1ZC" in t                                    # the agency's own GST stays separate
    d2 = draft(client, world, [L(drinks["fanta"], cases=1)])
    assert get(client, world, d2["id"]).json()["buyer"]["gstin"] is None      # no GST on the profile: blank, nothing invented
    assert "GSTIN        :" in pdf_text(client.get(f"{API}/invoices/{d2['id']}/pdf", headers=H(client, world, "office")).content)


# ------------------------------------------------------- customer's own profile ---------------------------------------------------------------------------------

def test_customer_edits_only_their_own_shop(client, world, agency):
    me = client.get(f"{API}/customers/me", headers=H(client, world, "cust_user1")).json()
    assert me["shopName"] == "Test Shop One" and me["customerId"] == str(world.cust1)
    r = client.patch(f"{API}/customers/me", headers=H(client, world, "cust_user1"),
                     json={"shopName": "Corrected Shop", "ownerName": "New Owner", "address": "12 New Street", "city": "Salem", "postalCode": "636001", "gstin": "33AAAPL1234C1Z5"})
    assert r.status_code == 200 and r.json()["shopName"] == "Corrected Shop" and r.json()["address"] == "12 New Street"
    assert osql("select shop_name from customers where id = :c", c=world.cust2)[0][0] == "Test Shop Two"      # nobody else's shop changed
    assert r.json()["customerCode"] == me["customerCode"] and r.json()["phone"] == me["phone"]               # untouched fields are preserved
    rows = osql("select after_data from audit_logs where action = 'customer.profile_self_updated' and entity_id = :c", c=world.cust1)
    assert rows and "shop_name" in rows[-1][0]["fields"]


def test_customer_profile_validation_and_roles(client, world, agency):
    h = H(client, world, "cust_user1")
    assert client.patch(f"{API}/customers/me", headers=h, json={"gstin": "not-a-gst"}).status_code == 422
    assert client.patch(f"{API}/customers/me", headers=h, json={"postalCode": "12"}).status_code == 422
    assert client.patch(f"{API}/customers/me", headers=h, json={"shopName": ""}).status_code == 422
    assert client.patch(f"{API}/customers/me", headers=h, json={"latitude": "95", "longitude": "10"}).status_code == 422
    assert client.patch(f"{API}/customers/me", headers=h, json={"latitude": "11.5"}).status_code == 422          # one coordinate alone
    for who in ("office", "admin", "salesman"):                                                                  # staff correct customers through /users/{id}; they have no shop of their own
        assert client.get(f"{API}/customers/me", headers=H(client, world, who)).status_code == 403
        assert client.patch(f"{API}/customers/me", headers=H(client, world, who), json={"shopName": "x"}).status_code == 403
    assert client.get(f"{API}/customers/me").status_code in (401, 403)


def test_phone_and_email_need_the_current_password_and_stay_unique(client, world, agency):
    h = H(client, world, "cust_user1")
    assert client.patch(f"{API}/customers/me", headers=h, json={"email": "new.shop@example.com"}).status_code == 400
    assert client.patch(f"{API}/customers/me", headers=h, json={"email": "new.shop@example.com", "currentPassword": "wrong-password"}).status_code == 400
    from tests.conftest import PW
    ok = client.patch(f"{API}/customers/me", headers=h, json={"email": "new.shop@example.com", "currentPassword": PW})
    assert ok.status_code == 200 and ok.json()["email"] == "new.shop@example.com"
    other = osql("select phone from users where id = :u", u=world.cust_user2)[0][0]
    assert client.patch(f"{API}/customers/me", headers=h, json={"phone": other, "currentPassword": PW}).status_code == 409


def test_address_and_coordinates_are_independent(client, world, agency):
    h = H(client, world, "cust_user1")
    r = client.patch(f"{API}/customers/me", headers=h, json={"latitude": "11.489236", "longitude": "77.893045"})
    assert r.status_code == 200 and r.json()["address"] == "Test Street" and r.json()["latitude"] == 11.489236      # the pin moves, the typed address stays
    r = client.patch(f"{API}/customers/me", headers=h, json={"address": "Near the bus stand"})
    assert r.json()["address"] == "Near the bus stand" and r.json()["latitude"] == 11.489236 and r.json()["longitude"] == 77.893045   # the address changes, the pin stays
    r = client.patch(f"{API}/customers/me", headers=h, json={"clearLocation": True})
    assert r.json()["latitude"] is None and r.json()["address"] == "Near the bus stand"


def test_staff_correct_a_customers_details_but_salesmen_cannot(client, world, agency):
    r = client.patch(f"{API}/users/{world.cust_user1}", headers=H(client, world, "office"), json={"shopName": "Fixed By Office", "gstin": "33AAAPL1234C1Z5"})
    assert r.status_code == 200 and r.json()["customer"]["shopName"] == "Fixed By Office"
    assert client.patch(f"{API}/users/{world.cust_user1}", headers=H(client, world, "salesman"), json={"shopName": "Nope"}).status_code == 403
    assert client.patch(f"{API}/users/{world.cust_user1}", headers=H(client, world, "cust_user2"), json={"shopName": "Nope"}).status_code == 403


# ----------------------------------------------------------- demo-route purge ----------------------------------------------------------------------------------------

def test_the_route_purge_migration_is_a_no_op_when_the_demo_routes_are_absent_and_never_touches_other_routes():
    import os
    from tests.conftest import _run_sql
    before = osql("select count(*) from routes")[0][0]
    sql = open(os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed", "0028_purge_demo_routes.up.sql"), encoding="utf-8").read()
    _run_sql(sql)
    _run_sql(sql)                                                                   # safe to run twice
    assert osql("select count(*) from routes")[0][0] == before
    assert osql("select count(*) from routes where route_code in ('R001','R002','R003') and route_name like '[DEMO] Route %'")[0][0] == 0
