"""SRS Agency product catalogue import: 43 real products replace the demonstration catalogue.

What it does (idempotent: matches on the stable product code, so running it again creates nothing new):
  * brands, categories and manufacturers: looked up by name (case-insensitive) and created only when missing. A manufacturer is attached ONLY where it is
    verifiable from the brand owner's own site (Bisleri: Bisleri International Pvt. Ltd.). Tilo and the Coca-Cola portfolio stay unassigned: Coca-Cola
    products are bottled by regional franchise bottlers and Tilo's company could not be confirmed.
  * each product: PENDING (an administrator approves it), packaging CASE = supplied quantity and PIECE = 1, plus ONE pending price row that holds
    the supplied piece MRP, pieces per case and distributor case price. The retailer price (full_case_price) stays NULL: it is never derived from
    the distributor price or anything else; an administrator enters it before the price can be approved.
  * the five [DEMO] products are set to INACTIVE (they cannot be deleted: the stock ledger references them). Their demo brands, categories and
    manufacturers are deactivated (still referenced by those products); unreferenced demo price categories are deleted. Stock ledger, balances,
    inwards, demo prices and packaging remain untouched.
  * GST (tax_rate / hsn_code), barcode, description and image are left empty.
Runs as the signed-in ADMIN through the restricted runtime role (row-level security and workflow triggers apply), like seed_demo.
An existing product or price whose stored figures differ from the supplied ones is never overwritten: the run stops and says which.
"""
from dataclasses import dataclass
from decimal import Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.audit.service import audit

D = Decimal


@dataclass(frozen=True)
class Item:
    code: str
    name: str
    brand: str
    category: str
    ppc: int
    case_mrp: Decimal
    piece_mrp: Decimal
    distributor: Decimal
    manufacturer: str | None = None


WATER, SODA, SOFT, JUICE, ENERGY = "Packaged Drinking Water", "Soda and Club Soda", "Soft Drinks", "Juices and Fruit Drinks", "Energy Drinks"

