"""Catalogue update for the November 2026 cycle (idempotent; runs inside the caller's transaction, ADMIN context).

  1. renames five existing 750ml products to 740ml (name + code only: product id, stock, prices, history untouched)
  2. adds Bisleri Rockstar 300ml and six 200ml glass-bottle SKUs as PENDING products (no price rows: no SRS rate is verified)
  3. deactivates "Charged by Thums Up 250ml" (soft: status INACTIVE, history kept)

Nothing here touches stock, prices, orders or invoices. A figure that cannot be verified is left unset and reported.
"""
from dataclasses import dataclass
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


NEW_SKUS = [
    NewSku("BIS-ROCKSTAR-300ML", "Bisleri Rockstar 300ml Diamond Bottle", "BIS-250ML", "Case", 24),
    NewSku("CC-ORIGINAL-200ML-RGB", "Coca-Cola Original 200ml Glass Bottle", "CC-ORIGINAL-250ML", "Tray", 24),
    NewSku("TU-200ML-RGB", "Thums Up 200ml Glass Bottle", "TU-250ML", "Tray", 24),
    NewSku("MAZ-MANGO-200ML-RGB", "Maaza Mango 200ml Glass Bottle", "MAZ-MANGO-250ML", "Tray", None),
    NewSku("FAN-ORANGE-200ML-RGB", "Fanta Orange 200ml Glass Bottle", "FAN-ORANGE-250ML", "Tray", None),
    NewSku("SPR-200ML-RGB", "Sprite 200ml Glass Bottle", "SPR-250ML", "Tray", None),
    NewSku("LIM-200ML-RGB", "Limca 200ml Glass Bottle", "LIM-250ML", "Tray", None),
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
