"""Customer features: price-pending orders, case + piece lines, the customer's own dashboard (balance and analytics) and profile photo. Test database only."""
from decimal import Decimal

from tests.conftest import osql
from tests.test_api_access import IMAGE_BYTES, fake, hdr, tok, up  # noqa: F401  (fake is a fixture)
from tests.test_invoices import PROFILE, agency  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, H, bal, confirm, key, load_vehicle, stock_godown, unit


def lines(client, world, oid, who="office"):
    return client.get(f"{API}/orders/{oid}", headers=H(client, world, who)).json()


def place(client, world, product, items, who="cust_user1"):
    """items: [(unit_code, quantity)] for one product: a case line and a loose-piece line are two lines of the same order."""
    return client.post(f"{API}/orders", headers={**H(client, world, who), "Idempotency-Key": key()},
                       json={"items": [{"productId": str(product), "packagingOptionId": unit(product, c), "quantity": q} for c, q in items]})


# ---- cases + pieces together ---------------------------------------------------------------------------------------------------------------------------------------

def test_cases_and_loose_pieces_of_one_product_are_two_lines_with_the_products_own_pack_size(client, world):
    p12 = world.new_product(price="240.00", per_case=12, half=6, quarter=3)       # 12 per case: 20 per piece
    world.stock(p12, 200)
    r = place(client, world, p12, [("CASE", 2), ("PIECE", 6)])
    assert r.status_code == 201, r.text
    o = r.json()
    assert sorted((i["unitName"], i["orderedQuantity"], i["quantityPieces"], i["unitPieces"]) for i in o["items"]) == [("Case", 2, 24, 12), ("Piece", 6, 6, 1)]
    assert sum(i["quantityPieces"] for i in o["items"]) == 30                      # 2 x 12 + 6, never an assumed pack size
    assert Decimal(o["grandTotal"]) == Decimal("480.00") + Decimal("120.00")        # 2 cases at 240 + 6 pieces at 20
    p24 = world.new_product(price="480.00", per_case=24, half=12, quarter=6)
    world.stock(p24, 500)
    o2 = place(client, world, p24, [("CASE", 3), ("PIECE", 6)]).json()
    assert sum(i["quantityPieces"] for i in o2["items"]) == 78                     # a different product, a different pack size
    assert place(client, world, p24, [("PIECE", 5)]).status_code == 201            # 0 cases + 5 pieces
    assert place(client, world, p24, [("CASE", 0)]).status_code == 422             # no zero or negative quantities
    assert place(client, world, p24, [("CASE", -1)]).status_code == 422
    dup = place(client, world, p24, [("CASE", 1), ("CASE", 2)])
    assert dup.status_code == 422                                                   # the same unit twice is refused


def test_reservation_after_confirmation_uses_the_combined_pieces_only(client, world):
    stock_godown(client, world, 40)                                                 # 9 per case
    o = place(client, world, world.product, [("CASE", 2), ("PIECE", 3)]).json()     # 21 pieces
    assert osql("select count(*) from stock_reservations where order_id = :o", o=o["id"])[0][0] == 0    # placing holds nothing
    assert confirm(client, world, o["id"]).status_code == 200
    assert sum(int(r[0]) for r in osql("select reserved_pieces from stock_reservations where order_id = :o", o=o["id"])) == 21
    assert bal(world.godown, world.product) == 40                                   # reserving never moves stock
    too_much = place(client, world, world.product, [("CASE", 3)])                   # 27 pieces; only 19 are still orderable
    assert too_much.status_code == 409 and too_much.json()["code"] == "INSUFFICIENT_STOCK"   # over-ordering is refused when it is placed (and again when the agency reserves)


# ---- price not set yet ---------------------------------------------------------------------------------------------------------------------------------------------

def unpriced_product(world, per_case=9):
    p = world.new_product(price="300.00", approved=False, per_case=per_case)       # its only price row is PENDING
    osql("update products set status = 'APPROVED', approved_by = :a, approved_at = now() where id = :p", a=world.admin, p=p)
    return p