_ROWS: list[tuple] = [
    # code, name, brand, category, qty/case, MRP/case, MRP/piece, distributor/case
    ("BIS-250ML", "Bisleri 250ml", "Bisleri", WATER, 24, 144, 6, 120),
    ("BIS-500ML", "Bisleri 500ml", "Bisleri", WATER, 24, 240, 10, 192),
    ("BIS-1L", "Bisleri 1L", "Bisleri", WATER, 12, 240, 20, 192),
    ("BIS-2L", "Bisleri 2L", "Bisleri", WATER, 9, 270, 30, 225),
    ("BIS-5L", "Bisleri 5L", "Bisleri", WATER, 1, 80, 80, 65),
    ("BIS-10L", "Bisleri 10L", "Bisleri", WATER, 1, 130, 130, 105),
    ("BIS-CLUBSODA-300ML", "Bisleri Club Soda 300ml", "Bisleri", SODA, 24, 240, 10, 200),
    ("BIS-CLUBSODA-600ML", "Bisleri Club Soda 600ml", "Bisleri", SODA, 24, 432, 18, 360),
    ("BIS-LIMONATA-160ML", "Bisleri Limonata 160ml", "Bisleri", SOFT, 24, 240, 10, 200),
    ("TILO-BLACK-200ML", "Tilo Black (Cola) 200ml", "Tilo", SOFT, 30, 360, 12, 270),
    ("TILO-ORANGE-200ML", "Tilo Orange 200ml", "Tilo", SOFT, 30, 360, 12, 270),
    ("TILO-LEMON-200ML", "Tilo Lemon 200ml", "Tilo", SOFT, 30, 360, 12, 270),
    ("TILO-MANGO-200ML", "Tilo Mango 200ml", "Tilo", SOFT, 30, 360, 12, 270),
    ("TILO-LIME-200ML", "Tilo Lime (Citrus Lemon) 200ml", "Tilo", SOFT, 30, 360, 12, 270),
    ("CC-ORIGINAL-250ML", "Coca-Cola Original 250ml", "Coca-Cola", SOFT, 24, 480, 20, 400),
    ("CC-ORIGINAL-750ML", "Coca-Cola Original 750ml", "Coca-Cola", SOFT, 24, 1080, 45, 900),
    ("CC-ORIGINAL-1.25L", "Coca-Cola Original 1.25L", "Coca-Cola", SOFT, 12, 840, 70, 700),
    ("CC-ORIGINAL-2.25L", "Coca-Cola Original 2.25L", "Coca-Cola", SOFT, 9, 900, 100, 810),
    ("TU-250ML", "Thums Up 250ml", "Thums Up", SOFT, 24, 480, 20, 400),
    ("TU-750ML", "Thums Up 750ml", "Thums Up", SOFT, 24, 1080, 45, 900),
    ("TU-1.25L", "Thums Up 1.25L", "Thums Up", SOFT, 12, 840, 70, 700),
    ("TU-2.25L", "Thums Up 2.25L", "Thums Up", SOFT, 9, 900, 100, 810),
    ("SPR-250ML", "Sprite 250ml", "Sprite", SOFT, 24, 480, 20, 400),
    ("SPR-750ML", "Sprite 750ml", "Sprite", SOFT, 24, 1080, 45, 900),
    ("SPR-1.25L", "Sprite 1.25L", "Sprite", SOFT, 12, 840, 70, 700),
    ("SPR-2.25L", "Sprite 2.25L", "Sprite", SOFT, 9, 900, 100, 810),
    ("FAN-ORANGE-250ML", "Fanta Orange 250ml", "Fanta", SOFT, 24, 480, 20, 400),
    ("FAN-ORANGE-750ML", "Fanta Orange 750ml", "Fanta", SOFT, 24, 1080, 45, 900),
    ("FAN-ORANGE-1.25L", "Fanta Orange 1.25L", "Fanta", SOFT, 12, 840, 70, 700),
    ("FAN-ORANGE-2.25L", "Fanta Orange 2.25L", "Fanta", SOFT, 9, 900, 100, 810),
    ("LIM-250ML", "Limca 250ml", "Limca", SOFT, 24, 480, 20, 400),
    ("LIM-750ML", "Limca 750ml", "Limca", SOFT, 24, 1080, 45, 900),
    ("LIM-1.25L", "Limca 1.25L", "Limca", SOFT, 12, 840, 70, 700),
    ("MAZ-MANGO-250ML", "Maaza Mango 250ml", "Maaza", JUICE, 24, 600, 25, 504),
    ("MAZ-MANGO-600ML", "Maaza Mango 600ml", "Maaza", JUICE, 24, 1008, 42, 840),
    ("MAZ-MANGO-1.2L", "Maaza Mango 1.2L", "Maaza", JUICE, 12, 900, 75, 750),
    ("MAZ-MANGO-1.5L", "Maaza Mango 1.5L", "Maaza", JUICE, 12, 1080, 90, 900),
    ("MM-PULPY-ORANGE-250ML", "Minute Maid Pulpy Orange 250ml", "Minute Maid", JUICE, 24, 600, 25, 504),
    ("MM-PULPY-ORANGE-1L", "Minute Maid Pulpy Orange 1L", "Minute Maid", JUICE, 12, 1080, 90, 900),
    ("CC-ZERO-300ML", "Coca-Cola Zero Sugar 300ml", "Coca-Cola", SOFT, 24, 960, 40, 816),
    ("DC-300ML", "Diet Coke 300ml", "Diet Coke", SOFT, 24, 1200, 50, 1020),
    ("KIN-CLUBSODA-750ML", "Kinley Club Soda 750ml", "Kinley", SODA, 24, 480, 20, 408),
    ("TU-CHARGED-250ML", "Charged by Thums Up 250ml", "Thums Up", ENERGY, 24, 480, 20, 408),
]
BISLERI_MANUFACTURER = "Bisleri International Pvt. Ltd."  # verified on bisleri.com (owner and maker of Bisleri water, Club Soda, Limonata)
MANUFACTURER_OF_BRAND = {"Bisleri": BISLERI_MANUFACTURER}
CATALOGUE = [Item(c, n, b, cat, q, D(m), D(pm), D(d), MANUFACTURER_OF_BRAND.get(b)) for c, n, b, cat, q, m, pm, d in _ROWS]
DEMO_CODE_PATTERN = "DEMO-%"


