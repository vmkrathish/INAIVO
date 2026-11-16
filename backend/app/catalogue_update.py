"""Catalogue update for the November 2026 cycle (idempotent; runs inside the caller's transaction, ADMIN context).

  1. renames five existing 750ml products to 740ml (name + code only: product id, stock, prices, history untouched)
  2. adds Bisleri Rockstar 300ml and six 200ml glass-bottle SKUs as PENDING products (no price rows: no SRS rate is verified)
  3. deactivates "Charged by Thums Up 250ml" (soft: status INACTIVE, history kept)

Nothing here touches stock, prices, orders or invoices. A figure that cannot be verified is left unset and reported.
"""
from dataclasses import dataclass
from decimal import Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.audit.service import audit

# (old code, old name, new code, new name): the only 750ml products of the six brands in the catalogue.
# Maaza has no 750ml product (its sizes are 250ml, 600ml, 1.2L, 1.5L), so there is nothing to rename for it.
RENAMES = [
    ("CC-ORIGINAL-750ML", "Coca-Cola Original 750ml", "CC-ORIGINAL-740ML", "Coca-Cola Original 740ml"),
    ("TU-750ML", "Thums Up 750ml", "TU-740ML", "Thums Up 740ml"),
    ("SPR-750ML", "Sprite 750ml", "SPR-740ML", "Sprite 740ml"),
    ("FAN-ORANGE-750ML", "Fanta Orange 750ml", "FAN-ORANGE-740ML", "Fanta Orange 740ml"),
    ("LIM-750ML", "Limca 750ml", "LIM-740ML", "Limca 740ml"),
]
DEACTIVATE = [("TU-CHARGED-250ML", "Charged by Thums Up 250ml")]


@dataclass(frozen=True)
class NewSku:
    code: str
    name: str
    template_code: str   # an existing product of the same brand: brand, category and manufacturer are copied from it
    pack_label: str      # display name of the pack option ("Case" / "Tray")
    pack_quantity: int | None  # None = not verified: only a Piece option is created until the agency confirms the tray size
    new_brand: str | None = None      # brand to create (reused when it already exists); then template_code only supplies the category
    category_name: str | None = None  # explicit category for a brand with no template product


NEW_SKUS = [
    NewSku("BIS-ROCKSTAR-300ML", "Bisleri Rockstar 300ml Diamond Bottle", "BIS-250ML", "Case", 24),
    NewSku("CC-ORIGINAL-200ML-RGB", "Coca-Cola Original 200ml Glass Bottle", "CC-ORIGINAL-250ML", "Tray", 24),
    NewSku("TU-200ML-RGB", "Thums Up 200ml Glass Bottle", "TU-250ML", "Tray", 24),
    NewSku("MAZ-MANGO-200ML-RGB", "Maaza Mango 200ml Glass Bottle", "MAZ-MANGO-250ML", "Tray", None),
    NewSku("FAN-ORANGE-200ML-RGB", "Fanta Orange 200ml Glass Bottle", "FAN-ORANGE-250ML", "Tray", None),
    NewSku("SPR-200ML-RGB", "Sprite 200ml Glass Bottle", "SPR-250ML", "Tray", None),
    NewSku("LIM-200ML-RGB", "Limca 200ml Glass Bottle", "LIM-250ML", "Tray", None),
]

