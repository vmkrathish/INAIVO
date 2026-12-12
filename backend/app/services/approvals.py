from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.models import Products
from app.services.catalogue import q2
from app.services.products import LABELS, _jsonable, _packaging_now, change_conflicts

_ORDER = ("name", "hsn_code", "description", "barcode", "brand_id", "category_id", "manufacturer_id", "packaging", "image_file_id")


def _pack_text(p: dict | None) -> str:
    if not p or not p.get("pieces_per_case"):
        return "—"
    out = f"{p['pieces_per_case']} pieces per case"
    if p.get("half_case_pieces"):
        out += f" · half case {p['half_case_pieces']}"
    if p.get("quarter_case_pieces"):
        out += f" · quarter case {p['quarter_case_pieces']}"
    return out


def _brand_view(db: Session, brand_id) -> dict:
    """Brand name plus the category and manufacturer it decides."""
    if not brand_id:
        return {"brand": None, "category": None, "manufacturer": None}
    r = db.execute(text("select b.name, c.name, m.name from brands b left join categories c on c.id = b.category_id left join manufacturers m on m.id = b.manufacturer_id where b.id = :i"), {"i": brand_id}).first()
    return {"brand": r[0], "category": r[1], "manufacturer": r[2]} if r else {"brand": None, "category": None, "manufacturer": None}


def _compare(db: Session, product: Products, data: dict) -> tuple[list[dict], bool]:
    """Field-by-field: the approved value now against the requested one. A field is flagged when the approved value changed after the request was made."""
    stale = set(change_conflicts(db, product, data))
    asked = {k for k in data if not k.startswith("_")}
    cur_brand = _brand_view(db, product.brand_id)
    new_brand = _brand_view(db, data["brand_id"]) if data.get("brand_id") else None
    rows: list[dict] = []
    for k in _ORDER:
        if k == "category_id":
            if k in asked:   # the category is the product's own: shown as asked, next to what it is now
                names = {r[0]: r[1] for r in db.execute(text("select id, name from categories where id = any(cast(:ids as uuid[]))"), {"ids": [product.category_id, UUID(str(data["category_id"]))]})}
                rows.append({"field": k, "label": LABELS[k], "current": names.get(product.category_id), "requested": names.get(UUID(str(data["category_id"]))) or "—", "conflict": k in stale})
        elif k == "manufacturer_id" and new_brand is not None:
            rows.append({"field": k, "label": LABELS[k], "current": cur_brand["manufacturer"], "requested": new_brand["manufacturer"] or "—", "conflict": False})
        elif k in asked:
            if k == "brand_id":
                cur, new = cur_brand["brand"], (new_brand or {}).get("brand")
            elif k == "packaging":
                cur, new = _pack_text(_packaging_now(db, product.id)), _pack_text(data["packaging"])
            elif k == "image_file_id":
                cur, new = ("Current picture" if product.image_file_id else "No picture"), "New picture"
            else:
                cur, new = _jsonable(getattr(product, k, None)), data.get(k)
            rows.append({"field": k, "label": LABELS.get(k, k), "current": None if cur is None else str(cur), "requested": None if new is None else str(new), "conflict": k in stale})
    return rows, bool(stale)


def pending(db: Session, cost_visible: bool = False) -> dict:
    products = [dict(r, kind="NEW_PRODUCT") for r in db.execute(text(
        "select p.id, p.product_code, p.name, u.full_name as created_by_name, p.created_at from products p left join users u on u.id = p.created_by "
        "where p.status = 'PENDING' order by p.created_at")).mappings()]
    prices = []
    for r in db.execute(text(
            "select pp.id, pp.product_id, p.product_code, p.name as product_name, pp.piece_mrp, pp.full_case_price, pp.pieces_per_case, pp.created_at, u.full_name as created_by_name, "
            "(select cur.full_case_price from product_prices cur where cur.product_id = pp.product_id and cur.approval_status = 'APPROVED' and cur.effective_from <= now() "
            " and (cur.effective_to is null or cur.effective_to > now()) order by cur.effective_from desc limit 1) as current_price, "
            "(select cur.piece_mrp from product_prices cur where cur.product_id = pp.product_id and cur.approval_status = 'APPROVED' and cur.effective_from <= now() "
            " and (cur.effective_to is null or cur.effective_to > now()) order by cur.effective_from desc limit 1) as current_mrp, "
            "(select cur.pieces_per_case from product_prices cur where cur.product_id = pp.product_id and cur.approval_status = 'APPROVED' and cur.effective_from <= now() "
            " and (cur.effective_to is null or cur.effective_to > now()) order by cur.effective_from desc limit 1) as current_ppc, "
            "(select o.piece_quantity from product_packaging_options o where o.product_id = pp.product_id and o.unit_code = 'CASE' and o.active) as ppc "
            "from product_prices pp join products p on p.id = pp.product_id left join users u on u.id = pp.created_by where pp.approval_status = 'PENDING' order by pp.created_at")).mappings():
        n = r["pieces_per_case"] or r["ppc"]
        cn = r["current_ppc"] or r["ppc"]
        prices.append({"id": r["id"], "product_id": r["product_id"], "product_code": r["product_code"], "product_name": r["product_name"], "piece_mrp": r["piece_mrp"],
                       "case_mrp": q2(r["piece_mrp"] * n) if r["piece_mrp"] is not None and n else None, "retailer_case_price": r["full_case_price"],
                       "current_retailer_case_price": r["current_price"], "current_piece_mrp": r["current_mrp"],
                       "current_case_mrp": q2(r["current_mrp"] * cn) if r["current_mrp"] is not None and cn else None,
                       "created_by_name": r["created_by_name"], "created_at": r["created_at"]})
    changes = []
    for r in db.execute(text(
            "select c.id, c.product_id, p.product_code, p.name as product_name, c.request_type::text as request_type, c.proposed_data, c.status::text as status, u.full_name as requested_by_name, c.created_at "
            "from product_change_requests c left join products p on p.id = c.product_id left join users u on u.id = c.requested_by where c.status = 'PENDING' order by c.created_at")).mappings():
        row = dict(r)
        product = db.get(Products, r["product_id"]) if r["product_id"] else None
        row["changes"], row["conflict"] = _compare(db, product, r["proposed_data"] or {}) if product is not None else ([], False)
        row["proposed_data"] = {k: v for k, v in (r["proposed_data"] or {}).items() if not k.startswith("_")}   # the base snapshot is internal
        row["request_type"] = "Product Modification"
        changes.append(row)
    inwards = db.execute(text("select count(*) from stock_inwards where status = 'PENDING'")).scalar_one()
    return {"products": products, "prices": prices, "change_requests": changes, "stock_inwards": inwards, "total": len(products) + len(prices) + len(changes) + inwards}