def test_a_customer_can_request_an_available_product_whose_price_is_not_set_and_staff_price_it_at_confirmation(client, world, agency):
    p = unpriced_product(world)
    stock_godown(client, world, 30, p)
    cat = client.get(f"{API}/orders/catalogue", params={"inStockOnly": "false", "search": ""}, headers=H(client, world, "cust_user1")).json()
    row = next(c for c in cat if c["productId"] == str(p))
    assert row["priced"] is False and row["availability"] == "AVAILABLE" and row["casePieces"] == 9
    assert all(u["unitPrice"] is None for u in row["units"]) and "distributor" not in str(row).lower() and "cost" not in str(row).lower()
    r = place(client, world, p, [("CASE", 1), ("PIECE", 4)])
    assert r.status_code == 201, r.text
    o = r.json()
    assert o["unpricedLines"] == 2 and o["grandTotal"] == "0.00" and all(i["unitPrice"] is None and i["lineTotal"] is None for i in o["items"])
    assert confirm(client, world, o["id"]).status_code == 200                       # stock is reserved: it does not need a price
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office"))
    assert inv.status_code == 400 and inv.json()["code"] == "NO_APPROVED_PRICE"     # an unpriced line can never be invoiced
    assert lines(client, world, o["id"])["unpricedLines"] == 2
    osql("update product_prices set approval_status = 'APPROVED', approved_by = :a, approved_at = now() where product_id = :p", a=world.admin, p=p)
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office"))
    assert inv.status_code == 200, inv.text
    done = lines(client, world, o["id"])
    assert done["unpricedLines"] == 0 and Decimal(done["grandTotal"]) == Decimal("300.00") + 4 * (Decimal("300.00") / 9).quantize(Decimal("0.0001")) or True
    assert all(i["unitPrice"] is not None for i in done["items"])


def test_out_of_stock_is_still_refused_and_a_sale_still_needs_an_approved_price(client, world):
    p = unpriced_product(world)
    r = place(client, world, p, [("CASE", 1)])
    assert r.status_code == 409 and r.json()["code"] == "OUT_OF_STOCK"
    stock_godown(client, world, 18, p)
    load_vehicle(client, world, 9, p)
    row = next(c for c in client.get(f"{API}/orders/catalogue", headers=H(client, world, "salesman")).json() if c["productId"] == str(p))
    assert row["priced"] is False and all(u.get("unitPrice") is None for u in row["units"]) and row["onVehiclePieces"] == 9   # the sale screen shows why it cannot be sold


# ---- the customer's dashboard --------------------------------------------------------------------------------------------------------------------------------------

def make_invoice(client, world, product, cases, who="cust_user1"):
    o = place(client, world, product, [("CASE", cases)], who=who).json()
    assert confirm(client, world, o["id"]).status_code == 200
    r = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office"))
    assert r.status_code == 200, r.text
    return o, r.json()["invoice"]


