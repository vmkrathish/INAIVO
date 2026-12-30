from sqlalchemy import bindparam, text
from sqlalchemy.orm import Session

from app.core import quantity as qty
from app.security.principal import Principal
from app.core.low_stock import low_stock_default_cases

_ACTIONS = {
    "product.created": "added a product", "product.updated": "edited a product", "product.change_requested": "submitted a product change for approval",
    "product.approved": "approved a product", "product.rejected": "rejected a product", "product.change_approved": "approved a product change",
    "product.change_rejected": "rejected a product change", "product.packaging_changed": "changed a product's packaging", "price.proposed": "proposed a price",
    "price.approved": "approved a price", "price.rejected": "rejected a price", "user.created": "created a user", "user.updated": "updated a user",
    "user.password_reset": "reset a user's password", "auth.password_changed": "changed their password", "agency.profile_saved": "updated the agency profile",
    "agency.logo_set": "changed the agency logo", "file.uploaded": "uploaded a file", "category.created": "added a category", "brand.created": "added a brand",
    "manufacturer.created": "added a manufacturer", "category.updated": "edited a category", "brand.updated": "edited a brand", "manufacturer.updated": "edited a manufacturer",
}


mixed_pack_split = qty.mixed_pack_split   # one shared calculation (app.core.quantity); kept under this name for callers and tests