def validate_catalogue(items: list[Item] = CATALOGUE) -> None:
    """Pure checks on the supplied data (no database): count, unique codes and names, case MRP = piece MRP x pieces per case, distributor <= case MRP."""
    if len(items) != 43:
        raise ValueError(f"expected 43 products, have {len(items)}")
    if len({i.code for i in items}) != len(items) or len({i.name for i in items}) != len(items):
        raise ValueError("product codes and names must be unique")
    for i in items:
        if i.ppc < 1:
            raise ValueError(f"{i.code}: pieces per case must be at least 1")
        if i.piece_mrp * i.ppc != i.case_mrp:
            raise ValueError(f"{i.code}: case MRP {i.case_mrp} != piece MRP {i.piece_mrp} x {i.ppc}")
        if not (0 <= i.distributor <= i.case_mrp):
            raise ValueError(f"{i.code}: distributor price {i.distributor} is outside 0..case MRP {i.case_mrp}")


def _one(db: Session, sql: str, **p):
    return db.execute(text(sql), p).scalar_one()


def _first(db: Session, sql: str, **p):
    row = db.execute(text(sql), p).first()
    return row[0] if row else None


def _master(db: Session, table: str, name: str, report: dict, manufacturer: UUID | None = None) -> UUID:
    """Reuse a brand / category / manufacturer of that name (any case) or create it. A brand matches on its manufacturer too."""
    if table == "brands":
        where, extra = "lower(name) = lower(:n) and manufacturer_id is not distinct from :m", {"m": manufacturer}
    elif table == "categories":
        where, extra = "lower(name) = lower(:n) and parent_id is null", {}
    else:
        where, extra = "lower(name) = lower(:n)", {}
    found = _first(db, f"select id from {table} where {where} order by id limit 1", n=name, **extra)
    if found:
        report[f"{table}_reused"] += 1
        return found
    report[f"{table}_created"] += 1
    if table == "brands":
        return _one(db, "insert into brands (name, manufacturer_id) values (:n, :m) returning id", n=name, m=manufacturer)
    return _one(db, f"insert into {table} (name) values (:n) returning id", n=name)


