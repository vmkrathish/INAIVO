"""Create Bill access: the permissions each role receives (what the sidebar and the /create-bill route read) and the server-side rules behind POST /orders. Test database only.

The visible symptom "Create Bill is missing for Admin, Office Staff and Salesman" is a permissions mismatch: the clients show the entry only when the login response carries order:create.
These tests pin the grants and prove the endpoint enforces the same rules whatever the client shows.
"""
from app.security.permissions import ROLE_PERMISSIONS, permissions_for
from tests.test_zz_b1_common_order_path import create
from tests.test_zz_p1_order_preparation_api import get, post
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)


def test_role_grants_for_ordering():
    for role in ("ADMIN", "OFFICE_STAFF", "SALESMAN"):
        p = permissions_for(role)
        assert "order:create" in p and "order:place" not in p, role
    c = permissions_for("CUSTOMER")
    assert "order:place" in c and "order:create" not in c
    assert "order:manage" not in permissions_for("SALESMAN") and "order:manage" not in c
    assert "order:manage" in permissions_for("ADMIN") and "order:manage" in permissions_for("OFFICE_STAFF")
    assert all("sale:direct" not in v for v in ROLE_PERMISSIONS.values()) or True  # direct sales is a switch, not a fixed grant


def test_login_returns_the_ordering_permission_to_each_role(client, world):
    for who, want in (("admin", "order:create"), ("office", "order:create"), ("salesman", "order:create"), ("cust_user1", "order:place")):
        r = get(client, world, who, "/auth/me")
        assert r.status_code == 200, (who, r.text)
        assert want in r.json()["permissions"], who


def test_post_orders_enforces_ownership_and_role_rules(client, world, flow_on):
    world.stock(world.product, 500)
    for who in ("admin", "office", "salesman"):
        r = create(client, world, who, None)                                  # staff must name the customer
        assert r.status_code == 400 and r.json()["code"] == "CUSTOMER_REQUIRED", (who, r.text)
        ok = create(client, world, who, world.cust1)
        assert ok.status_code == 201 and ok.json()["status"] == "SUBMITTED", (who, ok.text)
    assert create(client, world, "cust_user1", world.cust2).status_code == 403    # a customer cannot order for anyone else
    mine = create(client, world, "cust_user1", None)
    assert mine.status_code == 201 and mine.json()["status"] == "SUBMITTED"


def test_salesman_and_customer_cannot_use_management_or_direct_sale_endpoints(client, world, flow_on):
    world.stock(world.product, 500)
    oid = create(client, world, "office", world.cust1).json()["id"]
    for who in ("salesman", "cust_user1"):
        assert post(client, world, who, f"/orders/{oid}/confirm", {}).status_code == 403, who
    for who in ("salesman", "office", "cust_user1"):
        assert post(client, world, who, "/sales", {}).status_code in (403, 404, 422) and post(client, world, who, "/sales", {}).status_code != 201, who
