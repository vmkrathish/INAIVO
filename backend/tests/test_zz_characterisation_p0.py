"""P0 characterisation tests: they record what INAIVO does TODAY, before the Orders & Billing work starts, so that no later phase can change it unnoticed.
Nothing here asserts new behaviour. A failing test in this file after a later change means that change altered existing behaviour and must be reported, not edited away.

G-1 daily closing: counting rules and the surplus path (migration 0013 closing_submit / closing_review, services/returns.py).
G-2 stock conservation: sources - sinks = balances, balances = movements per location, transfers net to zero (the base of the future four-location reconciliation).
G-3 MANUAL invoices: no order, dispatchable, no stock effect, a direct payment through the invoices router. Disposable test database only; nothing touches Supabase."""
from tests.conftest import osql
from tests.test_dispatch import bill as manual_bill, create as dispatch_create, product as stocked_product, route, shop, stock_total, vehicle  # noqa: F401
from tests.test_invoices import L, agency, draft, issue  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, INV, H, bal, bill_to_sale, delivered_order, key, load_vehicle, request_return, stock_godown


def _close(client, world, lines, who="salesman"):
    return client.post(f"{API}/closings", headers=H(client, world, who), json={"lines": [{"productId": str(p), "actualPieces": n} for p, n in lines]})


