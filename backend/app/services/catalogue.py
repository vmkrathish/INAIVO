from decimal import ROUND_HALF_UP, Decimal
from uuid import UUID

from sqlalchemy import or_, select, text
from sqlalchemy.orm import Session

from app.core.errors import not_found
from app.domain.packaging import line_amount_decimal
from app.models import Brands, Categories, Manufacturers, ProductPackagingOptions, Products
from app.security.principal import Principal

CENT = Decimal("0.01")


def q2(v: Decimal | None) -> Decimal | None:
    return None if v is None else v.quantize(CENT, rounding=ROUND_HALF_UP)


def _names(db: Session, model) -> dict:
    return {r.id: r.name for r in db.scalars(select(model))}


def _all_names(db: Session) -> tuple[dict, dict, dict]:
    """Brand, category and manufacturer names in one round trip."""
    out: tuple[dict, dict, dict] = ({}, {}, {})
    for r in db.execute(text("select 0 as k, id, name from brands union all select 1, id, name from categories union all select 2, id, name from manufacturers")):
        out[r.k][r.id] = r.name
    return out


def _ids_clause(ids: list[UUID]) -> dict:
    return {"ids": ids}


_SALESMAN_HIDDEN = ("piece_mrp", "case_mrp", "distributor_case_price", "price_effective_from", "hsn_code", "tax_rate", "pending_price",
                    "pending_change_requests", "rejection_reason")


def build_views(db: Session, products: list[Products], principal: Principal) -> list[dict]:
    """Assembles the catalogue shape for many products with a handful of queries (not one set per product)."""
    if not products:
        return []
    ids = [p.id for p in products]
    brands, cats, makers = _all_names(db)
    opts: dict[UUID, dict[str, int]] = {}
    for o in db.scalars(select(ProductPackagingOptions).where(ProductPackagingOptions.product_id.in_(ids), ProductPackagingOptions.active.is_(True))):
        opts.setdefault(o.product_id, {})[o.unit_code] = o.piece_quantity
    cur = {r.product_id: r for r in db.execute(text(
        "select distinct on (product_id) product_id, full_case_price, distributor_case_price, piece_mrp, pieces_per_case, effective_from from product_prices "
        "where product_id = any(:ids) and approval_status = 'APPROVED' and effective_from <= now() and (effective_to is null or effective_to > now()) "
        "order by product_id, effective_from desc"), {"ids": ids})}
    pending, change_counts = {}, {}
    if principal.has("product:write"):
        pending = {r.product_id: r for r in db.execute(text(
            "select distinct on (product_id) id, product_id, full_case_price, distributor_case_price, piece_mrp, pieces_per_case, created_at from product_prices "
            "where product_id = any(:ids) and approval_status = 'PENDING' order by product_id, created_at desc"), {"ids": ids})}
        change_counts = {r[0]: r[1] for r in db.execute(text("select product_id, count(*) from product_change_requests where status = 'PENDING' and product_id = any(:ids) group by 1"), {"ids": ids})}
    staff = principal.has("product:write")
    cost = principal.has("product:approve")  # the distributor purchase cost is administrator-only: office staff never receive it
    out = []
    for p in products:
        o = opts.get(p.id, {})
        ppc = o.get("CASE")
        c = cur.get(p.id)
        pend = pending.get(p.id)
        # Staff looking at a product that has no approved price yet (a freshly imported one) see its pending MRP figures; the retailer price stays empty.
        shown = c if c is not None else (pend if staff else None)
        out.append({
            "id": p.id, "product_code": p.product_code, "name": p.name, "description": p.description, "barcode": p.barcode, "status": p.status.value,
            "category_id": p.category_id, "category": cats.get(p.category_id), "brand_id": p.brand_id, "brand": brands.get(p.brand_id),
            "manufacturer_id": p.manufacturer_id, "manufacturer": makers.get(p.manufacturer_id), "image_file_id": p.image_file_id,
            "pieces_per_case": ppc,
            "piece_mrp": shown.piece_mrp if shown else None,
            "case_mrp": q2(shown.piece_mrp * (shown.pieces_per_case or ppc)) if shown and shown.piece_mrp is not None and (shown.pieces_per_case or ppc) else None,
            "retailer_case_price": c.full_case_price if c else None,
            "price_effective_from": c.effective_from if c else None,
            "hsn_code": p.hsn_code, "tax_rate": p.tax_rate,
            "packaging": {"pieces_per_case": ppc, "half_case_pieces": o.get("HALF_CASE"), "quarter_case_pieces": o.get("QUARTER_CASE")},
            "pending_price": {"id": pend.id, "piece_mrp": pend.piece_mrp, "retailer_case_price": pend.full_case_price, **({"distributor_case_price": pend.distributor_case_price} if cost else {}),
                              "created_at": pend.created_at,
                              "case_mrp": q2(pend.piece_mrp * (pend.pieces_per_case or ppc)) if pend.piece_mrp is not None and (pend.pieces_per_case or ppc) else None} if pend else None,
            "pending_change_requests": change_counts.get(p.id, 0),
            "rejection_reason": p.rejection_reason,
        })
        if cost:
            out[-1]["distributor_case_price"] = shown.distributor_case_price if shown else None
        if principal.role == "SALESMAN":   # read-only product master for a salesman: identity plus the APPROVED retailer selling price. No MRP, cost, pending price or tax information.
            for k in _SALESMAN_HIDDEN:
                out[-1].pop(k, None)
    return out