def build(db: Session, principal: Principal, route_id=None) -> dict:
    """route_id (optional) narrows the customer and sales figures to the shops on that route today; stock and approvals stay company-wide."""
    scalar = lambda sql, **p: db.execute(text(sql), p).scalar_one()  # noqa: E731
    out: dict = {}
    on_route = ("(select a.customer_id from customer_route_assignments a where a.route_id = :rid and current_date >= a.effective_from and (a.effective_to is null or current_date <= a.effective_to))"
                if route_id else None)
    f = lambda col, pre="where": f" {pre} {col} in {on_route}" if on_route else ""   # noqa: E731
    rp = {"rid": route_id} if route_id else {}
    if route_id:
        name = db.execute(text("select route_name from routes where id = :r"), {"r": route_id}).scalar()
        out["route"] = {"id": route_id, "name": name}
    out["products"] = {r[0]: r[1] for r in db.execute(text("select status::text, count(*) from products group by 1"))}
    out["products"] = {"total": sum(out["products"].values()), **{k: out["products"].get(k.upper(), 0) for k in ("approved", "pending", "inactive", "rejected")}}
    roles = {r[0]: r[1] for r in db.execute(text("select role::text, count(*) from users where status = 'ACTIVE' group by 1"))}
    out["people"] = {"customers": scalar("select count(*) from customers where status = 'ACTIVE'" + f("id", "and"), **rp), "office_staff": roles.get("OFFICE_STAFF", 0), "salesmen": roles.get("SALESMAN", 0), "admins": roles.get("ADMIN", 0)}

    threshold = low_stock_default_cases(db)   # the global default, in cases; a product's own level (products.low_stock_pieces) overrides it for that product only
    godown = db.execute(text(
        "select p.id, p.product_code, p.name, p.status::text as status, p.low_stock_pieces as own_low, coalesce(c.name, 'Uncategorised') as category, coalesce(sum(b.quantity_pieces) filter (where l.location_type = 'GODOWN'), 0)::bigint as pieces, "
        "(select o.piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active) as ppc "
        "from products p left join categories c on c.id = p.category_id left join stock_balances b on b.product_id = p.id left join stock_locations l on l.id = b.stock_location_id "
        "where p.status = 'APPROVED' group by p.id, c.name order by pieces")).mappings().all()
    def _low_at(r):   # the effective level in PIECES: the product's own level, else the default (cases) x its case size; a product with neither has no level
        return r["own_low"] if r["own_low"] is not None else (threshold * r["ppc"] if r["ppc"] else None)
    low = [{"product_id": r["id"], "product_code": r["product_code"], "name": r["name"], "pieces": r["pieces"], "cases": r["pieces"] // r["ppc"] if r["ppc"] else None, "case_pieces": r["ppc"]}
           for r in godown if _low_at(r) is not None and r["pieces"] <= _low_at(r)]
    by_cat: dict[str, int] = {}
    packs: dict[str, list] = {}
    for r in godown:
        by_cat[r["category"]] = by_cat.get(r["category"], 0) + r["pieces"]
        packs.setdefault(r["category"], []).append((r["pieces"], r["ppc"]))
    cases, loose = mixed_pack_split([(r["pieces"], r["ppc"]) for r in godown])
    out["stock"] = {"godown_pieces": sum(r["pieces"] for r in godown), "godown_cases": cases, "godown_loose_pieces": loose,
                    "low_stock_threshold_cases": threshold, "low_stock": low[:8], "low_stock_count": len(low),
                    "by_category": [{"name": k, "pieces": v, **dict(zip(("cases", "loose_pieces"), mixed_pack_split(packs[k])))} for k, v in sorted(by_cat.items(), key=lambda kv: -kv[1])][:8]}

    pend = {"products": scalar("select count(*) from products where status = 'PENDING'"), "prices": scalar("select count(*) from product_prices where approval_status = 'PENDING'"),
            "change_requests": scalar("select count(*) from product_change_requests where status = 'PENDING'"), "stock_inwards": scalar("select count(*) from stock_inwards where status = 'PENDING'")}
    out["approvals"] = {**pend, "total": sum(pend.values())}

    orders, payments = scalar("select count(*) from orders where status <> 'CANCELLED'" + f("customer_id", "and"), **rp), scalar("select count(*) from v_confirmed_payments" + f("customer_id"), **rp)
    invoices = scalar("select count(*) from invoices where status <> 'CANCELLED'" + f("customer_id", "and"), **rp)   # an invoice (even a draft) is a recorded sale figure: the card must not say "nothing recorded"
    out["sales"] = {"has_data": bool(orders or payments or invoices), "orders": orders,
                    "invoiced_total": str(scalar("select coalesce(sum(v.grand_total), 0) from invoices i join invoice_versions v on v.id = i.current_version_id where i.status not in ('DRAFT', 'CANCELLED')" + f("i.customer_id", "and"), **rp)),
                    "draft_total": str(scalar("select coalesce(sum(v.grand_total), 0) from invoices i join invoice_versions v on v.id = i.current_version_id where i.status = 'DRAFT'" + f("i.customer_id", "and"), **rp)),
                    "draft_count": scalar("select count(*) from invoices where status = 'DRAFT'" + f("customer_id", "and"), **rp),
                    "collected_total": str(scalar("select coalesce(sum(amount), 0) from v_confirmed_payments" + f("customer_id"), **rp)), "payments": payments}
    tz = db.execute(text("select coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata')")).scalar()
    day = "(now() at time zone :tz)::date"
    tp = {**rp, "tz": tz}
    out["sales"]["today"] = {
        "invoiced_total": str(scalar(f"select coalesce(sum(v.grand_total), 0) from invoices i join invoice_versions v on v.id = i.current_version_id where i.status not in ('DRAFT', 'CANCELLED') and i.invoice_date = {day}" + f("i.customer_id", "and"), **tp)),
        "invoices": scalar(f"select count(*) from invoices where status not in ('DRAFT', 'CANCELLED') and invoice_date = {day}" + f("customer_id", "and"), **tp),
        "collected_total": str(scalar(f"select coalesce(sum(amount), 0) from v_confirmed_payments where (received_at at time zone :tz)::date = {day}" + f("customer_id", "and"), **tp)),
        "payments": scalar(f"select count(*) from v_confirmed_payments where (received_at at time zone :tz)::date = {day}" + f("customer_id", "and"), **tp),
        "orders": scalar(f"select count(*) from orders where status not in ('CANCELLED', 'REJECTED') and (order_date at time zone :tz)::date = {day}" + f("customer_id", "and"), **tp),
    }
    # an order is open until it has reached the shop: waiting for approval, or approved and not fully delivered. Each order is counted once.
    open_row = db.execute(text(
        "select count(*) filter (where o.status = 'SUBMITTED') as waiting, count(*) filter (where o.status <> 'SUBMITTED' and (o.status <> 'DELIVERED' "
        "or exists (select 1 from deliveries d where d.order_id = o.id and d.status not in ('DELIVERED', 'CANCELLED')))) as undelivered "
        "from orders o where o.status not in ('CANCELLED', 'REJECTED')" + f("o.customer_id", "and")), rp).mappings().one()
    out["sales"]["open_orders"] = {"total": open_row["waiting"] + open_row["undelivered"], "waiting_approval": open_row["waiting"], "not_delivered": open_row["undelivered"]}
    out["best_sellers"] = [dict(r) for r in db.execute(text(
        "select p.id as product_id, p.product_code, p.name, sum(oi.quantity_pieces)::bigint as pieces, "
        "(select cs.piece_quantity from product_packaging_options cs where cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active) as case_pieces from order_items oi join orders o on o.id = oi.order_id join products p on p.id = oi.product_id "
        "where o.status <> 'CANCELLED'" + f("o.customer_id", "and") + " group by p.id order by pieces desc limit 5"), rp).mappings()]
    out["recent_activity"] = None
    if principal.has("audit:read"):
        rows = db.execute(text("select a.created_at, coalesce(u.full_name, 'System') as actor, a.action, a.entity_type from audit_logs a left join users u on u.id = a.actor_user_id "
                               "where a.action in :acts order by a.created_at desc limit 12").bindparams(bindparam("acts", expanding=True)), {"acts": list(_ACTIONS)}).all()
        out["recent_activity"] = [{"at": r[0], "actor": r[1], "text": _ACTIONS.get(r[2], r[2])} for r in rows]
    return out
