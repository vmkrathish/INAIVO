"""Salesman requests that the office reviews: customer requests (NEW_CUSTOMER, LOCATION_UPDATE).

Stored as PENDING with who and when. The official customer record changes ONLY when an administrator or office user approves; a rejection or a return for correction leaves it exactly as it was.
Every step is kept in customer_request_events. (Bill requests were retired: a salesman records a direct route sale himself, see services/orders.create_sale. The bill_request*
tables stay in the database as dormant history.)
"""
from datetime import date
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

_EXT_COLS = ("alt_phone", "state", "district", "updated_at", "updated_by")


def _ext(db: Session) -> bool:
    """True once the proposed migration 0059 is applied (more shop details, edit-while-pending, RETURNED). Without it every request still works exactly as before."""
    return bool(db.execute(text("select count(*) = :n from information_schema.columns where table_schema = 'public' and table_name = 'customer_requests' and column_name = any(:c)"),
                           {"n": len(_EXT_COLS), "c": list(_EXT_COLS)}).scalar())


def _creq_sql(ext: bool) -> str:
    extra = ("r.alt_phone, r.district, r.state, r.updated_at" if ext else "null::text as alt_phone, null::text as district, null::text as state, null::timestamptz as updated_at")
    return f"""
select r.id, r.request_number, r.request_type, r.status, r.requested_at, r.requested_by, ru.full_name as requested_by_name, ru.role::text as requested_by_role, r.customer_id,
       c.shop_name as customer_shop_name, r.shop_name, r.owner_name, r.phone, r.address, r.city, r.postal_code, r.gstin, r.route_id, rt.route_name, r.latitude, r.longitude, r.notes,
       {extra},
       r.reviewed_by, coalesce(vu.full_name, case when r.reviewed_by is not null then 'Office' end) as reviewed_by_name, r.reviewed_at, r.review_note
from customer_requests r join users ru on ru.id = r.requested_by left join users vu on vu.id = r.reviewed_by left join customers c on c.id = r.customer_id
left join routes rt on rt.id = r.route_id
"""


def _creq_flags(row: dict, principal: Principal, ext: bool) -> dict:
    """Server decisions the screens follow: the person who raised a request corrects it while it is PENDING or RETURNED; a reviewer decides it while it is PENDING."""
    row["editable"] = ext and row["status"] in ("PENDING", "RETURNED") and row["requested_by"] == principal.user_id and principal.has("request:customer:create")
    row["decidable"] = row["status"] == "PENDING" and _is_reviewer(principal)
    return row


def _creq_events(db: Session, request_id: UUID) -> list[dict]:
    return [dict(r) for r in db.execute(text("""select e.id, e.event, e.note, e.created_at, coalesce(u.full_name, 'Office') as actor_name from customer_request_events e left join users u on u.id = e.actor_id
                                                 where e.request_id = :i order by e.created_at, e.id"""), {"i": request_id}).mappings()]


def get_customer_request(db: Session, principal: Principal, request_id: UUID) -> dict:
    ext = _ext(db)
    row = db.execute(text(_creq_sql(ext) + " where r.id = :i"), {"i": request_id}).mappings().first()
    if row is None or (not _is_reviewer(principal) and row["requested_by"] != principal.user_id):
        raise not_found("Request")
    out = _creq_flags(dict(row), principal, ext)
    out["created_customer_id"] = out["customer_id"] if out["request_type"] == "NEW_CUSTOMER" and out["status"] == "APPROVED" else None
    out["events"] = _creq_events(db, request_id)
    if out["request_type"] == "LOCATION_UPDATE" and _is_reviewer(principal):
        cur = db.execute(text("select latitude, longitude from customers where id = :c"), {"c": out["customer_id"]}).first()
        out["current_latitude"], out["current_longitude"] = (cur[0], cur[1]) if cur else (None, None)
    return out