def list_products(db: Session, principal: Principal, *, status: str | None = None, search: str | None = None, category_id: UUID | None = None,
                  brand_id: UUID | None = None, limit: int = 200, offset: int = 0) -> list[dict]:
    """Everyone sees approved products. Staff may ask for other statuses (status=ALL for every one); row-level security hides the rest from everyone else."""
    q = select(Products)
    wanted = (status or "APPROVED").upper()
    if not principal.has("product:write"):
        wanted = "APPROVED"
    if wanted != "ALL":
        q = q.where(Products.status == wanted)
    if search and search.strip():
        like = "%" + search.strip().replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"
        q = q.where(or_(Products.name.ilike(like), Products.product_code.ilike(like), Products.barcode.ilike(like)))
    if category_id:
        q = q.where(Products.category_id == category_id)
    if brand_id:
        q = q.where(Products.brand_id == brand_id)
    products = list(db.scalars(q.order_by(Products.name, Products.product_code).limit(limit).offset(offset)))
    return build_views(db, products, principal)


def get_product(db: Session, principal: Principal, product_id: UUID) -> dict:
    p = db.get(Products, product_id)
    if p is None or (p.status.value != "APPROVED" and not principal.has("product:write")):
        raise not_found("Product")  # also what a pending, rejected or hidden product looks like to everyone else: nothing is revealed
    return build_views(db, [p], principal)[0]


def order_units(db: Session, product_id: UUID) -> list[dict]:
    """Internal: what every ordering unit costs, for authorised order processing. NOT part of the catalogue shape."""
    p = db.scalar(select(Products).where(Products.id == product_id, Products.status == "APPROVED"))
    if p is None:
        raise not_found("Product")
    opts = list(db.scalars(select(ProductPackagingOptions).where(ProductPackagingOptions.product_id == product_id, ProductPackagingOptions.active.is_(True))
                           .order_by(ProductPackagingOptions.piece_quantity.desc())))
    price = db.execute(text("select full_case_price from product_prices where product_id = :p and approval_status = 'APPROVED' and effective_from <= now() "
                            "and (effective_to is null or effective_to > now()) order by effective_from desc limit 1"), {"p": product_id}).scalar()
    case = next((o for o in opts if o.unit_code == "CASE"), None)
    return [{"id": o.id, "unit_code": o.unit_code, "display_name": o.display_name, "piece_quantity": o.piece_quantity,
             "amount": line_amount_decimal(price, case.piece_quantity, o.piece_quantity) if price is not None and case else None} for o in opts]


def price_history(db: Session, product_id: UUID, principal: Principal | None = None) -> list[dict]:
    cost = principal is not None and principal.has("product:approve")
    if db.get(Products, product_id) is None:
        raise not_found("Product")
    ppc = db.scalar(select(ProductPackagingOptions.piece_quantity).where(ProductPackagingOptions.product_id == product_id, ProductPackagingOptions.unit_code == "CASE",
                                                                         ProductPackagingOptions.active.is_(True)))
    rows = db.execute(text(
        "select p.id, p.piece_mrp, p.full_case_price, p.distributor_case_price, p.pieces_per_case, p.approval_status::text as approval_status, p.effective_from, p.effective_to, p.created_at, p.approved_at, p.rejection_reason, "
        "cu.full_name as created_by_name, au.full_name as approved_by_name from product_prices p left join users cu on cu.id = p.created_by left join users au on au.id = p.approved_by "
        "where p.product_id = :p order by p.created_at desc"), {"p": product_id}).mappings().all()
    return [{"id": r["id"], "piece_mrp": r["piece_mrp"], "retailer_case_price": r["full_case_price"], "distributor_case_price": r["distributor_case_price"] if cost else None, "pieces_per_case": r["pieces_per_case"],
             "case_mrp": q2(r["piece_mrp"] * (r["pieces_per_case"] or ppc)) if r["piece_mrp"] is not None and (r["pieces_per_case"] or ppc) else None,
             "approval_status": r["approval_status"], "effective_from": r["effective_from"], "effective_to": r["effective_to"], "created_by_name": r["created_by_name"],
             "approved_by_name": r["approved_by_name"], "created_at": r["created_at"], "approved_at": r["approved_at"], "rejection_reason": r["rejection_reason"]} for r in rows]
