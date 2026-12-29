from tests.conftest import hdr, login


def test_the_dashboard_separates_today_from_the_open_orders(client, world):
    r = client.get("/api/v1/dashboard", headers=hdr(login(client, world.users["admin"])["accessToken"]))
    assert r.status_code == 200, r.text
    s = r.json()["sales"]
    assert set(s["today"]) == {"invoicedTotal", "invoices", "collectedTotal", "payments", "orders"}
    o = s["openOrders"]
    assert o["total"] == o["waitingApproval"] + o["notDelivered"]