def list_customer_requests(db: Session, principal: Principal, *, status: str | None, request_type: str | None, search: str | None, limit: int, offset: int,
                           route_id: UUID | None = None, requested_by: UUID | None = None, date_from: date | None = None, date_to: date | None = None) -> dict:
    ext = _ext(db)
    where, p = ["true"], {"lim": limit, "off": offset}
    if not _is_reviewer(principal):
        where.append("r.requested_by = :me")
        p["me"] = principal.user_id
    for col, val, key in (("r.status", status, "st"), ("r.request_type", request_type, "rt"), ("r.route_id", route_id, "rid"), ("r.requested_by", requested_by, "rb")):
        if val:
            where.append(f"{col} = :{key}")
            p[key] = val
    if date_from:
        where.append("r.requested_at >= :df")
        p["df"] = date_from
    if date_to:
        where.append("r.requested_at < cast(:dt as date) + 1")
        p["dt"] = date_to
    if search and search.strip():
        where.append("(r.request_number ilike :q or r.shop_name ilike :q or r.owner_name ilike :q or c.shop_name ilike :q or ru.full_name ilike :q or r.phone ilike :q)")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from customer_requests r join users ru on ru.id = r.requested_by left join customers c on c.id = r.customer_id" + w), p).scalar_one()
    items = [_creq_flags(dict(r), principal, ext) for r in db.execute(text(_creq_sql(ext) + w + " order by (r.status in ('PENDING', 'RETURNED')) desc, r.requested_at desc limit :lim offset :off"), p).mappings()]
    scope = "" if _is_reviewer(principal) else " where r.requested_by = :me"
    cards = {r[0]: int(r[1]) for r in db.execute(text("select status, count(*) from customer_requests r" + scope + " group by 1"), {"me": principal.user_id})}
    return {"items": items, "total": total, "pending": cards.get("PENDING", 0), "approved": cards.get("APPROVED", 0), "rejected": cards.get("REJECTED", 0), "returned": cards.get("RETURNED", 0)}


def _need_ext(db: Session, req) -> bool:
    """The extra shop details (alternate phone, district, state) need migration 0059. Asking for them without it is refused, never silently dropped."""
    ext = _ext(db)
    if not ext and any(getattr(req, f, None) for f in ("alt_phone", "district", "state")):
        raise conflict("NEEDS_MIGRATION", "Alternate phone, district and state are not available until migration 0059 is applied")
    return ext


def _check_route(db: Session, principal: Principal, route_id: UUID | None) -> None:
    """A request names an existing ACTIVE route; a salesman can only name a route he may work."""
    if route_id is None:
        return
    if db.execute(text("select 1 from routes where id = :r and active"), {"r": route_id}).first() is None:
        raise bad_request("ROUTE_INVALID", "Choose an active route")
    if principal.role == "SALESMAN" and not db.execute(text("select app_salesman_has_route(:r)"), {"r": route_id}).scalar():
        raise forbidden("That route is not one of yours")


def _check_duplicates(db: Session, principal: Principal, req, exclude: UUID | None = None) -> str:
    """Refuses a shop that is already a customer, or already waiting for review. Returns the dedupe key."""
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
    if db.execute(text("select 1 from customer_requests where dedupe_key = :k and status = 'PENDING' and (cast(:x as uuid) is null or id <> :x)"), {"k": key, "x": exclude}).first():
        raise conflict("DUPLICATE_REQUEST", "A request for this is already waiting for review")
    return key


def create_customer_request(db: Session, principal: Principal, req) -> dict:
    ext = _need_ext(db, req)
    key = _check_duplicates(db, principal, req)
    _check_route(db, principal, req.route_id)
    cols = "request_number, request_type, requested_by, customer_id, shop_name, owner_name, phone, address, city, postal_code, gstin, route_id, latitude, longitude, notes, dedupe_key"
    vals = ":n, :t, :u, :c, :s, :o, :p, :a, :ci, :pc, :g, :r, :la, :lo, :no, :k"
    if ext:
        cols += ", alt_phone, district, state"
        vals += ", :ap, :di, :st"
    try:
        rid = db.execute(text(f"insert into customer_requests ({cols}) values ({vals}) returning id"),
                         {"n": _next(db, "seq_customer_request", "CRQ"), "t": req.request_type, "u": principal.user_id, "c": req.customer_id, "s": req.shop_name, "o": req.owner_name,
                          "p": req.phone, "a": req.address, "ci": req.city, "pc": req.postal_code, "g": req.gstin, "r": req.route_id, "la": req.latitude, "lo": req.longitude,
                          "no": req.notes, "k": key, "ap": req.alt_phone, "di": req.district, "st": req.state}).scalar_one()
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


