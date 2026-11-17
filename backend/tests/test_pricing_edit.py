"""Administrator pricing edit (PUT /products/{id}/pricing), purchase-cost visibility by role, and price history."""
from tests.conftest import osql
from tests.test_admin_features import H, body, category  # noqa: F401


def _product(client, world, **kw):
    r = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, distributorCasePrice="300", retailerCasePrice="350", **kw))
    assert r.status_code == 201, r.text
    return r.json()


def _save(client, world, pid, who="admin", **kw):
    payload = {"piecesPerCase": 10, "pieceMrp": "40", "retailerCasePrice": "350", "distributorCasePrice": "300", "approveNow": False, **kw}
    return client.put(f"/api/v1/products/{pid}/pricing", headers=H(client, world, who), json=payload)


def test_admin_edits_all_four_price_fields_and_case_mrp_follows(client, world):
    p = _product(client, world, approveNow=True)
    assert p["caseMrp"] == "400.00" and p["distributorCasePrice"] == "300.00"
    r = _save(client, world, p["id"], pieceMrp="45", retailerCasePrice="380", distributorCasePrice="310", approveNow=True)
    assert r.status_code == 200, r.text
    got = r.json()
    assert (got["pieceMrp"], got["caseMrp"], got["retailerCasePrice"], got["distributorCasePrice"]) == ("45.00", "450.00", "380.00", "310.00")   # 45 x 10: never entered
    assert str(osql("select piece_price from product_prices where product_id = :p and approval_status = 'APPROVED' and effective_to is null", p=p["id"])[0][0]) == "38.0000"


def test_history_is_kept_when_an_approved_price_changes(client, world):
    p = _product(client, world, approveNow=True)
    assert _save(client, world, p["id"], pieceMrp="45", retailerCasePrice="380", approveNow=True).status_code == 200
    rows = osql("select piece_mrp, full_case_price, approval_status::text, effective_to is null from product_prices where product_id = :p order by created_at", p=p["id"])
    assert len(rows) == 2 and [str(r[0]) for r in rows] == ["40.00", "45.00"] and [str(r[1]) for r in rows] == ["350.00", "380.00"]
    assert [r[3] for r in rows] == [False, True] and {r[2] for r in rows} == {"APPROVED"}   # the old row is closed, not edited
    hist = client.get(f"/api/v1/products/{p['id']}/prices", headers=H(client, world, "admin")).json()
    assert len(hist) == 2 and hist[0]["distributorCasePrice"] is not None


def test_without_approval_the_change_stays_pending_and_the_approved_price_is_untouched(client, world):
    p = _product(client, world, approveNow=True)
    r = _save(client, world, p["id"], retailerCasePrice="390", distributorCasePrice="320")
    assert r.status_code == 200
    got = r.json()
    assert got["retailerCasePrice"] == "350.00" and got["pendingPrice"]["retailerCasePrice"] == "390.00" and got["pendingPrice"]["distributorCasePrice"] == "320.00"
    again = _save(client, world, p["id"], retailerCasePrice="395", distributorCasePrice="320")        # a pending price is updated in place, never duplicated
    assert again.status_code == 200 and again.json()["pendingPrice"]["retailerCasePrice"] == "395.00"
    assert osql("select count(*) from product_prices where product_id = :p", p=p["id"])[0][0] == 2
    assert _save(client, world, p["id"], retailerCasePrice="395", distributorCasePrice="320").json()["code"] == "NOTHING_TO_CHANGE"


def test_validation(client, world):
    p = _product(client, world, approveNow=True)
    assert _save(client, world, p["id"], retailerCasePrice="400.01").json()["code"] == "PRICE_ABOVE_MRP"      # more than 40 x 10
    assert _save(client, world, p["id"], piecesPerCase=0).status_code == 422
    assert _save(client, world, p["id"], pieceMrp="-1").status_code == 422
    assert _save(client, world, p["id"], distributorCasePrice="-5").status_code == 422
    assert _save(client, world, p["id"], retailerCasePrice="350.123").status_code == 422
    assert _save(client, world, p["id"], retailerCasePrice=None, approveNow=True).json()["code"] == "RETAILER_PRICE_REQUIRED"


def test_changing_pieces_per_case_needs_the_new_prices_approved_at_once(client, world):
    p = _product(client, world, approveNow=True)
    r = _save(client, world, p["id"], piecesPerCase=12, pieceMrp="40", retailerCasePrice="400")
    assert r.status_code == 400 and r.json()["code"] == "APPROVE_WITH_CASE_SIZE"
    assert client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "admin")).json()["piecesPerCase"] == 10        # nothing half-applied
    ok = _save(client, world, p["id"], piecesPerCase=12, pieceMrp="40", retailerCasePrice="400", approveNow=True)
    assert ok.status_code == 200 and (ok.json()["piecesPerCase"], ok.json()["caseMrp"], ok.json()["retailerCasePrice"]) == (12, "480.00", "400.00")


def test_only_the_administrator_can_edit_pricing_or_enter_the_cost(client, world):
    p = _product(client, world, approveNow=True)
    for who in ("office", "salesman", "cust_user1"):
        assert _save(client, world, p["id"], who=who, retailerCasePrice="360").status_code == 403
    office = H(client, world, "office")
    r = client.post(f"/api/v1/products/{p['id']}/prices", headers=office, json={"pieceMrp": "42", "retailerCasePrice": "360", "distributorCasePrice": "290"})
    assert r.status_code == 403                                               # office cannot submit a purchase cost
    ok = client.post(f"/api/v1/products/{p['id']}/prices", headers=office, json={"pieceMrp": "42", "retailerCasePrice": "360"})
    assert ok.status_code == 201 and all(x["distributorCasePrice"] is None for x in ok.json())
    assert client.post("/api/v1/products", headers=office, json=body(world, distributorCasePrice="200")).status_code == 403


def test_purchase_cost_is_never_in_any_non_admin_response(client, world):
    p = _product(client, world, approveNow=True)
    _save(client, world, p["id"], distributorCasePrice="277.77", retailerCasePrice="360")   # leaves a pending price too
    for who in ("office", "salesman", "cust_user1"):
        h = H(client, world, who)
        for url in (f"/api/v1/products/{p['id']}", "/api/v1/products", f"/api/v1/products/{p['id']}/order-units", f"/api/v1/products/{p['id']}/prices", "/api/v1/approvals"):
            r = client.get(url, headers=h, params={"search": p["productCode"]} if url.endswith("/products") else None)
            assert "277.77" not in r.text and "distributorCasePrice" not in r.text.replace('"distributorCasePrice":null', ""), (who, url)
    assert "277.77" in client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "admin")).text


def test_customer_and_salesman_price_behaviour_is_unchanged(client, world):
    p = _product(client, world, approveNow=True)
    s = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "salesman")).json()
    assert s["retailerCasePrice"] == "350.00" and not ({"pieceMrp", "caseMrp", "distributorCasePrice"} & set(s))
    c = client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "cust_user1")).json()
    assert c["retailerCasePrice"] == "350.00" and "distributorCasePrice" not in c