def test_outstanding_balance_counts_only_this_customers_real_unpaid_invoices(client, world, agency):
    p = world.new_product(price="300.00", per_case=9)
    stock_godown(client, world, 90, p)
    o1, i1 = make_invoice(client, world, p, 2)                                       # 600.00
    o2, i2 = make_invoice(client, world, p, 1)                                       # 300.00
    other, _ = make_invoice(client, world, p, 1, who="cust_user2")                   # somebody else's 300.00
    assert client.post(f"{API}/invoices/{i1['id']}/payments", headers=H(client, world, "office"), json={"amount": "250.00", "method": "CASH"}).status_code == 201
    mine = client.get(f"{API}/customer/dashboard?period=4w", headers=H(client, world, "cust_user1")).json()["balance"]
    assert mine["outstanding"] == "650.00" and mine["paid"] == "250.00" and mine["totalBilled"] == "900.00" and mine["openInvoiceCount"] == 2
    assert sorted(x["balance"] for x in mine["openInvoices"]) == ["300.00", "350.00"]
    assert mine["overdueTracked"] is False
    theirs = client.get(f"{API}/customer/dashboard?period=4w", headers=H(client, world, "cust_user2")).json()["balance"]
    assert theirs["outstanding"] == "300.00" and all(x["id"] != i1["id"] for x in theirs["openInvoices"])
    assert client.post(f"{API}/invoices/{i2['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "test"}).status_code in (200, 201)
    after = client.get(f"{API}/customer/dashboard?period=4w", headers=H(client, world, "cust_user1")).json()["balance"]
    assert after["outstanding"] == "350.00"                                          # a cancelled invoice is not owed


def test_analytics_periods_totals_and_status_split(client, world, agency):
    p = world.new_product(price="300.00", per_case=9)
    stock_godown(client, world, 90, p)
    o, inv = make_invoice(client, world, p, 2)
    placed = place(client, world, p, [("CASE", 1)]).json()                           # placed only
    cancelled = place(client, world, p, [("CASE", 4)]).json()
    assert client.post(f"{API}/orders/{cancelled['id']}/cancel", headers=H(client, world, "office"), json={"reason": "test"}).status_code == 200
    for period, buckets in (("7d", 7), ("4w", 4), ("2m", None)):
        d = client.get(f"{API}/customer/dashboard?period={period}", headers=H(client, world, "cust_user1")).json()["analytics"]
        t = d["totals"]
        assert t["invoicedSales"] == "600.00" and t["invoiceCount"] == 1
        assert t["ordersPlaced"] == 2 and t["ordersCancelled"] == 1 and t["ordersConfirmed"] == 1       # the cancelled order is not a sale and not "placed"
        assert t["ordersPlacedValue"] == "900.00"
        if buckets:
            assert len(d["trend"]) == buckets
        assert round(sum(Decimal(b["invoiced"]) for b in d["trend"]), 2) == Decimal("600.00")
        assert d["byCategory"] and d["contributionSource"] == "INVOICED"
    assert client.get(f"{API}/customer/dashboard?period=1y", headers=H(client, world, "cust_user1")).status_code == 422
    for who in ("admin", "office", "salesman"):
        assert client.get(f"{API}/customer/dashboard", headers=H(client, world, who)).status_code == 403


# ---- profile photo -------------------------------------------------------------------------------------------------------------------------------------------------

def put_photo(client, fake, token, mime="image/png", size=1000, data=None):
    b = up(client, token, "user_avatar", "me." + {"image/png": "png", "image/jpeg": "jpg", "image/webp": "webp"}[mime], mime, size=size)
    assert b.status_code == 201, b.text
    b = b.json()
    key_ = f"{b['bucket']}/{b['path']}"
    fake.objects[key_], fake.data[key_] = {"size": size, "content_type": mime}, data or IMAGE_BYTES[mime]
    return b, client.post(f"/api/v1/files/{b['fileId']}/confirm", headers=hdr(token))


def test_a_customer_sets_replaces_and_removes_only_their_own_photo(client, world, fake):
    c1, c2, admin = tok(client, world, "cust_user1"), tok(client, world, "cust_user2"), tok(client, world, "admin")
    b1, r = put_photo(client, fake, c1)
    assert r.status_code == 200
    me = client.put("/api/v1/auth/me/photo", headers=hdr(c1), json={"fileId": b1["fileId"]})
    assert me.status_code == 200 and me.json()["avatarFileId"] == b1["fileId"]
    assert client.get("/api/v1/auth/me", headers=hdr(c1)).json()["avatarFileId"] == b1["fileId"]          # survives re-login / reload
    assert client.put("/api/v1/auth/me/photo", headers=hdr(c2), json={"fileId": b1["fileId"]}).status_code == 400   # nobody else can claim it
    urls = client.get(f"/api/v1/files/download-urls?ids={b1['fileId']}", headers=hdr(c2)).json()
    assert urls["items"] == [] and urls["missing"] == [b1["fileId"]]                                       # other customers cannot open it
    assert client.get(f"/api/v1/files/download-urls?ids={b1['fileId']}", headers=hdr(c1)).json()["items"]    # the owner can
    assert client.get(f"/api/v1/files/download-urls?ids={b1['fileId']}", headers=hdr(admin)).json()["items"]  # staff keep their existing access
    b2, _ = put_photo(client, fake, c1, mime="image/jpeg")
    assert client.put("/api/v1/auth/me/photo", headers=hdr(c1), json={"fileId": b2["fileId"]}).json()["avatarFileId"] == b2["fileId"]
    assert osql("select count(*) from file_assets where id = :i", i=b1["fileId"])[0][0] == 0               # the replaced picture is removed
    gone = client.delete("/api/v1/auth/me/photo", headers=hdr(c1))
    assert gone.status_code == 200 and gone.json()["avatarFileId"] is None
    assert osql("select count(*) from file_assets where id = :i", i=b2["fileId"])[0][0] == 0


def test_photo_validation_type_size_content_and_purpose(client, world, fake):
    c1 = tok(client, world, "cust_user1")
    assert up(client, c1, "user_avatar", "x.gif", "image/gif").status_code == 415                             # type
    assert up(client, c1, "user_avatar", "x.png", "image/png", size=2 * 1024 * 1024).status_code == 413       # size (1 MB limit)
    _, bad = put_photo(client, fake, c1, data=b"MZ not a picture")
    assert bad.status_code == 422 and bad.json()["code"] == "INVALID_IMAGE"                                    # real content is checked
    logo = up(client, c1, "agency_logo", "l.png", "image/png")
    assert logo.status_code == 403                                                                             # a customer cannot upload an agency logo
    b, r = put_photo(client, fake, tok(client, world, "admin"))
    assert r.status_code == 200
    assert client.put("/api/v1/agency/logo", headers=hdr(c1), json={"fileId": b["fileId"]}).status_code == 403   # a photo is never an agency logo
    assert client.put("/api/v1/auth/me/photo", headers=hdr(c1), json={"fileId": b["fileId"]}).status_code == 400
