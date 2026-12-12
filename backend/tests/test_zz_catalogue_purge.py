"""Production Catalogue Update (Nov 2026): six new PENDING SKUs and the Maaza 135ml corrections. (The permanent-removal tests were retired: migration 0053 made the purge functions owner-only, so the runtime role can no longer call them.)"""
import pytest
from sqlalchemy import text

from app.catalogue_import import import_catalogue
from app.catalogue_update import NEW_SKUS_2, add_skus

CODES = [s.code for s in NEW_SKUS_2]


def _roles(world):
    return [dict(user_id=world.admin, role="ADMIN"), dict(user_id=world.office, role="OFFICE_STAFF"),
            dict(user_id=world.salesman, role="SALESMAN"), dict(user_id=world.cust_user1, role="CUSTOMER")]


def test_add_skus_pending_piece_only_no_prices_idempotent(world):
    from tests.conftest import app_conn
    with app_conn(**world.admin_ctx(), commit=False) as c:
        import_catalogue(c, world.admin)
        prices_before = c.execute(text("select count(*) from product_prices")).scalar_one()
        names_before = c.execute(text("select md5(string_agg(product_code || name || status::text, ',' order by product_code)) from products")).scalar_one()
        brands_before = {r[0] for r in c.execute(text("select name from brands")).all()}
        first = add_skus(c, world.admin)
        assert first["created"] == 6 and first["brands_created"] == 2 and first["already_present"] == 0
        assert add_skus(c, world.admin)["created"] == 0
        rows = c.execute(text("""select p.product_code, p.status::text, b.name, p.name, p.description,
                (select string_agg(unit_code || ':' || piece_quantity, ',' order by unit_code) from product_packaging_options o where o.product_id = p.id),
                (select count(*) from product_prices x where x.product_id = p.id)
                from products p join brands b on b.id = p.brand_id where p.product_code = any(:c) order by 1"""), {"c": CODES}).all()
        assert len(rows) == 6
        for code, status, brand, name, desc, packs, nprices in rows:
            assert status == "PENDING" and nprices == 0
            assert packs == ("CASE:40,PIECE:1" if code.startswith("MAZ") else "PIECE:1")
        by = {r[0]: r for r in rows}
        assert by["MAZ-MANGO-135ML-TETRAPAK"][2] == "Maaza" and "Tetra Pak" in by["MAZ-MANGO-135ML-TETRAPAK"][3] and "40 pieces per case" in by["MAZ-MANGO-135ML-TETRAPAK"][4]
        assert {by[k][2] for k in CODES if k.startswith("BOV")} == {"Bovonto"} and {by[k][2] for k in CODES if k.startswith("VIB")} == {"Vibro"}
        assert c.execute(text("select count(*) from product_prices")).scalar_one() == prices_before
        assert {r[0] for r in c.execute(text("select name from brands")).all()} - brands_before == {"Bovonto", "Vibro"}
        # existing products unchanged
        assert c.execute(text("select md5(string_agg(product_code || name || status::text, ',' order by product_code)) from products where product_code <> all(:c)"), {"c": CODES}).scalar_one() == names_before


def test_correct_maaza_135_in_place(world):
    from app.catalogue_update import correct_maaza_135
    from tests.conftest import app_conn
    with app_conn(**world.admin_ctx(), commit=False) as c:
        import_catalogue(c, world.admin)
        add_skus(c, world.admin)
        # production state before the correction: PET Box, Piece only
        pid = c.execute(text("select id from products where product_code = 'MAZ-MANGO-135ML-TETRAPAK'")).scalar_one()
        c.execute(text("update products set product_code = 'MAZ-MANGO-135ML-PETBOX', name = 'Maaza Mango 135ml PET Box' where id = :p"), {"p": pid})
        c.execute(text("delete from product_packaging_options where product_id = :p and unit_code = 'CASE'"), {"p": pid})
        prices = c.execute(text("select count(*) from product_prices")).scalar_one()
        assert correct_maaza_135(c, world.admin) == {"renamed": 1, "case_set_to_40": 1}
        assert correct_maaza_135(c, world.admin) == {"renamed": 0, "case_set_to_40": 0}
        row = c.execute(text("select id, name, status::text, (select string_agg(unit_code || ':' || piece_quantity, ',' order by unit_code) from product_packaging_options where product_id = products.id) from products where product_code = 'MAZ-MANGO-135ML-TETRAPAK'")).one()
        assert row == (pid, "Maaza Mango 135ml Tetra Pak", "PENDING", "CASE:40,PIECE:1")
        assert c.execute(text("select count(*) from product_prices")).scalar_one() == prices


def test_price_maaza_135_one_pending_row_mrp_only(world):
    from decimal import Decimal
    from app.catalogue_update import correct_maaza_135, set_maaza_135_price
    from tests.conftest import app_conn
    with app_conn(**world.admin_ctx(), commit=False) as c:
        import_catalogue(c, world.admin)
        add_skus(c, world.admin)
        before = c.execute(text("select count(*) from product_prices")).scalar_one()
        assert set_maaza_135_price(c, world.admin)["price_rows_created"] == 1
        assert set_maaza_135_price(c, world.admin)["already_set"] == 1
        assert c.execute(text("select count(*) from product_prices")).scalar_one() == before + 1
        row = c.execute(text("select x.piece_mrp, x.pieces_per_case, x.full_case_price, x.piece_price, x.approval_status::text, p.status::text "
                             "from product_prices x join products p on p.id = x.product_id where p.product_code = 'MAZ-MANGO-135ML-TETRAPAK'")).one()
        assert row == (Decimal("7.00"), 40, None, None, "PENDING", "PENDING")
        assert row[0] * row[1] == Decimal("280.00")