def update_customer_request(db: Session, principal: Principal, request_id: UUID, req) -> dict:
    """The person who raised a PENDING or RETURNED request corrects it. Editing a RETURNED request sends it back for review. Needs migration 0059."""
    if not _ext(db):
        raise conflict("NEEDS_MIGRATION", "Editing a request is not available until migration 0059 is applied")
    seen = db.execute(text("select requested_by, status from customer_requests where id = :i"), {"i": request_id}).first()
    if seen is None or seen[0] != principal.user_id:
        raise not_found("Request")
    if seen[1] not in ("PENDING", "RETURNED"):
        raise conflict("REQUEST_LOCKED", "A reviewed request can no longer be edited")
    row = db.execute(text("select * from customer_requests where id = :i for update"), {"i": request_id}).mappings().first()
    if row is None or row["status"] not in ("PENDING", "RETURNED"):
        db.rollback()
        raise conflict("REQUEST_LOCKED", "A reviewed request can no longer be edited")
    if req.request_type != row["request_type"] or (row["request_type"] == "LOCATION_UPDATE" and req.customer_id != row["customer_id"]):
        db.rollback()
        raise bad_request("TYPE_LOCKED", "The kind of request and its customer cannot be changed")
    returned = row["status"] == "RETURNED"
    try:
        key = _check_duplicates(db, principal, req, exclude=request_id)
        _check_route(db, principal, req.route_id)
        db.execute(text("""update customer_requests set shop_name = :s, owner_name = :o, phone = :p, alt_phone = :ap, address = :a, city = :ci, district = :di, state = :st, postal_code = :pc,
                           gstin = :g, route_id = :r, latitude = :la, longitude = :lo, notes = :no, dedupe_key = :k, updated_at = now(), updated_by = :u,
                           status = 'PENDING', reviewed_by = null, reviewed_at = null, review_note = null where id = :i"""),
                   {"s": req.shop_name, "o": req.owner_name, "p": req.phone, "ap": req.alt_phone, "a": req.address, "ci": req.city, "di": req.district, "st": req.state, "pc": req.postal_code,
                    "g": req.gstin, "r": req.route_id, "la": req.latitude, "lo": req.longitude, "no": req.notes, "k": key, "u": principal.user_id, "i": request_id})
        db.execute(text("insert into customer_request_events (request_id, event, actor_id, note) values (:r, :e, :u, :n)"),
                   {"r": request_id, "e": "RESUBMITTED" if returned else "EDITED", "u": principal.user_id, "n": req.notes})
        audit(db, actor_id=principal.user_id, action="customer_request.resubmitted" if returned else "customer_request.edited", entity_type="customer_request", entity_id=request_id)
        db.commit()
    except IntegrityError:
        db.rollback()
        raise conflict("DUPLICATE_REQUEST", "A request for this is already waiting for review") from None
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    except Exception:
        db.rollback()
        raise
    return get_customer_request(db, principal, request_id)


def _lock_pending(db: Session, request_id: UUID):
    row = db.execute(text("select * from customer_requests where id = :i for update"), {"i": request_id}).mappings().first()
    if row is None:
        raise not_found("Request")
    if row["status"] != "PENDING":
        db.rollback()
        raise conflict("ALREADY_DECIDED", "This request has already been reviewed")
    return row


