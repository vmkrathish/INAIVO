from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.security.principal import Principal


def can_work_route(db: Session, principal: Principal, route_id: UUID) -> bool:
    """The one question every route-scoped operation asks. Staff may see every route. Every salesman may work every ACTIVE route (there is no per-salesman route),
    including routes created later."""
    if principal.is_staff:
        return True
    if principal.role != "SALESMAN":
        return False
    return db.execute(text("select 1 from routes where id = :r and active"), {"r": route_id}).first() is not None


_LIST_SQL = """
select r.id, r.route_name as name, r.route_code as code, r.description, r.active, r.vehicle_id, v.vehicle_name, r.responsible_user_id, ru.full_name as responsible_name,
       (select count(*) from route_stops s where s.route_id = r.id)::int as stop_count,
       (select count(*) from customer_route_assignments a where a.route_id = r.id and a.effective_from <= current_date and (a.effective_to is null or a.effective_to >= current_date))::int as customer_count
from routes r left join vehicles v on v.id = r.vehicle_id left join users ru on ru.id = r.responsible_user_id
"""


def list_routes(db: Session, principal: Principal) -> list[dict]:
    """Staff see every route (with its active flag); a salesman sees every ACTIVE route."""
    where = "" if principal.is_staff else " where r.active"
    rows = [dict(r) for r in db.execute(text(_LIST_SQL + where + " order by r.route_name")).mappings()]
    if not principal.is_staff:   # a salesman sees every active route, its vehicle and its customer count, but not who is responsible
        for r in rows:
            r["responsible_user_id"], r["responsible_name"] = None, None
    return rows


def _check_people(db: Session, vehicle_id: UUID | None, responsible: UUID | None) -> None:
    if vehicle_id is not None and db.execute(text("select 1 from vehicles where id = :v and active"), {"v": vehicle_id}).first() is None:
        raise bad_request("VEHICLE_NOT_FOUND", "That vehicle does not exist or is inactive")
    if responsible is not None and db.execute(text("select 1 from users where id = :u and role in ('SALESMAN', 'OFFICE_STAFF') and status = 'ACTIVE'"), {"u": responsible}).first() is None:
        raise bad_request("RESPONSIBLE_NOT_FOUND", "Choose an active salesman or office staff member")


def get_route(db: Session, principal: Principal, route_id: UUID) -> dict:
    row = db.execute(text(_LIST_SQL + " where r.id = :r"), {"r": route_id}).mappings().first()
    if row is None:
        raise not_found("Route")
    if not can_work_route(db, principal, route_id):
        raise forbidden("This route is not active")
    out = dict(row)
    out["stops"] = [dict(s) for s in db.execute(text("""select s.id, s.sequence, s.stop_name as name, s.area, s.notes, s.customer_id, c.shop_name as customer_name,
                                                               nullif(concat_ws(', ', c.address, c.city), '') as address
                                                        from route_stops s left join customers c on c.id = s.customer_id where s.route_id = :r order by s.sequence"""), {"r": route_id}).mappings()]
    if not principal.is_staff:
        out.update({"responsible_user_id": None, "responsible_name": None})
    return out


def create_route(db: Session, principal: Principal, req) -> dict:
    _check_people(db, req.vehicle_id, req.responsible_user_id)
    if db.execute(text("select 1 from routes where lower(route_name) = lower(:n) or route_code = :c"), {"n": req.name, "c": req.code}).first():
        raise conflict("ROUTE_EXISTS", "A route with this name or code already exists")
    try:
        rid = db.execute(text("""insert into routes (route_name, route_code, description, vehicle_id, responsible_user_id) values (:n, :c, :d, :v, :u) returning id"""),
                         {"n": req.name, "c": req.code, "d": (req.description or "").strip() or None, "v": req.vehicle_id, "u": req.responsible_user_id}).scalar_one()
        audit(db, actor_id=principal.user_id, action="route.created", entity_type="route", entity_id=rid, detail={"code": req.code})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("ROUTE_EXISTS", "A route with this name or code already exists") from e
    return get_route(db, principal, rid)


