"""Salesman requests that the office reviews: customer requests (NEW_CUSTOMER, LOCATION_UPDATE).

Stored as PENDING with who and when. The official customer record changes ONLY when an administrator or office user approves; a rejection leaves it exactly as it was.
Every step is kept in customer_request_events. (Bill requests were retired: a salesman records a direct route sale himself, see services/orders.create_sale. The bill_request*
tables stay in the database as dormant history.)
"""
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.schemas.users import CreateUserRequest, UpdateUserRequest
from app.security.principal import Principal
from app.services import users as usvc
from app.services.inventory import _next, translate


def _is_reviewer(p: Principal) -> bool:
    return p.has("request:review")


# =====================================================================================================================================================================
# customer requests
# =====================================================================================================================================================================

_CREQ_SQL = """
select r.id, r.request_number, r.request_type, r.status, r.requested_at, r.requested_by, ru.full_name as requested_by_name, r.customer_id, c.shop_name as customer_shop_name,
       r.shop_name, r.owner_name, r.phone, r.address, r.city, r.postal_code, r.gstin, r.route_id, rt.route_name, r.latitude, r.longitude, r.notes,
       r.reviewed_by, coalesce(vu.full_name, case when r.reviewed_by is not null then 'Office' end) as reviewed_by_name, r.reviewed_at, r.review_note
from customer_requests r join users ru on ru.id = r.requested_by left join users vu on vu.id = r.reviewed_by left join customers c on c.id = r.customer_id
left join routes rt on rt.id = r.route_id
"""


def _creq_events(db: Session, request_id: UUID) -> list[dict]:
    return [dict(r) for r in db.execute(text("""select e.id, e.event, e.note, e.created_at, coalesce(u.full_name, 'Office') as actor_name from customer_request_events e left join users u on u.id = e.actor_id
                                                 where e.request_id = :i order by e.created_at, e.id"""), {"i": request_id}).mappings()]


def get_customer_request(db: Session, principal: Principal, request_id: UUID) -> dict:
    row = db.execute(text(_CREQ_SQL + " where r.id = :i"), {"i": request_id}).mappings().first()
    if row is None or (not _is_reviewer(principal) and row["requested_by"] != principal.user_id):
        raise not_found("Request")
    out = dict(row)
    out["events"] = _creq_events(db, request_id)
    if out["request_type"] == "LOCATION_UPDATE" and _is_reviewer(principal):
        cur = db.execute(text("select latitude, longitude from customers where id = :c"), {"c": out["customer_id"]}).first()
        out["current_latitude"], out["current_longitude"] = (cur[0], cur[1]) if cur else (None, None)
    return out


