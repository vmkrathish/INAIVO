from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.security.principal import Principal

KINDS = {"categories": "category", "brands": "brand", "manufacturers": "manufacturer"}

_LIST = {
    "categories": "select c.id, c.name, c.active, c.description, null::uuid as manufacturer_id, null::text as manufacturer, null::uuid as category_id, null::text as category, (select count(*) from products p where p.category_id = c.id) as product_count from categories c order by c.name",
    "brands": "select b.id, b.name, b.active, null::text as description, b.manufacturer_id, m.name as manufacturer, b.category_id, c.name as category, (select count(*) from products p where p.brand_id = b.id) as product_count from brands b left join manufacturers m on m.id = b.manufacturer_id left join categories c on c.id = b.category_id order by b.name",
    "manufacturers": "select m.id, m.name, m.active, null::text as description, null::uuid as manufacturer_id, null::text as manufacturer, null::uuid as category_id, null::text as category, (select count(*) from products p where p.manufacturer_id = m.id) as product_count from manufacturers m order by m.name",
}


def list_masters(db: Session, kind: str) -> list[dict]:
    return [dict(r) for r in db.execute(text(_LIST[kind])).mappings().all()]


def _one(db: Session, kind: str, id_: UUID) -> dict:
    row = next((r for r in list_masters(db, kind) if r["id"] == id_), None)
    if row is None:
        raise not_found(KINDS[kind].capitalize())
    return row


def _inactive_target(db: Session, table: str, id_, label: str) -> None:
    """A brand cannot be pointed at an inactive category or manufacturer: products take both from the brand, so that would let new products inherit an inactive record."""
    row = db.execute(text(f"select name, active from {table} where id = :i"), {"i": id_}).first()
    if row is not None and not row[1]:
        raise bad_request(f"{label.upper()}_INACTIVE", f"The {label} '{row[0]}' is inactive. Choose an active {label}, or activate it first.")


def _refusal(e: DBAPIError, kind: str, activating: bool | None) -> Exception | None:
    """The 0042 trigger (migration master_availability_guard) is the database backstop for the administrator-only availability rule. It refuses with SQLSTATE 42501 and a message that starts
    "only an administrator". That, and only that, becomes a 403; PostgreSQL's own "permission denied for ..." (a real configuration fault) and every other error keep their normal handling."""
    orig = getattr(e, "orig", None)
    state = getattr(orig, "sqlstate", None) or getattr(getattr(orig, "diag", None), "sqlstate", None)
    msg = getattr(getattr(orig, "diag", None), "message_primary", None) or (str(orig).splitlines()[0] if orig is not None else "")
    if state == "42501" and msg.startswith("only an administrator"):
        what = "create an inactive" if activating is None else ("activate" if activating else "deactivate")
        return forbidden(f"Only an administrator can {what} a {KINDS[kind]}")
    return None


def _dup(kind: str) -> Exception:
    return conflict("NAME_EXISTS", f"A {KINDS[kind]} with that name already exists")


def create_master(db: Session, principal: Principal, kind: str, req) -> dict:
    if not req.active and not principal.has("master:deactivate"):
        raise forbidden(f"Only an administrator can create a {KINDS[kind]} as inactive")
    if req.manufacturer_id and kind == "brands" and db.execute(text("select 1 from manufacturers where id = :i"), {"i": req.manufacturer_id}).first() is None:
        raise bad_request("REFERENCE_NOT_FOUND", "That manufacturer does not exist")
    if req.category_id and kind == "brands" and db.execute(text("select 1 from categories where id = :i"), {"i": req.category_id}).first() is None:
        raise bad_request("REFERENCE_NOT_FOUND", "That category does not exist")
    if kind == "brands":
        if req.manufacturer_id:
            _inactive_target(db, "manufacturers", req.manufacturer_id, "manufacturer")
        if req.category_id:
            _inactive_target(db, "categories", req.category_id, "category")
    try:
        if kind == "categories":
            if db.execute(text("select 1 from categories where lower(name) = lower(:n) and parent_id is null"), {"n": req.name}).first():
                raise _dup(kind)
            new = db.execute(text("insert into categories (name, description, active) values (:n, :d, :a) returning id"), {"n": req.name, "d": req.description, "a": req.active}).scalar_one()
        elif kind == "brands":
            if db.execute(text("select 1 from brands where lower(name) = lower(:n) and manufacturer_id is not distinct from :m"), {"n": req.name, "m": req.manufacturer_id}).first():
                raise _dup(kind)
            new = db.execute(text("insert into brands (name, manufacturer_id, category_id, active) values (:n, :m, :c, :a) returning id"), {"n": req.name, "m": req.manufacturer_id, "c": req.category_id, "a": req.active}).scalar_one()
        else:
            new = db.execute(text("insert into manufacturers (name, active) values (:n, :a) returning id"), {"n": req.name, "a": req.active}).scalar_one()
        db.flush()
    except IntegrityError:
        db.rollback()
        raise _dup(kind) from None
    except DBAPIError as e:
        db.rollback()
        refused = _refusal(e, kind, None)
        if refused is None:
            raise
        raise refused from None
    audit(db, actor_id=principal.user_id, action=f"{KINDS[kind]}.created", entity_type=KINDS[kind], entity_id=new)
    db.commit()
    return _one(db, kind, new)


