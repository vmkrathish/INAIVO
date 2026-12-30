"""Alerts for cancel, delivery, bill, dispatch and low stock."""
from tests.conftest import osql
from tests.test_payments_phase1 import L, agency, collect, drinks, issued  # noqa: F401  (fixtures)
from tests.test_zz_p1_order_preparation_api import post
from tests.test_zz_p1_order_preparation_db import flow_on, submitted_order  # noqa: F401  (flow_on is a fixture)


def kinds(uid, ref):
    return [r[0] for r in osql("select notification_type from notifications where recipient_user_id = :u and reference_id = :o order by created_at", u=uid, o=ref)]


def test_cancel_tells_the_other_side(client, world, flow_on):
    oid = submitted_order(client, world)
    r = post(client, world, "admin", f"/orders/{oid}/cancel", {"reason": "not needed"})
    assert r.status_code == 200, r.text
    assert "ORDER_CANCELLED" in kinds(world.office, oid) and "ORDER_CANCELLED" not in kinds(world.admin, oid)
    creator = osql("select created_by from orders where id = :o", o=oid)[0][0]
    assert "ORDER_CANCELLED" in kinds(creator, oid)


def test_low_and_finished_stock_are_told_to_staff_once_a_day(client, world, flow_on):
    from app.core.db import session_factory
    from app.notifications import events
    oid = submitted_order(client, world)      # makes sure there is an approved product to work with
    pid = osql("select product_id from order_items where order_id = :o limit 1", o=oid)[0][0]
    loc = osql("select id from stock_locations where location_type = 'GODOWN' and active limit 1")[0][0]
    have = osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where product_id = :p and stock_location_id = :l", p=pid, l=loc)[0][0]
    others = osql("""select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id
                     where b.product_id = :p and l.location_type = 'GODOWN' and l.id <> :l""", p=pid, l=loc)[0][0]
    move = """insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by)
              values (:p, :l, 'ADJUSTMENT', :q, 'test', :u) returning 1"""
    osql(move, p=pid, l=loc, q=500, u=world.admin)
    osql(move, p=pid, l=loc, q=-(int(have) + 500), u=world.admin)   # the ledger trigger takes the balance to zero
    word = "STOCK_OUT" if int(others) == 0 else "STOCK_LOW"
    try:
        with session_factory()() as db:
            events.stock_check(db)
            events.stock_check(db)
        assert kinds(world.admin, pid) == [word] and kinds(world.office, pid) == [word]
    finally:
        if int(have):
            osql(move, p=pid, l=loc, q=int(have), u=world.admin)
