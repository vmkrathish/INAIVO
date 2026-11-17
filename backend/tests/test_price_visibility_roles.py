"""Price visibility by role, enforced in the API (not the screens):
Admin: piece MRP, case MRP, retailer price, purchase cost. Office: MRP + retailer price, never the cost. Customer: MRP + approved retailer price, never the cost.
Salesman: ONLY the approved retailer selling price, never an MRP, a pending price or the purchase cost. An unapproved retailer price is absent for everyone but staff."""
from tests.test_admin_features import H
from tests.test_pricing_edit import _product, _save

COST, RETAILER = "300.00", "350.00"


def _walk(node, found=None):
    found = {} if found is None else found
    if isinstance(node, dict):
        for k, v in node.items():
            if v is not None:
                found.setdefault(k, []).append(v)
            _walk(v, found)
    elif isinstance(node, list):
        for v in node:
            _walk(v, found)
    return found


def test_each_role_gets_exactly_the_price_fields_it_may_see(client, world):
    p = _product(client, world, approveNow=True)
    expect = {   # role -> (must be present, must be absent or null at any depth)
        "admin": ({"pieceMrp", "caseMrp", "retailerCasePrice", "distributorCasePrice"}, set()),
        "office": ({"pieceMrp", "caseMrp", "retailerCasePrice"}, {"distributorCasePrice"}),
        "cust_user1": ({"pieceMrp", "caseMrp", "retailerCasePrice"}, {"distributorCasePrice"}),
        "salesman": ({"retailerCasePrice"}, {"pieceMrp", "caseMrp", "distributorCasePrice", "pendingPrice"}),
    }
    for who, (must, never) in expect.items():
        h = H(client, world, who)
        for url, params in ((f"/api/v1/products/{p['id']}", None), ("/api/v1/products", {"search": p["productCode"]})):
            r = client.get(url, headers=h, params=params)
            assert r.status_code == 200, (who, url)
            body = r.json()
            row = body if isinstance(body, dict) else next(x for x in body if x["id"] == p["id"])
            assert must <= {k for k, v in row.items() if v is not None}, (who, url, must - set(row))
            assert not (never & set(_walk(body))), (who, url, never & set(_walk(body)))
            assert COST not in {v for vs in _walk(body).values() for v in vs if isinstance(v, str)} or who == "admin", (who, url)
    assert client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "salesman")).json()["retailerCasePrice"] == RETAILER


def test_an_unapproved_retailer_price_is_never_shown_to_salesman_or_customer(client, world):
    p = _product(client, world, approveNow=True)
    assert _save(client, world, p["id"], retailerCasePrice="390", distributorCasePrice="320").status_code == 200   # a PENDING change; the approved price stays in force
    for who in ("salesman", "cust_user1"):
        body = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, who)).json()
        assert body["retailerCasePrice"] == RETAILER and "390" not in str(body) and "320.00" not in str(body), who
    unapproved = _product(client, world)                           # no approved price at all
    for who in ("salesman", "cust_user1"):
        r = client.get(f"/api/v1/products/{unapproved['id']}", headers=H(client, world, who))
        assert r.status_code == 404 or r.json().get("retailerCasePrice") is None, who   # the product itself is not even visible until approved


def test_salesman_responses_carry_no_mrp_or_cost_on_any_money_endpoint(client, world):
    p = _product(client, world, approveNow=True)
    h = H(client, world, "salesman")
    for path in ("/products", f"/products/{p['id']}", f"/products/{p['id']}/order-units", "/orders/catalogue", "/orders", "/sales/dashboard", "/inventory/my-stock"):
        r = client.get(f"/api/v1{path}", headers=h)
        if r.status_code == 200:
            assert not ({"pieceMrp", "caseMrp", "distributorCasePrice", "pendingPrice", "mrp"} & set(_walk(r.json()))), path


def test_office_sees_the_pending_retailer_price_but_never_the_pending_cost(client, world):
    p = _product(client, world, approveNow=True)
    assert _save(client, world, p["id"], retailerCasePrice="390", distributorCasePrice="320").status_code == 200
    body = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "office")).json()
    assert body["pendingPrice"]["retailerCasePrice"] == "390.00" and "distributorCasePrice" not in body["pendingPrice"] and "320" not in str(body)