def _review_and_approve(client, world, closing):
    """Office verifies the count, the admin decides every pending adjustment it created. Returns the adjustments as (kind, pieces, status) before the decision."""
    assert client.post(f"{API}/closings/{closing['id']}/review", headers=H(client, world, "office"), json={"approve": True}).status_code == 200
    adj = osql("select a.id, a.kind, a.quantity_pieces, a.status, a.product_id from vehicle_closing_items i join stock_adjustments a on a.id = i.adjustment_id where i.closing_id = :c order by a.kind", c=closing["id"])
    before = [(a[1], int(a[2]), a[3]) for a in adj]
    for a in adj:
        assert client.post(f"{INV}/adjustments/{a[0]}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 200
    return before


# ---- G-1 daily closing ---------------------------------------------------------------------------------------------------------------------------------------

def test_g1_every_product_with_a_vehicle_balance_must_be_counted(client, world):
    second = world.new_product()
    stock_godown(client, world, 40)
    stock_godown(client, world, 40, product=second)
    load_vehicle(client, world, 18)
    load_vehicle(client, world, 9, product=second)
    assert _close(client, world, [(world.product, 18)]).status_code == 400                      # the second product has a balance and was not counted
    assert osql("select count(*) from vehicle_closings where vehicle_id = :v", v=world.vehicle)[0][0] == 0
    ok = _close(client, world, [(world.product, 18), (second, 9)])
    assert ok.status_code == 201, ok.text
    assert sorted((i["expectedPieces"], i["actualPieces"], i["variancePieces"]) for i in ok.json()["items"]) == [(9, 9, 0), (18, 18, 0)]


def test_g1_a_surplus_count_becomes_a_correction_add_only_after_office_and_admin(client, world):
    stock_godown(client, world, 40)
    load_vehicle(client, world, 18)
    sub = _close(client, world, [(world.product, 20)])
    assert sub.status_code == 201 and sub.json()["items"][0]["variancePieces"] == 2
    assert bal(world.vloc, world.product) == 18                                                  # a count moves nothing
    assert _review_and_approve(client, world, sub.json()) == [("CORRECTION_ADD", 2, "PENDING")]
    assert bal(world.vloc, world.product) == 20                                                  # the ledger moves only at the admin decision
    assert osql("select movement_type, quantity_delta_pieces from stock_movements where stock_location_id = :l and product_id = :p and movement_type = 'CORRECTION_ADD'", l=world.vloc, p=world.product) == [("CORRECTION_ADD", 2)]


def test_g1_a_product_the_vehicle_never_held_is_accepted_as_a_surplus_today(client, world):
    """RECORDED HAZARD: the daily count accepts a product with no ledger history on the vehicle (expected 0) and an approved variance then creates stock from nothing.
    This is why goods carried for pre-orders must never share the vehicle's own location. The test pins today's behaviour; it does not endorse it."""
    stranger = world.new_product()
    stock_godown(client, world, 40)
    load_vehicle(client, world, 18)
    sub = _close(client, world, [(world.product, 18), (stranger, 3)])
    assert sub.status_code == 201, sub.text
    rows = {i["productId"]: (i["expectedPieces"], i["actualPieces"], i["variancePieces"]) for i in sub.json()["items"]}
    assert rows == {str(world.product): (18, 18, 0), str(stranger): (0, 3, 3)}
    assert bal(world.vloc, stranger) == 0
    assert _review_and_approve(client, world, sub.json()) == [("CORRECTION_ADD", 3, "PENDING")]
    assert bal(world.vloc, stranger) == 3


def test_g1_a_zero_count_on_an_empty_vehicle_is_accepted_and_one_closing_per_day_holds(client, world):
    sub = _close(client, world, [(world.product, 0)])
    assert sub.status_code == 201, sub.text
    assert [(i["expectedPieces"], i["actualPieces"], i["variancePieces"]) for i in sub.json()["items"]] == [(0, 0, 0)]
    assert _close(client, world, [(world.product, 0)]).status_code == 409                       # one per vehicle per day, as before


# ---- G-2 stock conservation ----------------------------------------------------------------------------------------------------------------------------------
# Classes of movement type as the code posts them today. A type outside these classes fails the test: stock may never move without being classified.
SOURCES = ("INWARD_APPROVED", "CORRECTION_ADD", "RETURN_IN")
SINKS = ("SALE_OUT", "SALE_ORDER_OUT", "SALE_INVOICE_OUT", "DAMAGE_WRITE_OFF", "SHORTAGE_WRITE_OFF", "CORRECTION_REMOVE")
TRANSFERS = ("VEHICLE_LOAD_OUT", "VEHICLE_LOAD_IN", "VEHICLE_UNLOAD_OUT", "VEHICLE_UNLOAD_IN")


def _quoted(types):
    return ", ".join(f"'{t}'" for t in types)


def conservation(product):
    """E0 balance = sum of movements per location; E1 sources + sinks = balances; E2 transfers net to zero (in total and per reference). Returns (sources, sinks, balances)."""
    by = {r[0]: int(r[1]) for r in osql("select movement_type, sum(quantity_delta_pieces)::bigint from stock_movements where product_id = :p group by 1", p=product)}
    unknown = set(by) - set(SOURCES) - set(SINKS) - set(TRANSFERS)
    assert not unknown, f"movement types outside the reconciliation classes: {unknown}"
    sources, sinks, transfers = (sum(by.get(t, 0) for t in group) for group in (SOURCES, SINKS, TRANSFERS))
    balances = int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where product_id = :p", p=product)[0][0])
    assert transfers == 0 and sources + sinks == balances
    assert osql("select b.stock_location_id from stock_balances b where b.product_id = :p and b.quantity_pieces <> coalesce((select sum(m.quantity_delta_pieces) from stock_movements m "
                "where m.product_id = b.product_id and m.stock_location_id = b.stock_location_id), 0)", p=product) == []
    assert osql(f"select reference_id from stock_movements where product_id = :p and movement_type in ({_quoted(TRANSFERS)}) group by reference_id having sum(quantity_delta_pieces) <> 0", p=product) == []
    return sources, sinks, balances


def test_g2_stock_is_conserved_across_inward_load_unload_sale_order_return_damage_and_closing(client, world):
    p = world.product
    assert conservation(p) == (0, 0, 0)
    stock_godown(client, world, 120)                                                              # source: INWARD_APPROVED
    load_vehicle(client, world, 45)                                                               # transfer godown -> vehicle
    bill_to_sale(client, world)                                                                   # sink: SALE_OUT 11 from the vehicle
    un = client.post(f"{INV}/loads", headers=H(client, world, "admin"), json={"vehicleId": str(world.vehicle), "direction": "UNLOAD", "items": [{"productId": str(p), "cases": 0, "loose": 7}]})
    assert un.status_code == 201                                                                  # transfer vehicle -> godown
    o = delivered_order(client, world)                                                            # sink: SALE_ORDER_OUT 18 from the godown
    ret = request_return(client, world, o["id"], 5).json()
    item = ret["items"][0]["id"]
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": item, "outcome": "RESTOCK"}]}).status_code == 200   # source: RETURN_IN 5
    dmg = client.post(f"{INV}/adjustments", headers=H(client, world, "office"), json={"locationId": str(world.godown), "productId": str(p), "kind": "DAMAGE", "cases": 0, "loose": 4, "reason": "Water damage"})
    assert dmg.status_code == 201
    assert client.post(f"{INV}/adjustments/{dmg.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 200      # sink: DAMAGE_WRITE_OFF 4
    sub = _close(client, world, [(p, 25)])                                                        # two short of the 27 the ledger expects
    assert sub.status_code == 201 and sub.json()["items"][0]["expectedPieces"] == 27
    assert _review_and_approve(client, world, sub.json()) == [("SHORTAGE", 2, "PENDING")]         # sink: SHORTAGE_WRITE_OFF 2
    assert conservation(p) == (125, -35, 90)
    assert (bal(world.godown, p), bal(world.vloc, p)) == (65, 25)


# ---- G-3 MANUAL invoices -------------------------------------------------------------------------------------------------------------------------------------

def _manual_invoice(client, world, pay=None):
    r = route("Manual")
    cust = shop(world, "Manual Stores", r)
    p = stocked_product(world, 12, "480.00")
    return manual_bill(client, world, cust, [L(p, cases=1)], pay=pay), cust


def test_g3_a_manual_invoice_has_no_order_moves_no_stock_and_can_be_dispatched(client, world, agency):
    inv, cust = _manual_invoice(client, world)
    row = osql("select source_type, order_id, status from invoices where id = :i", i=inv["id"])[0]
    assert (row[0], row[1], row[2]) == ("MANUAL", None, "ISSUED")
    listed = lambda q: {x["id"] for x in client.get(f"{API}/invoices?{q}&customerId={cust}&limit=100", headers=H(client, world, "office")).json()["items"]}   # noqa: E731
    assert inv["id"] in listed("source=MANUAL") and inv["id"] not in listed("source=ORDER")
    before = stock_total()
    d = dispatch_create(client, world, [inv["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    assert osql("select count(*) from deliveries where invoice_id = :i", i=inv["id"])[0][0] == 1
    assert stock_total() == before                                                                # neither the invoice nor its dispatch moves stock


def test_g3_a_direct_payment_on_a_manual_invoice_goes_through_the_invoices_router_today(client, world, agency):
    """RECORDED STATE: the Payments router is paused, but POST /invoices/{id}/payments (invoice:manage) still records a payment through payment_record. Pinned, not endorsed."""
    from app.api.v1 import payments as payments_api
    assert payments_api.PAYMENTS_PAUSED is False
    inv, _ = _manual_invoice(client, world, pay=100)
    paid = osql("select paid_total from v_invoice_payment_summary where invoice_id = :i", i=inv["id"])[0][0]
    assert float(paid) == 100.0
    assert osql("select count(*) from payment_allocations where invoice_id = :i", i=inv["id"])[0][0] == 1
