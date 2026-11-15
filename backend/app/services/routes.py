from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.errors import forbidden, not_found
from app.security.principal import Principal


def can_work_route(db: Session, principal: Principal, route_id: UUID) -> bool:
    """The one question every route-scoped operation asks. Staff may see every route. A salesman may work a route only if the database says so:
    his current assignment is that route (SPECIFIC) or ALL, and for ALL the route must be active. Routes created later are covered automatically."""
    if principal.is_staff:
        return True
    if principal.role != "SALESMAN":
        return False
    return bool(db.execute(text("select app_salesman_has_route(:r)"), {"r": route_id}).scalar())


def list_routes(db: Session, principal: Principal) -> list[dict]:
    """Staff see every route (with its active flag); a salesman sees only the active routes he is assigned to, never the others."""
    if principal.is_staff:
        sql = "select id, route_name as name, description, active from routes order by route_name"
    else:
        sql = "select id, route_name as name, description, active from routes where active and app_salesman_has_route(id) order by route_name"
    return [dict(r) for r in db.execute(text(sql)).mappings()]


def route_customers(db: Session, principal: Principal, route_id: UUID) -> list[dict]:
    if db.execute(text("select 1 from routes where id = :r"), {"r": route_id}).first() is None:
        raise not_found("Route")
    if not can_work_route(db, principal, route_id):
        raise forbidden("You are not assigned to this route")
    rows = db.execute(text("""
        select c.id, c.shop_name, c.owner_name, c.address, c.city, c.postal_code, c.phone, c.latitude, c.longitude
        from customers c join customer_route_assignments a on a.customer_id = c.id
        where a.route_id = :r and a.effective_from <= current_date and (a.effective_to is null or a.effective_to >= current_date) and c.status = 'ACTIVE'
        order by c.shop_name"""), {"r": route_id}).mappings()
    return [{**r, "latitude": float(r["latitude"]) if r["latitude"] is not None else None, "longitude": float(r["longitude"]) if r["longitude"] is not None else None} for r in rows]
