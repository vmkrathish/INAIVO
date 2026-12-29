"""Return credit comes off the shop's bills, is not collected money; an assigned salesman sees only his own return."""
from decimal import Decimal

from tests.test_phase2 import API, H, delivered_order, osql, request_return, stock_godown
from tests.test_push import flow_on  # noqa: F401  (fixture)


def _credit(return_number):
    return osql("select coalesce(sum(amount), 0) from payments where payment_method::text = 'RETURN_CREDIT' and transaction_reference = :n", n=return_number)[0][0]


def test_accepting_gives_the_shop_credit_once_and_only_admin(client, world, flow_on):
    stock_godown(client, world, 60)
    o = delivered_order(client, world)
    ret = request_return(client, world, o["id"], 5).json()
    body = {"decisions": [{"itemId": ret["items"][0]["id"], "outcome": "RESTOCK"}]}
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json=body).status_code == 403
    assert _credit(ret["returnNumber"]) == 0
    before = client.get(f"{API}/dashboard", headers=H(client, world, "admin")).json()
    ok = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "admin"), json=body)
    assert ok.status_code == 200, ok.text
    value = Decimal(str(osql("select sum(approved_value) from return_items where return_id = :r", r=ret["id"])[0][0]))
    assert value > 0 and Decimal(str(_credit(ret["returnNumber"]))) == value
    assert client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "admin"), json=body).status_code == 409
    assert Decimal(str(_credit(ret["returnNumber"]))) == value
    after = client.get(f"{API}/dashboard", headers=H(client, world, "admin")).json()
    assert after.get("sales", {}).get("collectedTotal") == before.get("sales", {}).get("collectedTotal")
    used = osql("select coalesce(sum(a.allocated_amount), 0) from payment_allocations a join payments p on p.id = a.payment_id where p.transaction_reference = :n", n=ret["returnNumber"])[0][0]
    unpaid = osql("select count(*) from invoices i where i.order_id = :o and i.status <> 'CANCELLED'", o=o["id"])[0][0]
    if unpaid:
        assert Decimal(str(used)) > 0


def test_assigned_salesman_sees_only_his_return_and_replies(client, world, flow_on):
    stock_godown(client, world, 60)
    o = delivered_order(client, world)
    ret = request_return(client, world, o["id"], 5).json()
    assert client.get(f"{API}/returns/assigned", headers=H(client, world, "salesman")).json() == []
    people = client.get(f"{API}/returns/inspectors", headers=H(client, world, "office")).json()
    me = client.get(f"{API}/auth/me", headers=H(client, world, "salesman")).json()
    assert me["id"] in [p["id"] for p in people]
    a = client.post(f"{API}/returns/{ret['id']}/assign", headers=H(client, world, "office"), json={"userId": me["id"], "note": "count the bottles"})
    assert a.status_code == 200, a.text
    assert a.json()["status"] == "APPROVED" and _credit(ret["returnNumber"]) == 0
    mine = client.get(f"{API}/returns/assigned", headers=H(client, world, "salesman")).json()
    assert [r["id"] for r in mine] == [ret["id"]] and "unitValue" not in mine[0]["items"][0]
    assert client.get(f"{API}/returns/{ret['id']}", headers=H(client, world, "salesman")).status_code == 403
    reply = client.post(f"{API}/returns/assigned/{ret['id']}/reply", headers=H(client, world, "salesman"), json={"result": "BAD", "note": "bottles leaking"})
    assert reply.status_code == 200, reply.text
    seen = client.get(f"{API}/returns/{ret['id']}", headers=H(client, world, "admin")).json()
    assert seen["inspectionResult"] == "BAD" and seen["inspectionNote"] == "bottles leaking"
    assert client.post(f"{API}/returns/assigned/{ret['id']}/reply", headers=H(client, world, "office"), json={"result": "GOOD", "note": "not mine"}).status_code == 404
    done = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "admin"), json={"decisions": [{"itemId": ret["items"][0]["id"], "outcome": "DAMAGED"}]})
    assert done.status_code == 200 and _credit(ret["returnNumber"]) > 0
