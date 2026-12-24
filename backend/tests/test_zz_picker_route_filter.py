"""Create Bill: the customer picker can be narrowed to one route (routeId). The filter only narrows what the picker already offers: a salesman never reaches a customer outside his own routes."""
import uuid

import pytest
from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)


def route_of(world):
    return osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]


@pytest.mark.usefixtures("route_limits")
def test_route_filter_narrows_the_picker_and_never_widens_it(client, world, flow_on):
    mine = route_of(world)
    other = osql("insert into routes (route_name) values (:n) returning id", n=f"Picker Route {uuid.uuid4().hex[:6]}")[0][0]
    old = osql("select id, route_id from customer_route_assignments where customer_id = :c and effective_to is null", c=world.cust1)
    assert len(old) == 1
    tag = uuid.uuid4().hex[:8]
    osql("update customers set shop_name = :s where id = :c", s=f"RF Shop {tag}", c=world.cust1)
    osql("update customer_route_assignments set route_id = :r where id = :a", r=mine, a=old[0][0])
    try:
        ids = lambda who, **q: {c["id"] for c in get(client, world, who, "/orders/customer-picker", search=f"RF Shop {tag}", **q).json()}   # noqa: E731
        for who in ("office", "admin", "salesman"):
            assert str(world.cust1) in ids(who), who                                   # no filter: unchanged
            assert str(world.cust1) in ids(who, routeId=str(mine)), who                # his route: still there
            assert ids(who, routeId=str(other)) == set(), who                          # another route: nothing
            assert ids(who, routeId=str(uuid.uuid4())) == set(), who                   # a route that does not exist: nothing, not an error
        osql("update customer_route_assignments set route_id = :r where id = :a", r=other, a=old[0][0])   # the shop moves to a route the salesman does not work
        assert str(world.cust1) in ids("office", routeId=str(other)) and ids("office", routeId=str(mine)) == set()
        assert ids("salesman", routeId=str(other)) == set() and ids("salesman") == set()   # a salesman cannot reach it by naming the route
        assert get(client, world, "salesman", "/orders/customer-picker", routeId="not-a-uuid").status_code == 422
        assert get(client, world, "cust_user1", "/orders/customer-picker", routeId=str(mine)).status_code == 403
    finally:
        osql("update customer_route_assignments set route_id = :r where id = :a", r=old[0][1], a=old[0][0])
