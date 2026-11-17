from sqlalchemy import text
from sqlalchemy.orm import Session

from app.services.catalogue import q2


def pending(db: Session, cost_visible: bool = False) -> dict:
    products = [dict(r, kind="NEW_PRODUCT") for r in db.execute(text(
        "select p.id, p.product_code, p.name, u.full_name as created_by_name, p.created_at from products p left join users u on u.id = p.created_by "
        "where p.status = 'PENDING' order by p.created_at")).mappings()]
    prices = []
    for r in db.execute(text(
            "select pp.id, pp.product_id, p.product_code, p.name as product_name, pp.piece_mrp, pp.full_case_price, pp.distributor_case_price, pp.pieces_per_case, pp.created_at, u.full_name as created_by_name, "
            "(select cur.full_case_price from product_prices cur where cur.product_id = pp.product_id and cur.approval_status = 'APPROVED' and cur.effective_from <= now() "
            " and (cur.effective_to is null or cur.effective_to > now()) order by cur.effective_from desc limit 1) as current_price, "
            "(select o.piece_quantity from product_packaging_options o where o.product_id = pp.product_id and o.unit_code = 'CASE' and o.active) as ppc "
            "from product_prices pp join products p on p.id = pp.product_id left join users u on u.id = pp.created_by where pp.approval_status = 'PENDING' order by pp.created_at")).mappings():
        n = r["pieces_per_case"] or r["ppc"]
        prices.append({"id": r["id"], "product_id": r["product_id"], "product_code": r["product_code"], "product_name": r["product_name"], "piece_mrp": r["piece_mrp"],
                       "case_mrp": q2(r["piece_mrp"] * n) if r["piece_mrp"] is not None and n else None, "retailer_case_price": r["full_case_price"], "distributor_case_price": r["distributor_case_price"] if cost_visible else None,
                       "current_retailer_case_price": r["current_price"], "created_by_name": r["created_by_name"], "created_at": r["created_at"]})
    changes = [dict(r) for r in db.execute(text(
        "select c.id, c.product_id, p.product_code, p.name as product_name, c.request_type::text as request_type, c.proposed_data, u.full_name as requested_by_name, c.created_at "
        "from product_change_requests c left join products p on p.id = c.product_id left join users u on u.id = c.requested_by where c.status = 'PENDING' order by c.created_at")).mappings()]
    inwards = db.execute(text("select count(*) from stock_inwards where status = 'PENDING'")).scalar_one()
    return {"products": products, "prices": prices, "change_requests": changes, "stock_inwards": inwards, "total": len(products) + len(prices) + len(changes) + inwards}