def list_customer_requests(db: Session, principal: Principal, *, status: str | None, request_type: str | None, search: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if not _is_reviewer(principal):
        where.append("r.requested_by = :me")
        p["me"] = principal.user_id
    if status:
        where.append("r.status = :st")
        p["st"] = status
    if request_type:
        where.append("r.request_type = :rt")
        p["rt"] = request_type
    if search and search.strip():
        where.append("(r.request_number ilike :q or r.shop_name ilike :q or c.shop_name ilike :q or ru.full_name ilike :q or r.phone ilike :q)")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from customer_requests r join users ru on ru.id = r.requested_by left join customers c on c.id = r.customer_id" + w), p).scalar_one()
    items = [dict(r) for r in db.execute(text(_CREQ_SQL + w + " order by (r.status = 'PENDING') desc, r.requested_at desc limit :lim offset :off"), p).mappings()]
    pending = db.execute(text("select count(*) from customer_requests r where r.status = 'PENDING'" + ("" if _is_reviewer(principal) else " and r.requested_by = :me")),
                         {"me": principal.user_id}).scalar_one()
    return {"items": items, "total": total, "pending": int(pending)}


def create_customer_request(db: Session, principal: Principal, req) -> dict:
    if req.request_type == "NEW_CUSTOMER":
        dup = db.execute(text("select customer_duplicate_check(:p, :s, :n)"), {"p": req.phone, "s": req.shop_name, "n": req.postal_code}).scalar()
        if dup == "PHONE":
            raise conflict("DUPLICATE_CUSTOMER", "That phone number is already registered")
        if dup == "SHOP":
            raise conflict("DUPLICATE_CUSTOMER", "A customer with this shop name and PIN code already exists")
        key = f"N:{req.phone}"
    else:
        visible = db.execute(text("select 1 from customers where id = :c and app_salesman_has_customer(id)"), {"c": req.customer_id}).first()
        if visible is None:
            raise not_found("Customer")   # not on this salesman's route: indistinguishable from a customer that does not exist
        key = f"L:{req.customer_id}"
    if db.execute(text("select 1 from customer_requests where dedupe_key = :k and status = 'PENDING'"), {"k": key}).first():
        raise conflict("DUPLICATE_REQUEST", "A request for this is already waiting for review")
    try:
        rid = db.execute(text("""insert into customer_requests (request_number, request_type, requested_by, customer_id, shop_name, owner_name, phone, address, city, postal_code, gstin,
                                                               route_id, latitude, longitude, notes, dedupe_key)
                                 values (:n, :t, :u, :c, :s, :o, :p, :a, :ci, :pc, :g, :r, :la, :lo, :no, :k) returning id"""),
                         {"n": _next(db, "seq_customer_request", "CRQ"), "t": req.request_type, "u": principal.user_id, "c": req.customer_id, "s": req.shop_name, "o": req.owner_name,
                          "p": req.phone, "a": req.address, "ci": req.city, "pc": req.postal_code, "g": req.gstin, "r": req.route_id, "la": req.latitude, "lo": req.longitude,
                          "no": req.notes, "k": key}).scalar_one()
        db.execute(text("insert into customer_request_events (request_id, event, actor_id, note) values (:r, 'SUBMITTED', :u, :n)"), {"r": rid, "u": principal.user_id, "n": req.notes})
        audit(db, actor_id=principal.user_id, action="customer_request.submitted", entity_type="customer_request", entity_id=rid, detail={"type": req.request_type})
        db.commit()
    except IntegrityError:
        db.rollback()
        raise conflict("DUPLICATE_REQUEST", "A request for this is already waiting for review") from None
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_customer_request(db, principal, rid)


def _lock_pending(db: Session, request_id: UUID):
    row = db.execute(text("select * from customer_requests where id = :i for update"), {"i": request_id}).mappings().first()
    if row is None:
        raise not_found("Request")
    if row["status"] != "PENDING":
        raise conflict("ALREADY_DECIDED", "This request has already been reviewed")
    return row


def approve_customer_request(db: Session, principal: Principal, request_id: UUID, body) -> dict:
    row = _lock_pending(db, request_id)
    cid = row["customer_id"]
    if row["request_type"] == "NEW_CUSTOMER":
        route_id = body.route_id or row["route_id"]
        if route_id is None:
            db.rollback()
            raise bad_request("ROUTE_REQUIRED", "Choose a route so the salesman can serve this customer")
        create = CreateUserRequest(full_name=row["owner_name"], phone=row["phone"], password=body.temporary_password or None, role="CUSTOMER", shop_name=row["shop_name"],
                                   owner_name=row["owner_name"], address=row["address"], city=row["city"], postal_code=row["postal_code"], gstin=row["gstin"],
                                   latitude=row["latitude"], longitude=row["longitude"], route_id=route_id)
        user = usvc.create_user(db, principal, create)   # commits; raises ACCOUNT_EXISTS if the number was registered in the meantime
        cid = db.execute(text("select id from customers where user_id = :u"), {"u": user.id}).scalar_one()
        _lock_pending(db, request_id)
    else:
        uid = db.execute(text("select user_id from customers where id = :c"), {"c": cid}).scalar()
        usvc.update_user(db, principal, uid, UpdateUserRequest(latitude=row["latitude"], longitude=row["longitude"]))
        _lock_pending(db, request_id)
    db.execute(text("update customer_requests set status = 'APPROVED', reviewed_by = :u, reviewed_at = now(), review_note = :n, customer_id = :c where id = :i"),
               {"u": principal.user_id, "n": body.note, "c": cid, "i": request_id})
    db.execute(text("insert into customer_request_events (request_id, event, actor_id, note) values (:r, 'APPROVED', :u, :n)"), {"r": request_id, "u": principal.user_id, "n": body.note})
    audit(db, actor_id=principal.user_id, action="customer_request.approved", entity_type="customer_request", entity_id=request_id, detail={"type": row["request_type"]})
    db.commit()
    return get_customer_request(db, principal, request_id)


def reject_customer_request(db: Session, principal: Principal, request_id: UUID, reason: str) -> dict:
    _lock_pending(db, request_id)
    db.execute(text("update customer_requests set status = 'REJECTED', reviewed_by = :u, reviewed_at = now(), review_note = :n where id = :i"), {"u": principal.user_id, "n": reason, "i": request_id})
    db.execute(text("insert into customer_request_events (request_id, event, actor_id, note) values (:r, 'REJECTED', :u, :n)"), {"r": request_id, "u": principal.user_id, "n": reason})
    audit(db, actor_id=principal.user_id, action="customer_request.rejected", entity_type="customer_request", entity_id=request_id)
    db.commit()
    return get_customer_request(db, principal, request_id)


# ---- what the office dashboard and the salesman dashboard count -------------------------------------------------------------------------------------------------

def request_counts(db: Session, principal: Principal) -> dict:
    if _is_reviewer(principal):
        return {"customer_requests_pending": db.execute(text("select count(*) from customer_requests where status = 'PENDING'")).scalar_one()}
    return {"customer_requests_pending": db.execute(text("select count(*) from customer_requests where status = 'PENDING' and requested_by = :u"), {"u": principal.user_id}).scalar_one()}