def update_route(db: Session, principal: Principal, route_id: UUID, req) -> dict:
    cur = db.execute(text("select route_name, route_code, description, vehicle_id, responsible_user_id, active from routes where id = :r for update"), {"r": route_id}).first()
    if cur is None:
        raise not_found("Route")
    f = req.model_fields_set
    name = " ".join(req.name.split()) if "name" in f and req.name else cur[0]
    code = req.code if "code" in f and req.code else cur[1]
    desc = ((req.description or "").strip() or None) if "description" in f else cur[2]
    vehicle = req.vehicle_id if "vehicle_id" in f else cur[3]
    resp = req.responsible_user_id if "responsible_user_id" in f else cur[4]
    active = req.active if "active" in f and req.active is not None else cur[5]
    _check_people(db, vehicle if vehicle != cur[3] else None, resp if resp != cur[4] else None)
    if db.execute(text("select 1 from routes where id <> :r and (lower(route_name) = lower(:n) or route_code = :c)"), {"r": route_id, "n": name, "c": code}).first():
        raise conflict("ROUTE_EXISTS", "Another route already uses this name or code")
    try:
        db.execute(text("update routes set route_name = :n, route_code = :c, description = :d, vehicle_id = :v, responsible_user_id = :u, active = :a where id = :r"),
                   {"n": name, "c": code, "d": desc, "v": vehicle, "u": resp, "a": active, "r": route_id})
        audit(db, actor_id=principal.user_id, action="route.updated", entity_type="route", entity_id=route_id, detail={"fields": sorted(f)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("ROUTE_EXISTS", "Another route already uses this name or code") from e
    return get_route(db, principal, route_id)


def set_stops(db: Session, principal: Principal, route_id: UUID, req) -> dict:
    if db.execute(text("select 1 from routes where id = :r for update"), {"r": route_id}).first() is None:
        raise not_found("Route")
    keep = [s.id for s in req.stops if s.id]
    have = {r[0] for r in db.execute(text("select id from route_stops where route_id = :r"), {"r": route_id}).all()}
    if any(i not in have for i in keep) or len(set(keep)) != len(keep):
        raise bad_request("STOP_NOT_FOUND", "One of the stops does not belong to this route")
    for s in req.stops:
        if s.customer_id and db.execute(text("select 1 from customers where id = :c"), {"c": s.customer_id}).first() is None:
            raise bad_request("CUSTOMER_NOT_FOUND", "One of the shops does not exist")
    try:
        if have - set(keep):
            db.execute(text("delete from route_stops where route_id = :r and id <> all(cast(:k as uuid[]))"), {"r": route_id, "k": keep})
        for pos, s in enumerate(req.stops, start=1):   # the unique (route, sequence) constraint is deferred, so the whole list can be renumbered in one go
            params = {"r": route_id, "n": " ".join(s.name.split()), "a": (s.area or "").strip() or None, "no": (s.notes or "").strip() or None, "c": s.customer_id, "q": pos}
            if s.id:
                db.execute(text("update route_stops set stop_name = :n, area = :a, notes = :no, customer_id = :c, sequence = :q where id = :i and route_id = :r"), {**params, "i": s.id})
            else:
                db.execute(text("insert into route_stops (route_id, sequence, stop_name, area, notes, customer_id) values (:r, :q, :n, :a, :no, :c)"), params)
        audit(db, actor_id=principal.user_id, action="route.stops_saved", entity_type="route", entity_id=route_id, detail={"stops": len(req.stops)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("STOP_CONFLICT", "The stops could not be saved; reload and try again") from e
    return get_route(db, principal, route_id)


def route_customers(db: Session, principal: Principal, route_id: UUID) -> list[dict]:
    if db.execute(text("select 1 from routes where id = :r"), {"r": route_id}).first() is None:
        raise not_found("Route")
    if not can_work_route(db, principal, route_id):
        raise forbidden("This route is not active")
    rows = db.execute(text("""
        select c.id, c.shop_name, c.owner_name, c.address, c.city, c.postal_code, c.phone, c.latitude, c.longitude
        from customers c join customer_route_assignments a on a.customer_id = c.id
        where a.route_id = :r and a.effective_from <= current_date and (a.effective_to is null or a.effective_to >= current_date) and c.status = 'ACTIVE'
        order by c.shop_name"""), {"r": route_id}).mappings()
    return [{**r, "latitude": float(r["latitude"]) if r["latitude"] is not None else None, "longitude": float(r["longitude"]) if r["longitude"] is not None else None} for r in rows]
