"""The SRS Agency catalogue import: data integrity, idempotency, demo retirement, nothing else touched.
Named test_zz_* on purpose: it creates [DEMO] / imported rows that the database keeps for the rest of the run, so it must run last."""
from collections import Counter
from decimal import Decimal

import pytest

from app.catalogue_import import CATALOGUE, import_catalogue, validate_catalogue
from tests.conftest import app_conn, osql, run

EXPECTED_BRANDS = {"Bisleri": 9, "Tilo": 5, "Coca-Cola": 5, "Thums Up": 5, "Sprite": 4, "Fanta": 4, "Limca": 3, "Maaza": 4, "Minute Maid": 2, "Kinley": 1, "Diet Coke": 1}


def test_supplied_data_is_consistent():
    validate_catalogue()
    assert len(CATALOGUE) == 43
    assert Counter(i.brand for i in CATALOGUE) == EXPECTED_BRANDS
    by = {i.code: i for i in CATALOGUE}
    assert (by["BIS-5L"].ppc, by["BIS-5L"].piece_mrp, by["BIS-5L"].case_mrp, by["BIS-5L"].distributor) == (1, 80, 80, 65)
    assert (by["MAZ-MANGO-600ML"].case_mrp, by["MAZ-MANGO-600ML"].distributor) == (1008, 840)
    assert all(i.code.upper() == i.code and " " not in i.code for i in CATALOGUE)


def test_bad_data_is_rejected():
    from dataclasses import replace
    broken = list(CATALOGUE)
    broken[0] = replace(broken[0], case_mrp=Decimal("145"))
    with pytest.raises(ValueError, match="case MRP"):
        validate_catalogue(broken)


def _snapshot():
    q = {"users": "select count(*) from users", "customers": "select count(*) from customers", "orders": "select count(*) from orders", "invoices": "select count(*) from invoices",
         "payments": "select count(*) from payments", "movements": "select count(*) from stock_movements", "balances": "select coalesce(sum(quantity_pieces),0) from stock_balances"}
    return {k: osql(v)[0][0] for k, v in q.items()}


def test_import_is_idempotent_and_retires_demo_only(world):
    # five demo products with stock, as in production
    demo = []
    for n in range(5):
        pid = osql("insert into products (product_code, name, category_id, status, created_by, approved_by, approved_at) "
                   "select :c, :n, id, 'APPROVED', :a, :a, now() from categories limit 1 returning id", c=f"DEMO-9{n}", n=f"[DEMO] Item {n}", a=world.admin)[0][0]
        osql("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', 'Case', 6), (:p, 'PIECE', 'Piece', 1)", p=pid)
        demo.append(pid)
    world.stock(demo[0], 12)
    before = _snapshot()
    ledger = osql("select count(*), coalesce(sum(quantity_delta_pieces),0) from stock_movements where product_id = any(:p)", p=demo)[0]

    with app_conn(**world.admin_ctx(), commit=True) as c:
        first = import_catalogue(c, world.admin)
    assert first["products_created"] == 43 and first["prices_created"] == 43 and first["demo_deactivated"] == 5
    assert first["brands_created"] == 11 and first["categories_created"] == 5 and first["manufacturers_created"] == 1

    with app_conn(**world.admin_ctx(), commit=True) as c:
        second = import_catalogue(c, world.admin)
    assert second["products_created"] == 0 and second["prices_created"] == 0 and second["brands_created"] == 0 and second["categories_created"] == 0
    assert second["products_existing"] == 43 and second["prices_existing"] == 43 and second["demo_deactivated"] == 0 and second["demo_already_inactive"] == 5

    codes = [i.code for i in CATALOGUE]
    rows = osql("select p.product_code, p.status::text, b.name, c.name, p.manufacturer_id, p.hsn_code, p.barcode, p.tax_rate, o.piece_quantity, pr.piece_mrp, pr.pieces_per_case, "
                "pr.distributor_case_price, pr.full_case_price, pr.piece_price, pr.approval_status::text "
                "from products p join brands b on b.id = p.brand_id join categories c on c.id = p.category_id "
                "join product_packaging_options o on o.product_id = p.id and o.unit_code = 'CASE' join product_prices pr on pr.product_id = p.id where p.product_code = any(:c)", c=codes)
    assert len(rows) == 43
    by = {i.code: i for i in CATALOGUE}
    for code, status, brand, cat, manu, hsn, barcode, tax, case_q, pmrp, ppc, dist, retailer, piece_price, approval in rows:
        i = by[code]
        assert status == "PENDING" and approval == "PENDING" and (hsn, barcode) == (None, None) and tax == 0
        assert (manu is not None) == (i.brand == "Bisleri")  # only the verifiable manufacturer is linked
        assert (brand, cat, case_q, ppc, pmrp, dist) == (i.brand, i.category, i.ppc, i.ppc, i.piece_mrp, i.distributor)
        assert pmrp * ppc == i.case_mrp
        assert retailer is None and piece_price is None  # never derived from the distributor price
    assert Counter(r[2] for r in rows) == EXPECTED_BRANDS
    assert osql("select count(*) from products where product_code = any(:c)", c=codes)[0][0] == 43
    assert osql("select count(*) from product_packaging_options o join products p on p.id = o.product_id where p.product_code = any(:c)", c=codes)[0][0] == 86
    assert osql("select count(*) from brands where name = any(:n)", n=list(EXPECTED_BRANDS))[0][0] == 11
    assert all(s == "INACTIVE" for (s,) in osql("select status::text from products where id = any(:p)", p=demo))
    assert osql("select count(*), coalesce(sum(quantity_delta_pieces),0) from stock_movements where product_id = any(:p)", p=demo)[0] == ledger
    after = _snapshot()
    assert after == before  # no user, customer, order, invoice, payment or stock change
    # the world's own approved product is untouched
    assert osql("select status::text from products where id = :p", p=world.product)[0][0] == "APPROVED"


def test_existing_product_with_different_figures_is_not_overwritten(world):
    from dataclasses import replace
    with app_conn(**world.admin_ctx(), commit=True) as c:
        import_catalogue(c, world.admin)
    changed = [replace(CATALOGUE[0], distributor=Decimal("121"))] + CATALOGUE[1:]
    with app_conn(**world.admin_ctx()) as c, pytest.raises(RuntimeError, match="differ"):
        import_catalogue(c, world.admin, changed)