# Production Catalogue Update (16 Nov 2026). No case/box quantity or price could be verified from a reliable source for any of
# these, so every one is created PENDING with a Piece option only and no price row; the agency confirms quantities and rates.
# (Maaza 135ml was later confirmed by the owner as Tetra Pak, 40 per case; production was corrected in place by correct_maaza_135.)
# Bovonto and Vibro brands have no verified manufacturer in this catalogue, so manufacturer stays unset rather than guessed.
NEW_SKUS_2 = [
    NewSku("BOV-300ML", "Bovonto 300ml", "", "Case", None, new_brand="Bovonto", category_name="Soft Drinks"),
    NewSku("BOV-500ML", "Bovonto 500ml", "", "Case", None, new_brand="Bovonto", category_name="Soft Drinks"),
    NewSku("BOV-1.5L", "Bovonto 1.5L", "", "Case", None, new_brand="Bovonto", category_name="Soft Drinks"),
    NewSku("VIB-300ML", "Vibro 300ml", "", "Case", None, new_brand="Vibro", category_name="Soft Drinks"),
    NewSku("VIB-500ML", "Vibro 500ml", "", "Case", None, new_brand="Vibro", category_name="Soft Drinks"),
    NewSku("MAZ-MANGO-135ML-TETRAPAK", "Maaza Mango 135ml Tetra Pak", "MAZ-MANGO-250ML", "Case", 40),
]


def update_catalogue(db: Session, admin_id: UUID) -> dict:
    r = {"renamed": 0, "already_renamed": 0, "created": 0, "already_present": 0, "tray_unverified": 0, "deactivated": 0, "already_inactive": 0}
    for old_code, old_name, new_code, new_name in RENAMES:
        old = db.execute(text("select id, name from products where product_code = :c"), {"c": old_code}).first()
        new = db.execute(text("select id from products where product_code = :c"), {"c": new_code}).first()
        if old is None and new is not None:
            r["already_renamed"] += 1
        elif old is None:
            raise RuntimeError(f"{old_code}: product not found; nothing to rename")
        elif new is not None:
            raise RuntimeError(f"{new_code} already exists next to {old_code}; resolve the duplicate manually")
        elif old[1] != old_name:
            raise RuntimeError(f"{old_code}: name is '{old[1]}', expected '{old_name}'; not renamed")
        else:
            if db.execute(text("select 1 from products where lower(name) = lower(:n)"), {"n": new_name}).first():
                raise RuntimeError(f"a product named '{new_name}' already exists; not renamed")
            db.execute(text("update products set product_code = :nc, name = :nn, updated_by = :a where id = :p"), {"nc": new_code, "nn": new_name, "a": admin_id, "p": old[0]})
            r["renamed"] += 1
    for s in NEW_SKUS:
        have = db.execute(text("select id, name from products where product_code = :c"), {"c": s.code}).first()
        if have is not None:
            if have[1] != s.name:
                raise RuntimeError(f"{s.code}: exists as '{have[1]}', expected '{s.name}'; not overwritten")
            r["already_present"] += 1
            continue
        if db.execute(text("select 1 from products where lower(name) = lower(:n)"), {"n": s.name}).first():
            raise RuntimeError(f"a product named '{s.name}' already exists under another code")
        tpl = db.execute(text("select brand_id, category_id, manufacturer_id from products where product_code = :c"), {"c": s.template_code}).first()
        if tpl is None:
            raise RuntimeError(f"{s.code}: template product {s.template_code} (brand/category source) not found")
        pid = db.execute(text("insert into products (product_code, name, brand_id, category_id, manufacturer_id, created_by) values (:c, :n, :b, :k, :m, :a) returning id"),
                         {"c": s.code, "n": s.name, "b": tpl[0], "k": tpl[1], "m": tpl[2], "a": admin_id}).scalar_one()
        db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'PIECE', 'Piece', 1)"), {"p": pid})
        if s.pack_quantity:
            db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', :d, :q)"), {"p": pid, "d": s.pack_label, "q": s.pack_quantity})
        else:
            r["tray_unverified"] += 1
        r["created"] += 1
    for code, name in DEACTIVATE:
        row = db.execute(text("select id, name, status::text from products where product_code = :c"), {"c": code}).first()
        if row is None:
            raise RuntimeError(f"{code}: product not found")
        if row[1] != name:
            raise RuntimeError(f"{code}: name is '{row[1]}', expected '{name}'; not deactivated")
        if row[2] == "INACTIVE":
            r["already_inactive"] += 1
        elif row[2] != "APPROVED":
            raise RuntimeError(f"{code}: status is {row[2]}; only an APPROVED product can be deactivated (approve or reject it in the app first)")
        else:
            db.execute(text("update products set status = 'INACTIVE', updated_by = :a where id = :p"), {"a": admin_id, "p": row[0]})
            r["deactivated"] += 1
    audit(db, actor_id=admin_id, action="catalogue.updated", entity_type="product", detail={k: v for k, v in r.items() if v})
    return r

