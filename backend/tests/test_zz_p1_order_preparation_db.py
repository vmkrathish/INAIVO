"""P1 (order preparation, overall bill discount, REJECTED orders, guarded invoice generation) at the DATABASE level. Test database only.
Every test runs with the feature flag ON through the `flow_on` fixture, which always switches it OFF again: the flag defaults to OFF and must never leak into other tests."""
import threading
import uuid
from decimal import Decimal

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, hdr, login, osql, run

API = "/api/v1"
PROFILE = {"legalName": "SRS Agencies", "displayName": "SRS Agencies", "gstin": "33BBUPK9981Q1ZC", "addressLine1": "Vayakkadu", "addressLine2": "Mavelipalayam", "city": "Sankagiri",
           "state": "Tamil Nadu", "postalCode": "637301", "phone": "9865882977", "email": "srsagenciesandco@gmail.com", "invoicePrefix": "INV", "ownerName": "Test Owner", "district": "Salem"}


def state(e: DBAPIError) -> str:
    return getattr(e.orig, "sqlstate", None) or getattr(getattr(e.orig, "diag", None), "sqlstate", "")


@pytest.fixture
def flow_on():
    osql("insert into app_settings (setting_key, setting_value) values ('orders.preparation_flow', 'true'::jsonb) "
         "on conflict (setting_key) do update set setting_value = excluded.setting_value")
    yield
    osql("delete from app_settings where setting_key = 'orders.preparation_flow'")


def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def unit(product, code):
    return str(osql("select id from product_packaging_options where product_id = :p and unit_code = :c", p=product, c=code)[0][0])


def ctx(world, who):
    return {"admin": (world.admin, "ADMIN"), "office": (world.office, "OFFICE_STAFF"), "salesman": (world.salesman, "SALESMAN"),
            "cust_user1": (world.cust_user1, "CUSTOMER"), "cust_user2": (world.cust_user2, "CUSTOMER")}[who]


def call(world, who, sql, **p):
    u, r = ctx(world, who)
    with app_conn(user_id=u, role=r, commit=True) as c:
        return run(c, sql, **p)


def refused(world, who, sql, code=None, **p):
    with pytest.raises(DBAPIError) as ei:
        call(world, who, sql, **p)
    if code:
        assert state(ei.value) == code, (state(ei.value), str(ei.value)[:200])
    return str(ei.value)


def submitted_order(client, world, cases=2, loose=0, product=None, who="cust_user1", stock=500):
    """A SUBMITTED customer order (through the real API), with godown stock for it."""
    product = product or world.product
    if stock:
        world.stock(product, stock)
    items = [{"productId": str(product), "packagingOptionId": unit(product, "CASE"), "quantity": cases}]
    if loose:
        items.append({"productId": str(product), "packagingOptionId": unit(product, "PIECE"), "quantity": loose})
    r = client.post(f"{API}/orders", headers={**H(client, world, who), "Idempotency-Key": uuid.uuid4().hex}, json={"items": items})
    assert r.status_code == 201, r.text
    return r.json()["id"]


def confirmed_order(client, world, **kw):
    oid = submitted_order(client, world, **kw)
    r = client.post(f"{API}/orders/{oid}/confirm", headers=H(client, world, "office"), json={})
    assert r.status_code == 200, r.text
    return oid


def rev(oid):
    return int(osql("select billing_rev from orders where id = :o", o=oid)[0][0])


def items(oid):
    return osql("select id, quantity_pieces, prepared_pieces, fulfilled_pieces from order_items where order_id = :o order by quantity_pieces desc, id", o=oid)