def approve_customer_request(db: Session, principal: Principal, request_id: UUID, body) -> dict:
    """One transaction: the customer is created, the request is marked APPROVED and linked to it, the event and audit rows are written, and only then is anything committed.
    A second approval waits on the row lock, finds the request already decided and creates nothing."""
    row = _lock_pending(db, request_id)
    cid = row["customer_id"]
    if row["request_type"] == "NEW_CUSTOMER":
        route_id = body.route_id or row["route_id"]
        if route_id is None:
            db.rollback()
            raise bad_request("ROUTE_REQUIRED", "Choose a route so the salesman can serve this customer")
        if db.execute(text("select 1 from routes where id = :r and active"), {"r": route_id}).first() is None:
            db.rollback()
            raise bad_request("ROUTE_INVALID", "Choose an active route")
        create = CreateUserRequest(full_name=row["owner_name"], phone=row["phone"], password=body.temporary_password or None, role="CUSTOMER", shop_name=row["shop_name"],
                                   owner_name=row["owner_name"], address=row["address"], city=row["city"], postal_code=row["postal_code"], state=row.get("state"), gstin=row["gstin"],
                                   latitude=row["latitude"], longitude=row["longitude"], route_id=route_id)
        user = usvc.create_user(db, principal, create, commit=False)   # raises ACCOUNT_EXISTS (and rolls back) if the number was registered in the meantime
        cid = db.execute(text("select id from customers where user_id = :u"), {"u": user.id}).scalar_one()
    else:
        uid = db.execute(text("select user_id from customers where id = :c"), {"c": cid}).scalar()
        usvc.update_user(db, principal, uid, UpdateUserRequest(latitude=row["latitude"], longitude=row["longitude"]))   # commits: a location update touches one existing customer
        _lock_pending(db, request_id)
    db.execute(text("update customer_requests set status = 'APPROVED', reviewed_by = :u, reviewed_at = now(), review_note = :n, customer_id = :c where id = :i"),
               {"u": principal.user_id, "n": body.note, "c": cid, "i": request_id})
    db.execute(text("insert into customer_request_events (request_id, event, actor_id, note) values (:r, 'APPROVED', :u, :n)"), {"r": request_id, "u": principal.user_id, "n": body.note})
    audit(db, actor_id=principal.user_id, action="customer_request.approved", entity_type="customer_request", entity_id=request_id, detail={"type": row["request_type"]})
    try:
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_customer_request(db, principal, request_id)


def _decide(db: Session, principal: Principal, request_id: UUID, status: str, event: str, note: str) -> dict:
    _lock_pending(db, request_id)
    db.execute(text("update customer_requests set status = :s, reviewed_by = :u, reviewed_at = now(), review_note = :n where id = :i"), {"s": status, "u": principal.user_id, "n": note, "i": request_id})
    db.execute(text("insert into customer_request_events (request_id, event, actor_id, note) values (:r, :e, :u, :n)"), {"r": request_id, "e": event, "u": principal.user_id, "n": note})
    audit(db, actor_id=principal.user_id, action=f"customer_request.{status.lower()}", entity_type="customer_request", entity_id=request_id)
    db.commit()
    return get_customer_request(db, principal, request_id)


def reject_customer_request(db: Session, principal: Principal, request_id: UUID, reason: str) -> dict:
    return _decide(db, principal, request_id, "REJECTED", "REJECTED", reason)


def return_customer_request(db: Session, principal: Principal, request_id: UUID, reason: str) -> dict:
    """Sends the request back to the person who raised it with what to correct. Nothing is created; they edit it and it returns to review. Needs migration 0059."""
    if not _ext(db):
        raise conflict("NEEDS_MIGRATION", "Returning a request for correction is not available until migration 0059 is applied")
    return _decide(db, principal, request_id, "RETURNED", "RETURNED", reason)


def salesman_options(db: Session) -> list[dict]:
    """Who raised requests: the active salesmen, by name, for the reviewer's 'Requested by' filter. Names only."""
    return [dict(r) for r in db.execute(text("select id, full_name from users where role = 'SALESMAN' and status = 'ACTIVE' order by full_name")).mappings()]


# ---- what the office dashboard and the salesman dashboard count -------------------------------------------------------------------------------------------------

def request_counts(db: Session, principal: Principal) -> dict:
    if _is_reviewer(principal):
        return {"customer_requests_pending": db.execute(text("select count(*) from customer_requests where status = 'PENDING'")).scalar_one()}
    return {"customer_requests_pending": db.execute(text("select count(*) from customer_requests where status = 'PENDING' and requested_by = :u"), {"u": principal.user_id}).scalar_one()}