TETRA_DESC = "Packaging: Tetra Pak (not PET or glass bottle). 40 pieces per case."


def correct_maaza_135(db: Session, admin_id: UUID) -> dict:
    """Corrects the existing PET Box product in place (same id, brand, audit history, status): Tetra Pak, 40 pieces per case.
    No price row is touched or created: which price type the agency's Rs 280 case rate is has not been confirmed."""
    old, new = "MAZ-MANGO-135ML-PETBOX", "MAZ-MANGO-135ML-TETRAPAK"
    row = db.execute(text("select id, status::text from products where product_code = :c"), {"c": old}).first()
    done = db.execute(text("select id, status::text from products where product_code = :c"), {"c": new}).first()
    if row is None and done is None:
        raise RuntimeError(f"{old}: product not found")
    if row is not None and done is not None:
        raise RuntimeError(f"both {old} and {new} exist; resolve the duplicate manually")
    pid = (row or done)[0]
    if row is not None:
        db.execute(text("update products set product_code = :n, name = 'Maaza Mango 135ml Tetra Pak', description = :d, updated_by = :a where id = :p"),
                   {"n": new, "d": TETRA_DESC, "a": admin_id, "p": pid})
    have = db.execute(text("select id, piece_quantity from product_packaging_options where product_id = :p and unit_code = 'CASE'"), {"p": pid}).first()
    if have is None:
        db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', 'Case', 40)"), {"p": pid})
    elif have[1] != 40:
        db.execute(text("update product_packaging_options set piece_quantity = 40, display_name = 'Case' where id = :i"), {"i": have[0]})
    r = {"renamed": int(row is not None), "case_set_to_40": int(have is None or have[1] != 40)}
    audit(db, actor_id=admin_id, action="catalogue.maaza_135_corrected", entity_type="product", entity_id=pid, detail=r)
    return r


def add_skus(db: Session, admin_id: UUID) -> dict:
    """Adds NEW_SKUS_2 (idempotent): creates the Bovonto and Vibro brands when missing, reuses existing brands, PENDING products,
    Piece option only (case/box conversion unset until verified), no price rows. Touches nothing that already exists."""
    r = {"brands_created": 0, "brands_reused": 0, "created": 0, "already_present": 0}
    for s in NEW_SKUS_2:
        have = db.execute(text("select id, name from products where product_code = :c"), {"c": s.code}).first()
        if have is not None:
            if have[1] != s.name:
                raise RuntimeError(f"{s.code}: exists as '{have[1]}', expected '{s.name}'; not overwritten")
            r["already_present"] += 1
            continue
        if db.execute(text("select 1 from products where lower(name) = lower(:n)"), {"n": s.name}).first():
            raise RuntimeError(f"a product named '{s.name}' already exists under another code")
        if s.new_brand:
            brand = db.execute(text("select id, manufacturer_id from brands where lower(name) = lower(:n)"), {"n": s.new_brand}).first()
            if brand is None:
                brand = db.execute(text("insert into brands (name) values (:n) returning id, manufacturer_id"), {"n": s.new_brand}).first()
                r["brands_created"] += 1
            else:
                r["brands_reused"] += 1
            cat = db.execute(text("select id from categories where name = :n"), {"n": s.category_name}).scalar_one_or_none()
            if cat is None:
                raise RuntimeError(f"{s.code}: category '{s.category_name}' not found")
            brand_id, category_id, mfr_id = brand[0], cat, brand[1]
        else:
            tpl = db.execute(text("select brand_id, category_id, manufacturer_id from products where product_code = :c"), {"c": s.template_code}).first()
            if tpl is None:
                raise RuntimeError(f"{s.code}: template product {s.template_code} not found")
            brand_id, category_id, mfr_id = tpl
        desc = TETRA_DESC if "Tetra Pak" in s.name else None
        pid = db.execute(text("insert into products (product_code, name, description, brand_id, category_id, manufacturer_id, created_by) values (:c, :n, :d, :b, :k, :m, :a) returning id"),
                         {"c": s.code, "n": s.name, "d": desc, "b": brand_id, "k": category_id, "m": mfr_id, "a": admin_id}).scalar_one()
        db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'PIECE', 'Piece', 1)"), {"p": pid})
        if s.pack_quantity:
            db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', :d, :q)"), {"p": pid, "d": s.pack_label, "q": s.pack_quantity})
        r["created"] += 1
    audit(db, actor_id=admin_id, action="catalogue.skus_added", entity_type="product", detail={k: v for k, v in r.items() if v})
    return r


