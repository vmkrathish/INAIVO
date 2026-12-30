"""The dispatch sheet says what to collect: older unpaid bills per shop, the bills being carried, and the total."""
from decimal import Decimal

from tests.test_dispatch import bill, create, ids, setup, vehicle  # noqa: F401  (setup is a fixture)
from tests.test_invoices import L, agency  # noqa: F401
from tests.test_phase2 import API, H


def test_previous_outstanding_and_amount_to_collect(client, world, setup):
    s = setup
    first = create(client, world, ids(s, "A"), world.vehicle, key="collect-one").json()          # shop A's first bill goes out
    old = bill(client, world, s["b"], [L(s["p12"], pieces=6)])                               # an older unpaid bill of shop B, not on the sheet
    second = create(client, world, ids(s, "B", "C"), vehicle("Van Two"), key="collect-two").json()
    assert "id" in second, second
    got = client.get(f"{API}/dispatches/{second['id']}", headers=H(client, world, "office")).json()["report"]
    for shop in got["shops"]:
        assert Decimal(shop["shopToCollect"]) >= Decimal(shop["previousDue"]) + Decimal(shop["due"])
    by = {x["shopName"]: x for x in got["shops"]}
    assert Decimal(by["Beta Stores"]["previousDue"]) == Decimal(str(old["grandTotal"])) and Decimal(by["Beta Stores"]["due"]) == 0
    assert Decimal(by["Gamma Stores"]["previousDue"]) == 0 and Decimal(by["Gamma Stores"]["shopToCollect"]) > 0
    t = got["totals"]
    assert Decimal(t["previousDue"]) == Decimal(str(old["grandTotal"]))
    assert Decimal(t["toCollect"]) == Decimal(t["due"]) + Decimal(t["previousDue"])
    mine = client.get(f"{API}/dispatches/{first['id']}", headers=H(client, world, "salesman")).json()["report"]
    assert "previousDue" not in mine["shops"][0] and "toCollect" not in mine["totals"]
    pdf = client.get(f"{API}/dispatches/{second['id']}/sheet", headers=H(client, world, "office"))
    assert pdf.status_code == 200 and pdf.content.startswith(b"%PDF")