def prepare(world, oid, per_item: dict | None = None, confirm=True, who="office"):
    """start, optionally set prepared pieces per item index, optionally confirm."""
    call(world, who, "select order_prepare_start(:o)", o=oid)
    if per_item:
        rows = items(oid)
        lines = [{"orderItemId": str(rows[i][0]), "preparedPieces": n} for i, n in per_item.items()]
        import json
        call(world, who, "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps(lines), r=rev(oid))
    if confirm:
        call(world, who, "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))


def discount(world, oid, typ=None, val=0, reason="negotiated", who=None, confirm=True):
    who = who or ("admin" if typ else "office")   # W1: only an administrator authorises a discount; "no discount" stays a plain staff step
    call(world, who, "select order_discount_set(:o, :t, :v, :r, :x)", o=oid, t=typ, v=val, r=reason, x=rev(oid))
    if confirm:
        call(world, who, "select order_discount_confirm(:o, :x)", o=oid, x=rev(oid))


def generate(world, oid, who="office"):
    return call(world, who, "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=uuid.uuid4().hex)[0][0]


def reservation(item_id):
    r = osql("select reserved_pieces, consumed_pieces, released_pieces, status from stock_reservations where order_item_id = :i", i=item_id)[0]
    return tuple(r)


def movements_count(oid):
    return osql("select count(*) from stock_movements where reference_id = :o or reference_id in (select id from order_fulfilments where order_id = :o)", o=oid)[0][0]


def balance(world, product=None):
    return int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p", l=world.godown, p=product or world.product)[0][0])


# ---- the flag ------------------------------------------------------------------------------------------------------------------------------------------------------

def test_every_new_function_refuses_while_the_flag_is_off_which_is_the_default(client, world):
    oid = confirmed_order(client, world)
    assert osql("select order_flow_enabled()")[0][0] is False
    refused(world, "office", "select order_prepare_start(:o)", "55000", o=oid)
    refused(world, "office", "select order_reject(:o, 'no', null)", "55000", o=oid)
    assert osql("select preparation_status from orders where id = :o", o=oid)[0][0] is None


# ---- preparation and reservations ---------------------------------------------------------------------------------------------------------------------------

def test_preparing_less_releases_only_the_reservation_without_any_stock_movement(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)                                  # 27 pieces reserved
    it = items(oid)[0]
    before_bal, before_moves = balance(world), movements_count(oid)
    assert reservation(it[0]) == (27, 0, 0, "ACTIVE")
    prepare(world, oid, {0: 18})
    assert reservation(it[0]) == (27, 0, 9, "ACTIVE")
    assert osql("select preparation_status, prepared_subtotal from orders where id = :o", o=oid)[0] == ("PREPARED", Decimal("600.00"))
    assert balance(world) == before_bal and movements_count(oid) == before_moves   # no ledger movement, no balance change
    ev = osql("select event, pieces from stock_reservation_events where order_id = :o order by created_at, id", o=oid)
    assert [tuple(e) for e in ev] == [("RESERVED", 27), ("RELEASED", 9)]
    assert osql("select inv_reserved(:p, :l)", p=world.product, l=world.godown)[0][0] >= 18


def test_repeating_the_same_preparation_changes_nothing_and_does_not_bump_the_revision(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepare(world, oid, {0: 9}, confirm=False)
    r = rev(oid)
    import json
    rows = items(oid)
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": str(rows[0][0]), "preparedPieces": 9}]), r=r)
    assert rev(oid) == r
    call(world, "office", "select order_prepare_start(:o)", o=oid)                 # start twice: still one preparation
    assert rev(oid) == r


def test_preparation_bounds_and_who_may_prepare(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    call(world, "office", "select order_prepare_start(:o)", o=oid)
    import json
    it = str(items(oid)[0][0])
    def setp(n, r=None, who="office"):
        return refused(world, who, "select order_prepare_set(:o, cast(:l as jsonb), :r)", None, o=oid, l=json.dumps([{"orderItemId": it, "preparedPieces": n}]), r=r if r is not None else rev(oid))
    setp(19)                                                                       # more than ordered
    setp(-1)
    with pytest.raises(DBAPIError) as ei:
        call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": str(uuid.uuid4()), "preparedPieces": 1}]), r=rev(oid))
    assert state(ei.value) == "22023"
    setp(5, r=rev(oid) + 7).__class__                                              # stale revision
    for who in ("salesman", "cust_user1"):
        refused(world, who, "select order_prepare_start(:o)", "42501", o=oid)
        setp(5, who=who)
    # all zero cannot be confirmed
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": it, "preparedPieces": 0}]), r=rev(oid))
    refused(world, "office", "select order_prepare_confirm(:o, :r)", "22023", o=oid, r=rev(oid))


def test_a_stale_revision_is_refused_with_the_serialisation_code(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    call(world, "office", "select order_prepare_start(:o)", o=oid)
    old = rev(oid)
    prepare_rows = items(oid)
    import json
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": str(prepare_rows[0][0]), "preparedPieces": 10}]), r=old)
    refused(world, "admin", "select order_prepare_confirm(:o, :r)", "40001", o=oid, r=old)


def test_raising_a_prepared_quantity_takes_the_reservation_back_only_if_stock_allows_it(client, world, flow_on):
    import json
    prod = world.new_product()
    oid = confirmed_order(client, world, cases=2, product=prod, stock=27)          # 27 in stock, 18 reserved
    it = items(oid)[0]
    def set_and_confirm(n):
        call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": str(it[0]), "preparedPieces": n}]), r=rev(oid))
        call(world, "office", "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))
    call(world, "office", "select order_prepare_start(:o)", o=oid)
    set_and_confirm(9)
    assert reservation(it[0]) == (18, 0, 9, "ACTIVE")
    set_and_confirm(18)                                                            # free stock exists: taken back
    assert reservation(it[0]) == (18, 0, 0, "ACTIVE")
    set_and_confirm(9)
    other = confirmed_order(client, world, cases=2, product=prod, who="cust_user2", stock=0)   # another shop now holds the freed 18 pieces
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": str(it[0]), "preparedPieces": 18}]), r=rev(oid))
    refused(world, "office", "select order_prepare_confirm(:o, :r)", "23514", o=oid, r=rev(oid))
    assert reservation(it[0]) == (18, 0, 9, "ACTIVE")                              # the refused confirm changed nothing (one transaction)
    assert osql("select preparation_status from orders where id = :o", o=oid)[0][0] == "IN_PREPARATION"
    call(world, "admin", "select order_cancel(:o, 'test')", o=other)
    call(world, "office", "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))
    assert reservation(it[0]) == (18, 0, 0, "ACTIVE")


# ---- overall bill discount ----------------------------------------------------------------------------------------------------------------------------------

@pytest.mark.parametrize("typ,val,expected", [("PERCENT", 10, "60.00"), ("PERCENT", "12.5", "75.00"), ("FIXED", "45.50", "45.50"), (None, 0, "0.00"), ("NONE", 0, "0.00")])
def test_the_discount_is_calculated_by_the_database_to_two_decimals(client, world, flow_on, typ, val, expected):
    oid = confirmed_order(client, world, cases=2)                                  # 2 cases x 300.00 = 600.00
    prepare(world, oid)
    discount(world, oid, typ, val)
    row = osql("select discount_type, discount_amount, final_amount, prepared_subtotal from orders where id = :o", o=oid)[0]
    assert row[1] == Decimal(expected) and row[3] == Decimal("600.00")
    assert row[2] == (Decimal("600.00") - Decimal(expected)).quantize(Decimal("1"), rounding="ROUND_HALF_UP")


def test_discount_limits_roles_and_internal_record(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepare(world, oid)
    for typ, val in (("PERCENT", 101), ("FIXED", "600.01"), ("PERCENT", "1.234"), ("FIXED", -1), ("COUPON", 5)):
        refused(world, "admin", "select order_discount_set(:o, :t, :v, 'x', :r)", "22023", o=oid, t=typ, v=val, r=rev(oid))
    for who in ("salesman", "cust_user1"):
        refused(world, who, "select order_discount_set(:o, 'PERCENT', 5, 'x', :r)", "42501", o=oid, r=rev(oid))
    discount(world, oid, "PERCENT", 10, reason="loyal shop", who="admin")
    d = osql("select discount_reason, discount_applied_by, discount_confirmed_by from order_billing_internal where order_id = :o", o=oid)[0]
    assert d[0] == "loyal shop" and d[1] == world.admin and d[2] == world.admin
    assert osql("select count(*) from audit_logs where entity_id = :o and action in ('order.discount_set', 'order.discount_confirmed')", o=oid)[0][0] == 2


def test_changing_quantities_after_a_discount_clears_its_confirmation_and_recalculates_it(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)
    prepare(world, oid)
    discount(world, oid, "PERCENT", 10)
    assert osql("select discount_amount from orders where id = :o", o=oid)[0][0] == Decimal("90.00")
    import json
    it = str(items(oid)[0][0])
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": it, "preparedPieces": 18}]), r=rev(oid))
    row = osql("select preparation_status, discount_type, discount_amount, final_amount, discount_confirmed_rev, prepared_subtotal from orders where id = :o", o=oid)[0]
    assert row[0] == "IN_PREPARATION" and row[1] is None and row[2] is None and row[3] is None and row[4] is None and row[5] == Decimal("600.00")
    assert osql("select draft_discount_amount from order_billing_internal where order_id = :o", o=oid)[0][0] == Decimal("60.00")    # recalculated, awaiting confirmation
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))
    call(world, "office", "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))   # prepared again, still no confirmed discount for this revision
    # W1: re-confirming a (changed) discount is the administrator's decision
    call(world, "admin", "select order_discount_confirm(:o, :r)", o=oid, r=rev(oid))
    assert osql("select discount_amount, final_amount from orders where id = :o", o=oid)[0] == (Decimal("60.00"), Decimal("540"))


# ---- invoice generation from prepared quantities ------------------------------------------------------------------------------------------------------------

def invoice_row(inv):
    return osql("""select i.order_id, i.source_type, i.status, v.subtotal, v.discount_total, v.discount_type, v.discount_value, v.discount_reason, v.discount_source, v.grand_total,
                   v.cgst_total + v.sgst_total + v.igst_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i""", i=inv)[0]


def invoice_lines(inv):
    return [tuple(r) for r in osql("""select it.order_item_id, it.quantity_pieces, it.line_type from invoice_items it join invoices i on i.current_version_id = it.invoice_version_id
                                      where i.id = :i order by it.order_item_id""", i=inv)]


def test_the_invoice_is_built_from_prepared_quantities_with_the_exact_approved_discount_and_no_tax(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2, loose=4)                          # item 0: 18 pieces (2 cases), item 1: 4 loose pieces
    rows = items(oid)
    prepare(world, oid, {0: 9, 1: 0})                                               # half the cases, no loose pieces: the zero line must not reach the invoice
    discount(world, oid, "PERCENT", 10, reason="internal: do not show")
    inv = generate(world, oid)
    o = osql("select prepared_subtotal, discount_amount, final_amount from orders where id = :o", o=oid)[0]
    assert tuple(o) == (Decimal("300.00"), Decimal("30.00"), Decimal("270"))
    r = invoice_row(inv)
    assert str(r[0]) == str(oid) and r[1] == "ORDER" and r[2] == "DRAFT"
    assert (r[3], r[4], r[5], r[6], r[9], r[10]) == (Decimal("300.00"), Decimal("30.00"), "PERCENT", Decimal("10.00"), Decimal("270.00"), 0)
    assert r[7] is None and r[8] == "INVOICE"                                       # the internal reason never reaches the (customer-readable) invoice; no customer policy is copied
    assert invoice_lines(inv) == [(rows[0][0], 9, "ORDERED")]
    assert str(osql("select invoice_id from order_billing_internal where order_id = :o", o=oid)[0][0]) == str(inv)
    assert str(generate(world, oid)) == str(inv)                                              # the same request again returns the same invoice
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 1


def test_loose_piece_lines_match_the_invoice_amount_rule_exactly(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2, loose=4)
    prepare(world, oid)                                                             # everything as ordered: 2 cases + 4 loose pieces
    discount(world, oid, "FIXED", "13.33")
    inv = generate(world, oid)                                                      # the function itself verifies subtotal / discount / total against the invoice and would have raised
    r = invoice_row(inv)
    assert r[3] == osql("select prepared_subtotal from orders where id = :o", o=oid)[0][0] == Decimal("733.32")
    assert (r[4], r[9]) == (Decimal("13.33"), Decimal("720.00"))


def test_generation_needs_a_confirmed_preparation_and_a_confirmed_discount_for_the_current_revision(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))      # not even started
    prepare(world, oid, confirm=False)
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))      # not confirmed
    call(world, "office", "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))      # discount (or none) not confirmed
    for who in ("salesman", "cust_user1"):
        refused(world, who, "select order_generate_invoice(:o, :r, null)", "42501", o=oid, r=rev(oid))
    discount(world, oid, None, 0)
    inv = generate(world, oid)
    assert invoice_row(inv)[4] == Decimal("0.00") and invoice_row(inv)[5] is None


def test_an_invoice_cannot_be_issued_unless_it_matches_the_order_and_synchronisation_repairs_it(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)
    prepare(world, oid, {0: 18})
    discount(world, oid, "FIXED", 50)
    inv = generate(world, oid)
    rows = items(oid)
    pid, opt = osql("select product_id, packaging_option_id from order_items where id = :i", i=rows[0][0])[0]
    import json
    def edit(pieces):
        line = {"product_id": str(pid), "packaging_option_id": str(opt), "quantity_pieces": pieces, "rate_per_case": "300.00", "line_type": "ORDERED", "order_item_id": str(rows[0][0])}
        call(world, "office", "select invoice_save_draft(:i, cast(:l as jsonb), null, null, null)", i=inv, l=json.dumps([line]))
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    issue = lambda: client.post(f"{API}/invoices/{inv}/issue", headers=H(client, world, "office"), json={})  # noqa: E731
    edit(27)                                                                        # a direct edit behind the order's back
    r = issue()
    assert r.status_code == 409 and "no longer matches its order" in r.text, r.text
    assert osql("select status from invoices where id = :i", i=inv)[0][0] == "DRAFT"
    assert str(call(world, "office", "select order_invoice_sync(:o, :r)", o=oid, r=rev(oid))[0][0]) == str(inv)   # controlled, transactional repair
    assert invoice_lines(inv) == [(rows[0][0], 18, "ORDERED")] and invoice_row(inv)[4] == Decimal("50.00")
    assert str(call(world, "office", "select order_invoice_sync(:o, :r)", o=oid, r=rev(oid))[0][0]) == str(inv)   # repeating it changes nothing
    # the order changes while the invoice is still a draft: the draft is out of step until the order is re-confirmed and synchronised
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l=json.dumps([{"orderItemId": str(rows[0][0]), "preparedPieces": 9}]), r=rev(oid))
    refused(world, "office", "select order_invoice_sync(:o, :r)", "55000", o=oid, r=rev(oid))
    assert issue().status_code == 409
    call(world, "office", "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))
    discount(world, oid, "FIXED", 50)
    call(world, "office", "select order_invoice_sync(:o, :r)", o=oid, r=rev(oid))
    assert invoice_lines(inv) == [(rows[0][0], 9, "ORDERED")] and invoice_row(inv)[9] == Decimal("250.00")
    ok = issue()
    assert ok.status_code == 200, ok.text
    assert osql("select status from orders where id = :o", o=oid)[0][0] == "INVOICED"
    refused(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", "55000", o=oid, l=json.dumps([{"orderItemId": str(rows[0][0]), "preparedPieces": 3}]), r=rev(oid))
    refused(world, "office", "select order_invoice_sync(:o, :r)", "55000", o=oid, r=rev(oid))     # an issued invoice is immutable


def test_a_failed_generation_leaves_nothing_behind(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepare(world, oid)
    discount(world, oid, None, 0)
    osql("update orders set final_amount = final_amount + 1 where id = :o", o=oid)   # the order's approved total no longer matches what the invoice rules produce
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 0
    assert osql("select invoice_id from order_billing_internal where order_id = :o", o=oid)[0][0] is None


# ---- rejection --------------------------------------------------------------------------------------------------------------------------------------------

def test_rejecting_a_submitted_order_needs_a_reason_and_blocks_every_invoice_path(client, world, flow_on):
    oid = submitted_order(client, world, cases=1)
    refused(world, "office", "select order_reject(:o, '  ', null)", "22023", o=oid)
    for who in ("salesman", "cust_user1"):
        refused(world, who, "select order_reject(:o, 'no', null)", "42501", o=oid)
    call(world, "office", "select order_reject(:o, 'Out of range for this route', 'customer owes money')", o=oid)
    call(world, "office", "select order_reject(:o, 'again', null)", o=oid)           # repeating it changes nothing
    row = osql("select o.status, o.rejected_by, r.reason from orders o join order_rejection r on r.order_id = o.id where o.id = :o", o=oid)[0]
    assert row[0] == "REJECTED" and row[1] == world.office and row[2] == "Out of range for this route"
    refused(world, "office", "select order_confirm(:o, null)", "55000", o=oid)
    refused(world, "admin", "select order_cancel(:o, 'x')", "55000", o=oid)
    cust = osql("select customer_id from orders where id = :o", o=oid)[0][0]
    refused(world, "office", "select invoice_create_draft(:c, :o, null, null, null, null)", "55000", o=oid, c=cust)
    refused(world, "office", "insert into invoices (customer_id, order_id, status, source_type, created_by, updated_by) values (:c, :o, 'DRAFT', 'ORDER', :u, :u)", "55000", o=oid, c=cust, u=world.office)
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 0
    # a confirmed order cannot be rejected, and a customer can never mark an order rejected
    conf = confirmed_order(client, world, cases=1)
    refused(world, "office", "select order_reject(:o, 'late', null)", "55000", o=conf)
    sub = submitted_order(client, world, cases=1)
    with pytest.raises(DBAPIError):
        call(world, "cust_user1", "update orders set status = 'REJECTED' where id = :o", o=sub)
    assert osql("select status from orders where id = :o", o=sub)[0][0] == "SUBMITTED"


def test_the_creator_sees_the_rejection_reason_but_never_the_internal_note(client, world, flow_on):
    oid = submitted_order(client, world, cases=1)
    call(world, "office", "select order_reject(:o, 'Product discontinued', 'internal: fraud suspected')", o=oid)
    assert call(world, "cust_user1", "select reason from order_rejection where order_id = :o", o=oid)[0][0] == "Product discontinued"
    assert call(world, "cust_user2", "select count(*) from orders where id = :o", o=oid)[0][0] == 0
    for who in ("cust_user1", "salesman"):
        assert call(world, who, "select count(*) from order_billing_internal")[0][0] == 0
    assert call(world, "office", "select internal_rejection_note from order_billing_internal where order_id = :o", o=oid)[0][0] == "internal: fraud suspected"


# ---- column guards (row-level security does not restrict columns) -------------------------------------------------------------------------------------------

def test_no_application_session_can_write_the_new_columns_directly_not_even_staff(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    it = items(oid)[0][0]
    for who in ("office", "admin"):
        refused(world, who, "update orders set prepared_subtotal = 1 where id = :o", "42501", o=oid)
        refused(world, who, "update orders set discount_type = 'FIXED', discount_value = 1, discount_amount = 1, final_amount = 1 where id = :o", "42501", o=oid)
        refused(world, who, "update order_items set prepared_pieces = 1 where id = :i", "42501", i=it)
    sub = submitted_order(client, world, cases=1)
    refused(world, "cust_user1", "update orders set prepared_subtotal = 1 where id = :o", "42501", o=sub)
    refused(world, "cust_user1", "update orders set billing_rev = 9 where id = :o", "42501", o=sub)
    refused(world, "cust_user1", "update orders set status = 'CANCELLED', rejected_by = null, rejected_at = now() where id = :o", "42501", o=sub)
    call(world, "cust_user1", "update orders set status = 'CANCELLED' where id = :o", o=sub)       # the existing customer cancellation still works
    assert osql("select status from orders where id = :o", o=sub)[0][0] == "CANCELLED"
    assert osql("select prepared_pieces from order_items where id = :i", i=it)[0][0] is None


def test_origin_and_creator_role_come_from_the_session_and_cannot_be_forged(client, world, flow_on):
    oid = submitted_order(client, world, cases=1)
    assert tuple(osql("select origin, created_by_role from orders where id = :o", o=oid)[0]) == ("CUSTOMER", "CUSTOMER")
    n = "T" + uuid.uuid4().hex[:10]
    call(world, "office", "insert into orders (order_number, customer_id, status, subtotal, grand_total, created_by, origin, created_by_role) "
         "values (:n, :c, 'SUBMITTED', 0, 0, :u, 'CUSTOMER', 'CUSTOMER')", n=n, c=world.cust1, u=world.office)
    assert tuple(osql("select origin, created_by_role from orders where order_number = :n", n=n)[0]) == ("OFFICE", "OFFICE_STAFF")
    refused(world, "office", "insert into orders (order_number, customer_id, status, subtotal, grand_total, created_by, discount_type) values (:n, :c, 'SUBMITTED', 0, 0, :u, 'FIXED')", "42501",
            n="T" + uuid.uuid4().hex[:10], c=world.cust1, u=world.office)


# ---- salesman order creation (any active customer, no financial access) ---------------------------------------------------------------------------------------

def insert_as_salesman(world, customer, number=None, **extra):
    cols = {"order_number": number or "S" + uuid.uuid4().hex[:10], "customer_id": customer, "salesman_id": world.salesman, "status": "SUBMITTED", "subtotal": 0, "grand_total": 0,
            "created_by": world.salesman, "order_type": "CUSTOMER_ORDER", **extra}
    sql = f"insert into orders ({', '.join(cols)}) values ({', '.join(':' + k for k in cols)}) returning id"
    return call(world, "salesman", sql, **cols)[0][0]


def test_a_salesman_can_place_an_order_only_for_a_customer_on_his_route_only_while_the_flow_is_on_and_origin_is_forced(client, world, flow_on):
    assert call(world, "salesman", "select app_salesman_can_order_for(:c)", c=world.cust1)[0][0] is True     # cust1 is on his route
    assert call(world, "salesman", "select app_salesman_can_order_for(:c)", c=world.cust2)[0][0] is False    # cust2 is on none of his routes
    assert call(world, "salesman", "select app_salesman_has_customer(:c)", c=world.cust2)[0][0] is False
    with pytest.raises(DBAPIError):
        insert_as_salesman(world, world.cust2)
    oid = insert_as_salesman(world, world.cust1, origin="CUSTOMER", created_by_role="CUSTOMER")
    assert tuple(osql("select origin, created_by_role, salesman_id from orders where id = :o", o=oid)[0]) == ("SALESMAN", "SALESMAN", world.salesman)
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)
    try:
        assert call(world, "salesman", "select app_salesman_can_order_for(:c)", c=world.cust1)[0][0] is False       # an inactive customer is not orderable (the service refuses it; test_zz_f covers the API)
    finally:
        osql("update customers set status = 'ACTIVE' where id = :c", c=world.cust1)
    with pytest.raises(DBAPIError):                                                  # an order created as somebody else is refused
        call(world, "salesman", "insert into orders (order_number, customer_id, salesman_id, status, subtotal, grand_total, created_by, order_type) "
             "values (:n, :c, :s, 'SUBMITTED', 0, 0, :u, 'CUSTOMER_ORDER')", n="S" + uuid.uuid4().hex[:10], c=world.cust2, s=world.salesman, u=world.office)


def test_a_salesman_cannot_place_such_an_order_while_the_flag_is_off(client, world):
    with pytest.raises(DBAPIError):
        insert_as_salesman(world, world.cust2)


def test_the_customer_picker_shows_profile_fields_only_to_staff_and_salesmen(client, world, flow_on):
    for who in ("office", "admin", "salesman"):
        rows = call(world, who, "select * from order_customer_picker(:q, 50)", q="Test Shop One" if who == "salesman" else "Test Shop Two")      # a salesman is offered only his route's customers
        assert rows and set(rows[0]._mapping.keys()) == {"id", "customer_code", "shop_name", "owner_name", "city", "phone"}
    refused(world, "cust_user1", "select * from order_customer_picker(null, 10)", "42501")


# ---- R1: a short-prepared order is delivered and completed on its prepared quantity -----------------------------------------------------------------------------

def fulfil_sql(world, oid, lines, who="office", source="GODOWN"):
    import json
    return call(world, who, "select order_fulfil(:o, :k, :s, null, cast(:l as jsonb))", o=oid, k=uuid.uuid4().hex, s=source, l=json.dumps(lines))


def test_an_order_prepared_short_is_delivered_completely_on_its_prepared_quantity(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)                                    # 27 ordered
    it = items(oid)[0]
    prepare(world, oid, {0: 18})
    before = balance(world)
    refused(world, "office", "select order_fulfil(:o, :k, 'GODOWN', null, cast(:l as jsonb))", "22023", o=oid, k=uuid.uuid4().hex,
            l=f'[{{"orderItemId": "{it[0]}", "pieces": 19}}]')                         # more than prepared
    fulfil_sql(world, oid, [{"orderItemId": str(it[0]), "pieces": 18}])
    assert osql("select status from orders where id = :o", o=oid)[0][0] == "DELIVERED"
    assert reservation(it[0]) == (27, 18, 9, "CONSUMED")
    assert balance(world) == before - 18
    assert int(osql("select inv_reserved(:p, :l)", p=world.product, l=world.godown)[0][0]) >= 0


def test_delivery_waits_for_the_preparation_to_be_confirmed(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    it = items(oid)[0]
    prepare(world, oid, {0: 9}, confirm=False)
    refused(world, "office", "select order_fulfil(:o, :k, 'GODOWN', null, cast(:l as jsonb))", "55000", o=oid, k=uuid.uuid4().hex, l=f'[{{"orderItemId": "{it[0]}", "pieces": 9}}]')


def test_orders_that_were_never_prepared_deliver_exactly_as_before(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    it = items(oid)[0]
    fulfil_sql(world, oid, [{"orderItemId": str(it[0]), "pieces": 9}])
    assert osql("select status from orders where id = :o", o=oid)[0][0] == "PARTIALLY_DELIVERED"
    fulfil_sql(world, oid, [{"orderItemId": str(it[0]), "pieces": 9}])
    assert osql("select status from orders where id = :o", o=oid)[0][0] == "DELIVERED"


# ---- with the flow on, the old order-invoice paths are closed but MANUAL invoices and direct sales are untouched ------------------------------------------------------

def test_with_the_flow_on_legacy_order_invoicing_is_closed_but_manual_invoices_are_untouched(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    cust = osql("select customer_id from orders where id = :o", o=oid)[0][0]
    refused(world, "office", "select order_invoice(:o)", "55000", o=oid)
    refused(world, "office", "select invoice_create_draft(:c, :o, null, null, null, null)", "55000", o=oid, c=cust)
    pid = world.product
    import json
    line = {"product_id": str(pid), "packaging_option_id": unit(pid, "CASE"), "quantity_pieces": 9, "rate_per_case": "300.00", "line_type": "ORDERED"}
    mid = call(world, "office", "select invoice_create_draft(:c, null, :k, cast(:l as jsonb), null, null)", c=cust, k=uuid.uuid4().hex, l=json.dumps([line]))[0][0]
    assert osql("select order_id, source_type from invoices where id = :i", i=mid)[0] == (None, "MANUAL")


def test_direct_route_sales_are_unchanged_by_the_flow(client, world, flow_on):
    world.stock(world.product, 100, location=world.vloc)
    lines = [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1, "pieces": 9, "unitPrice": "33.3333", "lineTotal": "300.00", "name": "Sample product", "code": "X"}]
    import json
    oid = call(world, "salesman", "select sale_post(:k, :c, :n, cast(:l as jsonb), null)", k=uuid.uuid4().hex, c=world.cust1, n="SAL" + uuid.uuid4().hex[:8], l=json.dumps(lines))[0][0]
    assert tuple(osql("select order_type, status, origin, preparation_status from orders where id = :o", o=oid)[0]) == ("FIELD_SALE", "DELIVERED", None, None)
    refused(world, "salesman", "select sale_post(:k, :c, :n, cast(:l as jsonb), null)", "42501", k=uuid.uuid4().hex, c=world.cust2, n="SAL" + uuid.uuid4().hex[:8], l=json.dumps(lines))   # still route-scoped


# ---- concurrency and idempotency -----------------------------------------------------------------------------------------------------------------------------

def race(world, sqls):
    """Runs each (who, sql, params) at the same moment in its own transaction; returns each outcome ('ok' or the SQLSTATE)."""
    out, gate = [None] * len(sqls), threading.Barrier(len(sqls))
    def work(i, who, sql, p):
        try:
            u, r = ctx(world, who)
            with app_conn(user_id=u, role=r, commit=True) as c:
                gate.wait(timeout=10)
                run(c, sql, **p)
            out[i] = "ok"
        except DBAPIError as e:
            out[i] = state(e)
    ts = [threading.Thread(target=work, args=(i, *s)) for i, s in enumerate(sqls)]
    [t.start() for t in ts]
    [t.join(30) for t in ts]
    return out


def test_two_people_confirming_the_same_preparation_at_once_apply_it_exactly_once(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)
    it = items(oid)[0]
    prepare(world, oid, {0: 9}, confirm=False)
    r = rev(oid)
    out = race(world, [("office", "select order_prepare_confirm(:o, :r)", {"o": oid, "r": r}), ("admin", "select order_prepare_confirm(:o, :r)", {"o": oid, "r": r})])
    assert sorted(out) == ["40001", "ok"], out
    assert reservation(it[0]) == (27, 0, 18, "ACTIVE")                              # released once, not twice
    assert osql("select count(*) from stock_reservation_events where order_id = :o and event = 'RELEASED'", o=oid)[0][0] == 1


def test_two_people_generating_the_invoice_at_once_get_one_invoice(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepare(world, oid)
    discount(world, oid, "PERCENT", 5)
    r = rev(oid)
    out = race(world, [("office", "select order_generate_invoice(:o, :r, :k)", {"o": oid, "r": r, "k": uuid.uuid4().hex}),
                       ("admin", "select order_generate_invoice(:o, :r, :k)", {"o": oid, "r": r, "k": uuid.uuid4().hex})])
    assert out == ["ok", "ok"], out
    assert osql("select count(*) from invoices where order_id = :o and status <> 'CANCELLED'", o=oid)[0][0] == 1


def test_cancelling_a_prepared_order_releases_what_is_still_reserved(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)
    it = items(oid)[0]
    prepare(world, oid, {0: 9})
    call(world, "office", "select order_cancel(:o, 'customer changed mind')", o=oid)
    assert reservation(it[0]) == (27, 0, 27, "RELEASED")


# ---- the rejection reason: the order's creator and staff only -----------------------------------------------------------------------------------------------

def test_the_reason_is_not_a_column_of_orders_and_only_the_creator_and_staff_can_read_it(client, world, flow_on):
    import json
    assert osql("select count(*) from information_schema.columns where table_name = 'orders' and column_name = 'rejection_reason'")[0][0] == 0
    # an order placed by a SALESMAN for customer 2: the salesman is the creator; customer 2's own user can read the order but did not create it
    world.stock(world.product, 500)
    line = {"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}
    r = client.post(f"{API}/orders/for-customer", headers={**H(client, world, "salesman"), "Idempotency-Key": uuid.uuid4().hex}, json={"customerId": str(world.cust1), "items": [line]})
    assert r.status_code == 201, r.text
    oid = r.json()["id"]
    call(world, "office", "select order_reject(:o, 'Reason only the creator may read', 'staff note')", o=oid)
    # who can read the ORDER row at all
    assert call(world, "cust_user1", "select count(*) from orders where id = :o", o=oid)[0][0] == 1          # another reader exists ...
    assert call(world, "salesman", "select count(*) from orders where id = :o", o=oid)[0][0] == 1
    # ... but only staff and the creator get the reason
    for who, expected in (("salesman", 1), ("office", 1), ("admin", 1), ("cust_user1", 0), ("cust_user2", 0)):
        assert call(world, who, "select count(*) from order_rejection where order_id = :o", o=oid)[0][0] == expected, who
    # and it is in no other column the other reader can query
    for sql in ("select count(*) from orders where to_jsonb(orders)::text like '%only the creator%'", "select count(*) from order_items where to_jsonb(order_items)::text like '%only the creator%'"):
        assert call(world, "cust_user1", sql)[0][0] == 0
    # no write path for anyone but order_reject
    for who in ("salesman", "cust_user1", "office", "admin"):
        refused(world, who, "insert into order_rejection (order_id, reason) values (:o, 'x')", "42501", o=oid)
        refused(world, who, "update order_rejection set reason = 'x'", "42501")
        refused(world, who, "delete from order_rejection", "42501")


def test_a_customer_created_order_shows_its_reason_to_that_customer_user_and_not_to_a_salesman(client, world, flow_on):
    oid = submitted_order(client, world, cases=1)                    # created by cust_user1
    call(world, "office", "select order_reject(:o, 'Seasonal item', null)", o=oid)
    assert call(world, "cust_user1", "select count(*) from order_rejection where order_id = :o", o=oid)[0][0] == 1
    assert call(world, "salesman", "select count(*) from order_rejection where order_id = :o", o=oid)[0][0] == 0
    assert call(world, "cust_user2", "select count(*) from order_rejection where order_id = :o", o=oid)[0][0] == 0
