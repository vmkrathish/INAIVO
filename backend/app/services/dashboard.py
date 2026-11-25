from sqlalchemy import bindparam, text
from sqlalchemy.orm import Session

from app.security.principal import Principal

LOW_STOCK_DEFAULT_CASES = 2

_ACTIONS = {
    "product.created": "added a product", "product.updated": "edited a product", "product.change_requested": "submitted a product change for approval",
    "product.approved": "approved a product", "product.rejected": "rejected a product", "product.change_approved": "approved a product change",
    "product.change_rejected": "rejected a product change", "product.packaging_changed": "changed a product's packaging", "price.proposed": "proposed a price",
    "price.approved": "approved a price", "price.rejected": "rejected a price", "user.created": "created a user", "user.updated": "updated a user",
    "user.password_reset": "reset a user's password", "auth.password_changed": "changed their password", "agency.profile_saved": "updated the agency profile",
    "agency.logo_set": "changed the agency logo", "file.uploaded": "uploaded a file", "category.created": "added a category", "brand.created": "added a brand",
    "manufacturer.created": "added a manufacturer", "category.updated": "edited a category", "brand.updated": "edited a brand", "manufacturer.updated": "edited a manufacturer",
}


def mixed_pack_split(rows) -> tuple[int, int]:
    """(whole cases, loose pieces) over (pieces on hand, pieces per case) pairs. Each product is split by its OWN pack size, never one common size, and the results are
    added up: a mixed-pack total. A product with no usable case size has no cases: all of its pieces count as loose, so cases x pack size + loose always rebuilds the pieces."""
    cases = loose = 0
    for pieces, ppc in rows:
        pieces = max(int(pieces), 0)
        if ppc and ppc > 0:
            cases += pieces // ppc
            loose += pieces % ppc
        else:
            loose += pieces
    return cases, loose


def build(db: Session, principal: Principal) -> dict:
    scalar = lambda sql, **p: db.execute(text(sql), p).scalar_one()  # noqa: E731
    out: dict = {}
    out["products"] = {r[0]: r[1] for r in db.execute(text("select status::text, count(*) from products group by 1"))}
    out["products"] = {"total": sum(out["products"].values()), **{k: out["products"].get(k.upper(), 0) for k in ("approved", "pending", "inactive", "rejected")}}
    roles = {r[0]: r[1] for r in db.execute(text("select role::text, count(*) from users where status = 'ACTIVE' group by 1"))}
    out["people"] = {"customers": scalar("select count(*) from customers where status = 'ACTIVE'"), "office_staff": roles.get("OFFICE_STAFF", 0), "salesmen": roles.get("SALESMAN", 0), "admins": roles.get("ADMIN", 0)}

    raw = db.execute(text("select value from (select setting_value #>> '{}' as value from app_settings where setting_key = 'inventory.low_stock_cases') s")).scalar()
    threshold = int(raw) if raw and raw.isdigit() and int(raw) > 0 else LOW_STOCK_DEFAULT_CASES
    godown = db.execute(text(
        "select p.id, p.product_code, p.name, p.status::text as status, coalesce(c.name, 'Uncategorised') as category, coalesce(sum(b.quantity_pieces) filter (where l.location_type = 'GODOWN'), 0)::bigint as pieces, "
        "(select o.piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active) as ppc "
        "from products p left join categories c on c.id = p.category_id left join stock_balances b on b.product_id = p.id left join stock_locations l on l.id = b.stock_location_id "
        "where p.status = 'APPROVED' group by p.id, c.name order by pieces")).mappings().all()
    low = [{"product_id": r["id"], "product_code": r["product_code"], "name": r["name"], "pieces": r["pieces"], "cases": r["pieces"] // r["ppc"] if r["ppc"] else None}
           for r in godown if r["ppc"] and r["pieces"] < threshold * r["ppc"]]
    by_cat: dict[str, int] = {}
    for r in godown:
        by_cat[r["category"]] = by_cat.get(r["category"], 0) + r["pieces"]
    cases, loose = mixed_pack_split([(r["pieces"], r["ppc"]) for r in godown])
    out["stock"] = {"godown_pieces": sum(r["pieces"] for r in godown), "godown_cases": cases, "godown_loose_pieces": loose,
                    "low_stock_threshold_cases": threshold, "low_stock": low[:8], "low_stock_count": len(low),
                    "by_category": [{"name": k, "pieces": v} for k, v in sorted(by_cat.items(), key=lambda kv: -kv[1])][:8]}

    pend = {"products": scalar("select count(*) from products where status = 'PENDING'"), "prices": scalar("select count(*) from product_prices where approval_status = 'PENDING'"),
            "change_requests": scalar("select count(*) from product_change_requests where status = 'PENDING'"), "stock_inwards": scalar("select count(*) from stock_inwards where status = 'PENDING'")}
    out["approvals"] = {**pend, "total": sum(pend.values())}

    orders, payments = scalar("select count(*) from orders where status <> 'CANCELLED'"), scalar("select count(*) from payments where status = 'CONFIRMED'")
    out["sales"] = {"has_data": bool(orders or payments), "orders": orders,
                    "invoiced_total": str(scalar("select coalesce(sum(v.grand_total), 0) from invoices i join invoice_versions v on v.id = i.current_version_id where i.status <> 'CANCELLED'")),
                    "collected_total": str(scalar("select coalesce(sum(amount), 0) from payments where status = 'CONFIRMED'")), "payments": payments}
    out["best_sellers"] = [dict(r) for r in db.execute(text(
        "select p.id as product_id, p.product_code, p.name, sum(oi.quantity_pieces)::bigint as pieces from order_items oi join orders o on o.id = oi.order_id join products p on p.id = oi.product_id "
        "where o.status <> 'CANCELLED' group by p.id order by pieces desc limit 5")).mappings()]
    out["recent_activity"] = None
    if principal.has("audit:read"):
        rows = db.execute(text("select a.created_at, coalesce(u.full_name, 'System') as actor, a.action, a.entity_type from audit_logs a left join users u on u.id = a.actor_user_id "
                               "where a.action in :acts order by a.created_at desc limit 12").bindparams(bindparam("acts", expanding=True)), {"acts": list(_ACTIONS)}).all()
        out["recent_activity"] = [{"at": r[0], "actor": r[1], "text": _ACTIONS.get(r[2], r[2])} for r in rows]
    return out