def update_master(db: Session, principal: Principal, kind: str, id_: UUID, req) -> dict:
    before = _one(db, kind, id_)
    if bool(before["active"]) != bool(req.active) and not principal.has("master:deactivate"):
        raise forbidden(f"Only an administrator can {'activate' if req.active else 'deactivate'} a {KINDS[kind]}")
    if kind == "brands":
        for table, value, label in (("manufacturers", req.manufacturer_id, "manufacturer"), ("categories", req.category_id, "category")):
            if value and db.execute(text(f"select 1 from {table} where id = :i"), {"i": value}).first() is None:
                raise bad_request("REFERENCE_NOT_FOUND", f"That {label} does not exist")
            if value and value != before["manufacturer_id" if label == "manufacturer" else "category_id"]:   # only a NEW mapping must be active; an existing one may stay
                _inactive_target(db, table, value, label)
    try:
        if kind == "categories":
            db.execute(text("update categories set name = :n, description = :d, active = :a where id = :i"), {"n": req.name, "d": req.description, "a": req.active, "i": id_})
        elif kind == "brands":
            db.execute(text("update brands set name = :n, manufacturer_id = coalesce(:m, manufacturer_id), category_id = coalesce(:c, category_id), active = :a where id = :i"), {"n": req.name, "m": req.manufacturer_id, "c": req.category_id, "a": req.active, "i": id_})
        else:
            db.execute(text("update manufacturers set name = :n, active = :a where id = :i"), {"n": req.name, "a": req.active, "i": id_})
        db.flush()
    except IntegrityError:
        db.rollback()
        raise _dup(kind) from None
    except DBAPIError as e:
        db.rollback()
        refused = _refusal(e, kind, bool(req.active))
        if refused is None:
            raise
        raise refused from None
    detail = None
    if kind == "brands" and ((req.manufacturer_id and before["manufacturer_id"] != req.manufacturer_id) or (req.category_id and before["category_id"] != req.category_id)):
        manufacturer_moved = bool(req.manufacturer_id and before["manufacturer_id"] != req.manufacturer_id)
        detail = {"mappingChanged": True, "defaultCategoryChanged": bool(req.category_id and before["category_id"] != req.category_id), "productsUpdated": before["product_count"] if manufacturer_moved else 0}   # only the manufacturer is carried to the brand's products; a new default category never moves an existing product
    if bool(before["active"]) != bool(req.active):   # the audit trail says plainly that availability changed, and what it was before
        detail = {**(detail or {}), "availability": "activated" if req.active else "deactivated", "name": before["name"]}
    audit(db, actor_id=principal.user_id, action=f"{KINDS[kind]}.updated", entity_type=KINDS[kind], entity_id=id_, detail=detail)
    db.commit()
    return _one(db, kind, id_)


def routes(db: Session) -> list[dict]:
    return [{"id": r[0], "name": r[1], "detail": r[2]} for r in db.execute(text("select id, route_name, description from routes where active order by route_name"))]


def vehicles(db: Session) -> list[dict]:
    return [{"id": r[0], "name": r[1], "detail": r[2]} for r in db.execute(text("select id, registration_number, vehicle_name from vehicles where active order by registration_number"))]