def purge_product(db: Session, admin_id: UUID, code: str, name: str) -> dict:
    """Permanently removes one INACTIVE product that no business record references (migration 0020's purge_inactive_product)."""
    row = db.execute(text("select id, name, status::text from products where product_code = :c"), {"c": code}).first()
    if row is None:
        return {"removed": 0, "already_absent": 1}
    if row[1] != name:
        raise RuntimeError(f"{code}: name is '{row[1]}', expected '{name}'; not removed")
    found = {"packaging_options": db.execute(text("select count(*) from product_packaging_options where product_id = :p"), {"p": row[0]}).scalar_one(),
             "price_rows": db.execute(text("select count(*) from product_prices where product_id = :p"), {"p": row[0]}).scalar_one()}
    db.execute(text("select purge_inactive_product(:p, :u)"), {"p": row[0], "u": admin_id})
    audit(db, actor_id=admin_id, action="catalogue.product_removed", entity_type="product", entity_id=row[0], detail={"product_code": code, "name": name, **found})
    return {"removed": 1, **found}


def set_maaza_135_price(db: Session, admin_id: UUID) -> dict:
    """Owner-confirmed Case MRP Rs 280 / 40 pieces = Piece MRP Rs 7.00. Creates ONE PENDING price row (piece_mrp, pieces_per_case only);
    full_case_price (retailer), piece_price and distributor_case_price stay NULL; the product stays PENDING. Idempotent."""
    code = "MAZ-MANGO-135ML-TETRAPAK"
    row = db.execute(text("select id, status::text from products where product_code = :c"), {"c": code}).first()
    if row is None:
        raise RuntimeError(f"{code}: product not found")
    prices = db.execute(text("select piece_mrp, pieces_per_case, full_case_price, distributor_case_price, approval_status::text from product_prices where product_id = :p"), {"p": row[0]}).all()
    if prices:
        if len(prices) == 1 and (prices[0][0], prices[0][1]) == (Decimal("7.00"), 40) and prices[0][2] is None and prices[0][3] is None:
            return {"price_rows_created": 0, "already_set": 1}
        raise RuntimeError(f"{code}: a price row already exists {prices}; not overwritten")
    db.execute(text("insert into product_prices (product_id, full_case_price, piece_price, distributor_case_price, piece_mrp, pieces_per_case, effective_from, created_by) "
                    "values (:p, null, null, null, 7.00, 40, now(), :a)"), {"p": row[0], "a": admin_id})
    r = {"price_rows_created": 1, "piece_mrp": "7.00", "pieces_per_case": 40, "derived_case_mrp": "280.00", "product_status": row[1]}
    audit(db, actor_id=admin_id, action="catalogue.maaza_135_priced", entity_type="product", entity_id=row[0], detail=r)
    return r
