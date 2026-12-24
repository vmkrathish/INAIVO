"""E3: every salesman works every active route, with no assignment at all. Test database only."""
from tests.conftest import PW_HASH, _phone, osql
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)
from tests.test_zz_salesman_route_order_visibility import for_customer, listed, own_order, seen, two_routes  # noqa: F401
from tests.test_zz_p1_order_preparation_api import get


def test_a_new_salesman_with_no_route_can_order_for_every_shop_and_sees_every_order(client, world, flow_on, two_routes):
    new = osql("insert into users (full_name, phone, password_hash, role) values ('New Salesman', :p, :h, 'SALESMAN') returning id", p=_phone(), h=PW_HASH)[0][0]
    world.users["salesman_new"] = osql("select phone from users where id = :i", i=new)[0][0]
    a, b = own_order(client, world, "cust_user1"), own_order(client, world, "cust_user2")
    c = for_customer(client, world, "salesman_new", world.cust1)
    d = for_customer(client, world, "salesman_new", world.cust2)
    for oid in (a, b, c, d):
        assert seen(client, world, "salesman_new", oid) == 200 and seen(client, world, "admin", oid) == 200 and seen(client, world, "office", oid) == 200
    assert {b, d} <= listed(client, world, "salesman_new", customerId=str(world.cust2))
    assert listed(client, world, "cust_user1") == {a, c}                                  # a customer still sees only his own shop
    assert seen(client, world, "cust_user1", b) == 404


def test_a_shop_with_no_route_stays_hidden(client, world, flow_on, two_routes):
    osql("delete from customer_route_assignments where customer_id = :c", c=world.cust2)
    osql("update customers set route_id = null where id = :c", c=world.cust2)
    r = get(client, world, "salesman", "/orders", customerId=str(world.cust2))
    assert r.status_code == 200 and r.json()["items"] == []
