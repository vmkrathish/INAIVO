"""The November catalogue update: 740ml renames keep ids/prices/stock, new SKUs are PENDING without prices, one product deactivated, idempotent.
Runs inside one rolled-back transaction, after the import test (which leaves the 43 products behind)."""
import pytest
from sqlalchemy import text

from app.catalogue_import import import_catalogue
from app.catalogue_update import DEACTIVATE, NEW_SKUS, RENAMES, update_catalogue
from tests.conftest import app_conn

SIX_BRANDS_200 = {"Coca-Cola", "Thums Up", "Maaza", "Fanta", "Sprite", "Limca"}


def test_catalogue_update_flow(world):
    with app_conn(**world.admin_ctx(), commit=False) as c:
        import_catalogue(c, world.admin)
        # put the five products back into the production state (750ml names and codes) without touching anything else
        for old_code, old_name, new_code, new_name in RENAMES:
            c.execute(text("update products set product_code = :o, name = :on where product_code = :n"), {"o": old_code, "on": old_name, "n": new_code})
        c.execute(text("select approve_product((select id from products where product_code = 'TU-CHARGED-250ML'), :a, true)"), {"a": world.admin})
        ids = {code: i for code, i in c.execute(text("select product_code, id from products where product_code = any(:c)"), {"c": [r[0] for r in RENAMES]}).all()}
        prices_before = c.execute(text("select product_id, piece_mrp, pieces_per_case, distributor_case_price, full_case_price, approval_status::text from product_prices order by product_id, created_at")).all()
        names_before = {k: v for k, v in c.execute(text("select product_code, name from products where product_code <> all(:skip)"),
                                                    {"skip": [r[0] for r in RENAMES] + ["TU-CHARGED-250ML"]}).all()}
        total_before = c.execute(text("select count(*) from products")).scalar_one()

        first = update_catalogue(c, world.admin)
        assert first["renamed"] == 5 and first["created"] == len(NEW_SKUS) == 7 and first["deactivated"] == 1 and first["tray_unverified"] == 4

        # renamed: same id, new code/name, no 750ml left among the six brands, old codes gone
        for old_code, _, new_code, new_name in RENAMES:
            row = c.execute(text("select id, name from products where product_code = :c"), {"c": new_code}).one()
            assert row[0] == ids[old_code] and row[1] == new_name and "740ml" in new_name
            assert c.execute(text("select count(*) from products where product_code = :c"), {"c": old_code}).scalar_one() == 0
        assert c.execute(text("select count(*) from products p join brands b on b.id = p.brand_id where p.name ilike '%750ml%' and b.name = any(:b)"), {"b": list(SIX_BRANDS_200)}).scalar_one() == 0
        # the Kinley 750ml and every other product keep their names
        assert names_before == {k: v for k, v in c.execute(text("select product_code, name from products where product_code = any(:c)"), {"c": list(names_before)}).all()}

        # prices untouched (also no price rows for the new SKUs)
        prices_after = c.execute(text("select product_id, piece_mrp, pieces_per_case, distributor_case_price, full_case_price, approval_status::text from product_prices order by product_id, created_at")).all()
        assert prices_after == prices_before
        assert c.execute(text("select count(*) from product_prices where product_id in (select id from products where product_code = any(:c))"), {"c": [s.code for s in NEW_SKUS]}).scalar_one() == 0

        # new SKUs: PENDING, correct brand, tray/case quantities as documented, distinct codes and names
        assert c.execute(text("select count(*) from products")).scalar_one() == total_before + 7
        for s in NEW_SKUS:
            row = c.execute(text("select p.status::text, b.name, p.name from products p join brands b on b.id = p.brand_id where p.product_code = :c"), {"c": s.code}).one()
            assert row[0] == "PENDING" and row[2] == s.name
            if s.code.endswith("-RGB"):
                assert "200ml Glass Bottle" in s.name and row[1] in SIX_BRANDS_200
            q = c.execute(text("select unit_code, display_name, piece_quantity from product_packaging_options where product_id = (select id from products where product_code = :c) order by unit_code"), {"c": s.code}).all()
            assert ("PIECE", "Piece", 1) in q
            assert (("CASE", s.pack_label, s.pack_quantity) in q) if s.pack_quantity else (len(q) == 1)
        assert c.execute(text("select b.name from products p join brands b on b.id = p.brand_id where p.product_code = 'BIS-ROCKSTAR-300ML'")).scalar_one() == "Bisleri"

        # deactivated: the Charged product only; Tilo Lime 200ml and everything else keep their status
        for code, _ in DEACTIVATE:
            assert c.execute(text("select status::text from products where product_code = :c"), {"c": code}).scalar_one() == "INACTIVE"
        assert c.execute(text("select status::text from products where product_code = 'TILO-LIME-200ML'")).scalar_one() == "PENDING"

        # idempotent
        again = update_catalogue(c, world.admin)
        assert again["renamed"] == 0 and again["created"] == 0 and again["deactivated"] == 0
        assert again["already_renamed"] == 5 and again["already_present"] == 7 and again["already_inactive"] == 1
        # and the importer, run after the update, finds everything consistent (740ml codes, INACTIVE status accepted)
        third = import_catalogue(c, world.admin)
        assert third["products_created"] == 0 and third["products_existing"] == 43


def test_refuses_to_rename_a_different_pack(world):
    with app_conn(**world.admin_ctx(), commit=False) as c:
        import_catalogue(c, world.admin)
        c.execute(text("update products set product_code = 'TU-750ML', name = 'Thums Up 750ml Special' where product_code = 'TU-740ML'"))
        with pytest.raises(RuntimeError, match="expected"):
            update_catalogue(c, world.admin)
