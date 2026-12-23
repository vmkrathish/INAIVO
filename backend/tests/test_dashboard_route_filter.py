"""Dashboard: an optional routeId narrows customers and sales to the shops on that route (stock and approvals stay company-wide)."""
import uuid
from decimal import Decimal

from tests.test_dispatch import agency, bill, product, route, shop  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, H
from tests.test_invoices import L


def dash(client, world, who="admin", **params):
    return client.get(f"{API}/dashboard", headers=H(client, world, who), params=params)


def test_route_totals_cover_only_that_routes_shops_and_the_unfiltered_dashboard_is_unchanged(client, world, agency):
    r1, r2 = route("North"), route("South")
    a, b = shop(world, "Route A Shop", r1), shop(world, "Route B Shop", r2)
    p = product(world, 12, "100.00")
    bill(client, world, a, [L(p, cases=2)])
    inv_b = bill(client, world, b, [L(p, cases=1)])
    before = dash(client, world).json()
    one, two = dash(client, world, routeId=str(r1)), dash(client, world, routeId=str(r2))
    assert one.status_code == 200 and two.status_code == 200
    one, two = one.json(), two.json()
    assert one["route"]["id"] == str(r1) and "route" not in before
    assert one["people"]["customers"] == 1 and two["people"]["customers"] == 1
    assert Decimal(one["sales"]["invoicedTotal"]) + Decimal(two["sales"]["invoicedTotal"]) <= Decimal(before["sales"]["invoicedTotal"])      # two routes never exceed the company total
    assert Decimal(two["sales"]["invoicedTotal"]) == Decimal(inv_b["grandTotal"]) and Decimal(one["sales"]["invoicedTotal"]) > Decimal(two["sales"]["invoicedTotal"])
    assert one["stock"] == before["stock"] and one["approvals"] == before["approvals"]      # company-wide, not route data
    assert {x["productId"] for x in one["bestSellers"]} <= {x["productId"] for x in before["bestSellers"]}


def test_a_route_with_no_shops_shows_zero_and_an_unknown_route_is_a_404(client, world, agency):
    empty = route("Empty")
    d = dash(client, world, routeId=str(empty)).json()
    assert d["people"]["customers"] == 0 and Decimal(d["sales"]["invoicedTotal"]) == 0 and d["sales"]["orders"] == 0 and d["bestSellers"] == []
    assert dash(client, world, routeId=str(uuid.uuid4())).status_code == 404
    assert dash(client, world, routeId="not-a-uuid").status_code == 422


def test_only_admin_and_office_can_read_it(client, world, agency):
    r = route("Any")
    assert dash(client, world, who="office", routeId=str(r)).status_code == 200
    assert dash(client, world, who="salesman", routeId=str(r)).status_code == 403
