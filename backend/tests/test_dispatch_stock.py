"""Order goods: reserved on approval, kept reserved by the invoice, taken out of the godown by a dispatch, returned if it is cancelled (V2)."""
from tests.conftest import osql
from tests.test_dispatch import create, shop
from tests.test_invoices import agency  # noqa: F401  (fixture)
from tests.test_phase2 import API, H
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (order preparation on, as in production; switched off again afterwards)


def figures(world, product):
    physical = osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where b.product_id = :p and l.location_type = 'GODOWN'", p=product)[0][0]
    reserved = osql("select coalesce(sum(reserved_pieces - consumed_pieces - released_pieces), 0) from stock_reservations where product_id = :p and status = 'ACTIVE'", p=product)[0][0]
    return int(physical), int(reserved)


def invoiced_order(client, world):
    """A shop's order for one case (12), approved then invoiced by the office."""
    product = world.new_product(price="480.00", per_case=12, half=6, quarter=3)
    world.stock(product, 100)
    cust = shop(world, "Delta Stores", None, "9000000004")
    option = osql("select id from product_packaging_options where product_id = :p and unit_code = 'CASE'", p=product)[0][0]
    r = client.post(f"{API}/orders", headers={**H(client, world, "office"), "Idempotency-Key": f"order-{product}"}, json={"customerId": str(cust), "items": [{"productId": str(product), "packagingOptionId": str(option), "quantity": 1}]})
    assert r.status_code == 201, r.text
    order = r.json()["id"]
    done = client.post(f"{API}/orders/{order}/confirm", headers=H(client, world, "office"), json={"discount": {"mode": "NONE", "value": 0}})
    assert done.status_code == 200, done.text
    assert figures(world, product) == (100, 12)                      # reserved, nothing has left the godown
    inv = client.post(f"{API}/orders/{order}/issue-invoice", headers=H(client, world, "office"), json={"expectedRev": done.json()["billingRev"]})
    assert inv.status_code == 200, inv.text
    inv_id = inv.json()["generatedInvoiceId"]
    assert figures(world, product) == (100, 12)                      # the invoice does not change either figure
    return product, order, inv_id


def status(order):
    return osql("select status from orders where id = :o", o=order)[0][0]


def test_dispatch_takes_the_goods_out_once_and_cancelling_puts_them_back(client, world, agency, flow_on):
    product, order, inv = invoiced_order(client, world)
    made = create(client, world, [inv], world.vehicle, key="stock-dispatch-1")
    assert made.status_code == 201, made.text
    assert figures(world, product) == (88, 0)
    assert create(client, world, [inv], world.vehicle, key="stock-dispatch-1").status_code in (200, 201)
    assert figures(world, product) == (88, 0)                        # a retry takes nothing twice
    r = client.post(f"{API}/dispatches/{made.json()['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "vehicle broke down"})
    assert r.status_code == 200, r.text
    assert figures(world, product) == (100, 12) and status(order) == "INVOICED"
    again = create(client, world, [inv], world.vehicle, key="stock-dispatch-2")
    assert again.status_code == 201, again.text
    assert figures(world, product) == (88, 0)


def test_direct_record_delivery_reduces_stock_and_a_later_dispatch_takes_nothing_more(client, world, agency, flow_on):
    product, order, inv = invoiced_order(client, world)
    item = osql("select id from order_items where order_id = :o", o=order)[0][0]
    r = client.post(f"{API}/orders/{order}/fulfil", headers={**H(client, world, "office"), "Idempotency-Key": "direct-delivery-1"}, json={"source": "GODOWN", "lines": [{"orderItemId": str(item), "pieces": 5}]})
    assert r.status_code == 200, r.text
    assert figures(world, product) == (95, 7)                        # by its count
    made = create(client, world, [inv], world.vehicle, key="stock-dispatch-3")
    assert made.status_code == 201, made.text
    assert figures(world, product) == (88, 0)                        # only the remaining 7
    r = client.post(f"{API}/dispatches/{made.json()['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "test cancel"})
    assert r.status_code == 200, r.text
    assert figures(world, product) == (95, 7)                        # the direct delivery stays delivered