def import_catalogue(db: Session, admin_id: UUID, items: list[Item] = CATALOGUE) -> dict:
    """Runs inside the caller's transaction (the caller commits, or rolls back for a dry run). Returns a report of what changed."""
    validate_catalogue(items)
    r = {"brands_created": 0, "brands_reused": 0, "categories_created": 0, "categories_reused": 0, "products_created": 0, "products_existing": 0,
         "prices_created": 0, "prices_existing": 0, "demo_deactivated": 0, "demo_already_inactive": 0,
         "manufacturers_created": 0, "manufacturers_reused": 0, "demo_masters_deactivated": 0, "demo_price_categories_deleted": 0}
    brands: dict[str, UUID] = {}
    cats: dict[str, UUID] = {}
    makers: dict[str, UUID] = {}
    for i in items:
        if i.manufacturer and i.manufacturer not in makers:
            makers[i.manufacturer] = _master(db, "manufacturers", i.manufacturer, r)
        if i.brand not in brands:
            brands[i.brand] = _master(db, "brands", i.brand, r, makers.get(i.manufacturer) if i.manufacturer else None)
        if i.category not in cats:
            cats[i.category] = _master(db, "categories", i.category, r)
    for i in items:
        row = db.execute(text("select id, name, brand_id, category_id, manufacturer_id from products where product_code = :c"), {"c": i.code}).first()
        if row is None:
            if db.execute(text("select 1 from products where lower(name) = lower(:n) and product_code not like :d"), {"n": i.name, "d": DEMO_CODE_PATTERN}).first():
                raise RuntimeError(f"{i.code}: a product named '{i.name}' already exists under another code; resolve before importing")
            pid = _one(db, "insert into products (product_code, name, brand_id, category_id, manufacturer_id, created_by) values (:c, :n, :b, :k, :m, :a) returning id",
                       c=i.code, n=i.name, b=brands[i.brand], k=cats[i.category], m=makers.get(i.manufacturer) if i.manufacturer else None, a=admin_id)
            r["products_created"] += 1
        else:
            pid = row[0]
            if (row[1], row[2], row[3], row[4]) != (i.name, brands[i.brand], cats[i.category], makers.get(i.manufacturer) if i.manufacturer else None):
                raise RuntimeError(f"{i.code}: existing product differs from the supplied data (name/brand/category/manufacturer); not overwritten")
            r["products_existing"] += 1
        db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', 'Case', :q) on conflict (product_id, unit_code) do nothing"), {"p": pid, "q": i.ppc})
        db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'PIECE', 'Piece', 1) on conflict (product_id, unit_code) do nothing"), {"p": pid})
        case = _one(db, "select piece_quantity from product_packaging_options where product_id = :p and unit_code = 'CASE'", p=pid)
        if case != i.ppc:
            raise RuntimeError(f"{i.code}: stored case quantity {case} differs from supplied {i.ppc}; not overwritten")
        prices = db.execute(text("select id, piece_mrp, pieces_per_case, distributor_case_price, full_case_price from product_prices where product_id = :p order by created_at"), {"p": pid}).all()
        if not prices:
            db.execute(text("insert into product_prices (product_id, full_case_price, piece_price, distributor_case_price, piece_mrp, pieces_per_case, effective_from, created_by) "
                            "values (:p, null, null, :d, :m, :n, now(), :a)"), {"p": pid, "d": i.distributor, "m": i.piece_mrp, "n": i.ppc, "a": admin_id})
            r["prices_created"] += 1
        else:
            if (prices[0][1], prices[0][2], prices[0][3]) != (i.piece_mrp, i.ppc, i.distributor):
                raise RuntimeError(f"{i.code}: stored price figures differ from the supplied ones; not overwritten")
            r["prices_existing"] += 1
    demo = db.execute(text("select id, status::text from products where product_code like :d and name like '[DEMO]%'"), {"d": DEMO_CODE_PATTERN}).all()
    for pid, status in demo:
        if status == "INACTIVE":
            r["demo_already_inactive"] += 1
        else:
            db.execute(text("update products set status = 'INACTIVE', updated_by = :a where id = :p"), {"p": pid, "a": admin_id})
            r["demo_deactivated"] += 1
    # demo masters: still referenced by the (undeletable) demo products, so deactivate instead of delete
    for table, where in (("brands", "name like '[DEMO]%'"), ("categories", "name like '[DEMO]%'"), ("manufacturers", "name like '[DEMO]%'")):
        r["demo_masters_deactivated"] += db.execute(text(f"update {table} set active = false where {where} and active"), {}).rowcount
    r["demo_price_categories_deleted"] = db.execute(text(
        "delete from price_categories pc where pc.name like '[DEMO]%' and not exists (select 1 from price_category_products x where x.price_category_id = pc.id) "
        "and not exists (select 1 from product_prices y where y.price_category_id = pc.id)")).rowcount
    audit(db, actor_id=admin_id, action="catalogue.imported", entity_type="product", detail={k: v for k, v in r.items() if v})
    return r
