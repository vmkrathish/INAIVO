from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, not_found
from app.security.principal import Principal

KINDS = {"categories": "category", "brands": "brand", "manufacturers": "manufacturer"}

_LIST = {
    "categories": "select c.id, c.name, c.active, c.description, null::uuid as manufacturer_id, null::text as manufacturer, (select count(*) from products p where p.category_id = c.id) as product_count from categories c order by c.name",
    "brands": "select b.id, b.name, b.active, null::text as description, b.manufacturer_id, m.name as manufacturer, (select count(*) from products p where p.brand_id = b.id) as product_count from brands b left join manufacturers m on m.id = b.manufacturer_id order by b.name",
    "manufacturers": "select m.id, m.name, m.active, null::text as description, null::uuid as manufacturer_id, null::text as manufacturer, (select count(*) from products p where p.manufacturer_id = m.id) as product_count from manufacturers m order by m.name",
}


def list_masters(db: Session, kind: str) -> list[dict]:
    return [dict(r) for r in db.execute(text(_LIST[kind])).mappings().all()]


def _one(db: Session, kind: str, id_: UUID) -> dict:
    row = next((r for r in list_masters(db, kind) if r["id"] == id_), None)
    if row is None:
        raise not_found(KINDS[kind].capitalize())
    return row


def _dup(kind: str) -> Exception:
    return conflict("NAME_EXISTS", f"A {KINDS[kind]} with that name already exists")


def create_master(db: Session, principal: Principal, kind: str, req) -> dict:
    if req.manufacturer_id and kind == "brands" and db.execute(text("select 1 from manufacturers where id = :i"), {"i": req.manufacturer_id}).first() is None:
        raise bad_request("REFERENCE_NOT_FOUND", "That manufacturer does not exist")
    try:
        if kind == "categories":
            if db.execute(text("select 1 from categories where lower(name) = lower(:n) and parent_id is null"), {"n": req.name}).first():
                raise _dup(kind)
            new = db.execute(text("insert into categories (name, description, active) values (:n, :d, :a) returning id"), {"n": req.name, "d": req.description, "a": req.active}).scalar_one()
        elif kind == "brands":
            if db.execute(text("select 1 from brands where lower(name) = lower(:n) and manufacturer_id is not distinct from :m"), {"n": req.name, "m": req.manufacturer_id}).first():
                raise _dup(kind)
            new = db.execute(text("insert into brands (name, manufacturer_id, active) values (:n, :m, :a) returning id"), {"n": req.name, "m": req.manufacturer_id, "a": req.active}).scalar_one()
        else:
            new = db.execute(text("insert into manufacturers (name, active) values (:n, :a) returning id"), {"n": req.name, "a": req.active}).scalar_one()
        db.flush()
    except IntegrityError:
        db.rollback()
        raise _dup(kind) from None
    audit(db, actor_id=principal.user_id, action=f"{KINDS[kind]}.created", entity_type=KINDS[kind], entity_id=new)
    db.commit()
    return _one(db, kind, new)


def update_master(db: Session, principal: Principal, kind: str, id_: UUID, req) -> dict:
    _one(db, kind, id_)
    try:
        if kind == "categories":
            db.execute(text("update categories set name = :n, description = :d, active = :a where id = :i"), {"n": req.name, "d": req.description, "a": req.active, "i": id_})
        elif kind == "brands":
            db.execute(text("update brands set name = :n, manufacturer_id = :m, active = :a where id = :i"), {"n": req.name, "m": req.manufacturer_id, "a": req.active, "i": id_})
        else:
            db.execute(text("update manufacturers set name = :n, active = :a where id = :i"), {"n": req.name, "a": req.active, "i": id_})
        db.flush()
    except IntegrityError:
        db.rollback()
        raise _dup(kind) from None
    audit(db, actor_id=principal.user_id, action=f"{KINDS[kind]}.updated", entity_type=KINDS[kind], entity_id=id_)
    db.commit()
    return _one(db, kind, id_)


def routes(db: Session) -> list[dict]:
    return [{"id": r[0], "name": r[1], "detail": r[2]} for r in db.execute(text("select id, route_name, description from routes where active order by route_name"))]


def vehicles(db: Session) -> list[dict]:
    return [{"id": r[0], "name": r[1], "detail": r[2]} for r in db.execute(text("select id, registration_number, vehicle_name from vehicles where active order by registration_number"))]
