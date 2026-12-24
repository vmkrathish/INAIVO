"""Invoice screen product lookup: all=true returns every billable product; without it the 40-row cap is unchanged."""
from tests.test_invoices import agency  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, H


def get(client, world, who="office", **params):
    return client.get(f"{API}/invoices/lookup/products", headers=H(client, world, who), params=params)


def test_all_true_returns_every_approved_product_with_a_case_size(client, world, agency):
    made = [str(world.new_product(price="100.00", per_case=12, half=6, quarter=3)) for _ in range(45)]
    assert len(get(client, world).json()) == 40
    rows = get(client, world, all="true").json()
    ids = {r["productId"] for r in rows}
    assert len(rows) == len(ids) and set(made) <= ids
    mine = next(r for r in rows if r["productId"] == made[0])
    assert mine["piecesPerCase"] == 12 and mine["ratePerCase"] == "100.00" and mine["sellablePieces"] == 0


def test_the_same_permission_applies(client, world, agency):
    assert get(client, world, who="salesman", all="true").status_code == 403
    assert get(client, world, who="cust_user1", all="true").status_code == 403
