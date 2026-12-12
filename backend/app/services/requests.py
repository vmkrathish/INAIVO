"""Salesman requests that the office reviews.

  * customer requests (NEW_CUSTOMER, LOCATION_UPDATE): stored as PENDING with who and when. The official customer record changes ONLY when an administrator
    approves (the office raises and reviews customer requests but never registers a customer); a rejection leaves it exactly as it was. Every step is kept in customer_request_events.
  * bill requests: a salesman builds a DRAFT against his OWN vehicle stock, submits it, and the office approves and posts it. Only a draft can be edited, and only by
    the salesman who made it (enforced here, by row-level security and by a database trigger). A request is not an invoice and moves no stock: stock leaves the
    vehicle exactly once, when the office posts an approved request (bill_request_fulfil -> inv_post), priced from approved prices only.
"""
import json
from datetime import date
from types import SimpleNamespace
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.schemas.users import CreateUserRequest, UpdateUserRequest
from app.security.principal import Principal
from app.services import orders as osvc
from app.services import users as usvc
from app.services.inventory import _next, translate


def _is_reviewer(p: Principal) -> bool:
    return p.has("request:review")


# =====================================================================================================================================================================
# customer requests
# =====================================================================================================================================================================

_CREQ_SQL = """
select r.id, r.request_number, r.request_type, r.status, r.requested_at, r.requested_by, ru.full_name as requested_by_name, ru.role::text as requested_by_role, r.customer_id, c.shop_name as customer_shop_name,
       r.shop_name, r.owner_name, r.phone, r.alt_phone, r.address, r.city, r.district, r.state, r.postal_code, r.gstin, r.route_id, rt.route_name, r.latitude, r.longitude, r.notes,
       r.reviewed_by, coalesce(vu.full_name, case when r.reviewed_by is not null then 'Office' end) as reviewed_by_name, r.reviewed_at, r.review_note, r.updated_at
from customer_requests r join users ru on ru.id = r.requested_by left join users vu on vu.id = r.reviewed_by left join customers c on c.id = r.customer_id
left join routes rt on rt.id = r.route_id
"""


def _can_decide(p: Principal) -> bool:
    """Only an administrator approves, rejects or returns a customer request: the office raises and reviews them but does not register customers."""
    return p.has("request:customer:approve")


def _creq_events(db: Session, request_id: UUID) -> list[dict]:
    return [dict(r) for r in db.execute(text("""select e.id, e.event, e.note, e.created_at, coalesce(u.full_name, 'Office') as actor_name from customer_request_events e left join users u on u.id = e.actor_id
                                                 where e.request_id = :i order by e.created_at, e.id"""), {"i": request_id}).mappings()]


def _creq_flags(row: dict, principal: Principal) -> dict:
    row["editable"] = row["status"] in ("PENDING", "RETURNED") and (row["requested_by"] == principal.user_id or _can_decide(principal)) and principal.has("request:customer:create")
    row["decidable"] = row["status"] == "PENDING" and _can_decide(principal)
    return row


def get_customer_request(db: Session, principal: Principal, request_id: UUID) -> dict:
    row = db.execute(text(_CREQ_SQL + " where r.id = :i"), {"i": request_id}).mappings().first()
    if row is None or (not _is_reviewer(principal) and row["requested_by"] != principal.user_id):
        raise not_found("Request")
    out = _creq_flags(dict(row), principal)
    out["events"] = _creq_events(db, request_id)
    out["created_customer_id"] = out["customer_id"] if out["request_type"] == "NEW_CUSTOMER" and out["status"] == "APPROVED" else None
    if out["request_type"] == "LOCATION_UPDATE" and _is_reviewer(principal):
        cur = db.execute(text("select latitude, longitude from customers where id = :c"), {"c": out["customer_id"]}).first()
        out["current_latitude"], out["current_longitude"] = (cur[0], cur[1]) if cur else (None, None)
    return out


def list_customer_requests(db: Session, principal: Principal, *, status: str | None, request_type: str | None, search: str | None, limit: int, offset: int,
                           route_id: UUID | None = None, requested_by: UUID | None = None, date_from: date | None = None, date_to: date | None = None) -> dict:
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
    items = [_creq_flags(dict(r), principal) for r in db.execute(text(_CREQ_SQL + w + " order by (r.status = 'PENDING') desc, r.requested_at desc limit :lim offset :off"), p).mappings()]
    scope = "" if _is_reviewer(principal) else " where r.requested_by = :me"
    cards = {r[0]: int(r[1]) for r in db.execute(text("select status, count(*) from customer_requests r" + scope + " group by 1"), {"me": principal.user_id})}
    return {"items": items, "total": total, "pending": cards.get("PENDING", 0), "approved": cards.get("APPROVED", 0), "rejected": cards.get("REJECTED", 0), "returned": cards.get("RETURNED", 0)}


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
    key = _check_duplicates(db, principal, req)
    _check_route(db, principal, req.route_id)
    try:
        rid = db.execute(text("""insert into customer_requests (request_number, request_type, requested_by, customer_id, shop_name, owner_name, phone, alt_phone, address, city, district, state,
                                                               postal_code, gstin, route_id, latitude, longitude, notes, dedupe_key)
                                 values (:n, :t, :u, :c, :s, :o, :p, :ap, :a, :ci, :di, :st, :pc, :g, :r, :la, :lo, :no, :k) returning id"""),
                         {"n": _next(db, "seq_customer_request", "CRQ"), "t": req.request_type, "u": principal.user_id, "c": req.customer_id, "s": req.shop_name, "o": req.owner_name,
                          "p": req.phone, "ap": req.alt_phone, "a": req.address, "ci": req.city, "di": req.district, "st": req.state, "pc": req.postal_code, "g": req.gstin,
                          "r": req.route_id, "la": req.latitude, "lo": req.longitude, "no": req.notes, "k": key}).scalar_one()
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
    """The person who raised a PENDING or RETURNED request (or an administrator) corrects it. Editing a RETURNED request sends it back for review."""
    seen = db.execute(text("select requested_by, status from customer_requests where id = :i"), {"i": request_id}).first()   # readable by its owner in any state
    if seen is None or (seen[0] != principal.user_id and not _can_decide(principal)):
        raise not_found("Request")
    if seen[1] not in ("PENDING", "RETURNED"):
        raise conflict("REQUEST_LOCKED", "A reviewed request can no longer be edited")
    row = db.execute(text("select * from customer_requests where id = :i for update"), {"i": request_id}).mappings().first()   # an owner can lock it only while it is still editable
    if row is None or row["status"] not in ("PENDING", "RETURNED"):
        db.rollback()
        raise conflict("REQUEST_LOCKED", "A reviewed request can no longer be edited")
    if req.request_type != row["request_type"] or (row["request_type"] == "LOCATION_UPDATE" and req.customer_id != row["customer_id"]):
        raise bad_request("TYPE_LOCKED", "The kind of request and its customer cannot be changed")
    returned = row["status"] == "RETURNED"
    key = _check_duplicates(db, principal, req, exclude=request_id)
    _check_route(db, principal, req.route_id)
    try:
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
                                   owner_name=row["owner_name"], address=row["address"], city=row["city"], postal_code=row["postal_code"], state=row["state"], gstin=row["gstin"],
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
    """Sends the request back to the person who raised it with what to correct. Nothing is created; they edit it and it returns to review."""
    return _decide(db, principal, request_id, "RETURNED", "RETURNED", reason)


# =====================================================================================================================================================================
# bill requests
# =====================================================================================================================================================================

def _loc_for_salesman(db: Session, salesman_id: UUID) -> UUID | None:
    rows = db.execute(text("""select sl.id from stock_locations sl join vehicle_assignments a on a.vehicle_id = sl.vehicle_id join vehicles v on v.id = sl.vehicle_id
                              where sl.location_type = 'VEHICLE' and sl.active and v.active and a.salesman_id = :s and a.assigned_from <= now()
                              and (a.assigned_to is null or a.assigned_to > now())"""), {"s": salesman_id}).all()
    return rows[0][0] if len(rows) == 1 else None


def _lines(db: Session, items) -> list[dict]:
    """Validates each line (approved product, active unit that staff may sell) and returns product / pieces. No prices are involved at request stage."""
    out = []
    for it in items:
        row = db.execute(text("""select p.name, p.status::text as status, o.display_name, o.piece_quantity, o.office_order_allowed, o.active from products p
                                 join product_packaging_options o on o.product_id = p.id where p.id = :p and o.id = :o"""), {"p": it.product_id, "o": it.packaging_option_id}).mappings().first()
        if row is None or row["status"] != "APPROVED":
            raise bad_request("PRODUCT_NOT_AVAILABLE", "One of the products is not available")
        if not row["active"] or not row["office_order_allowed"]:
            raise bad_request("UNIT_NOT_ALLOWED", f"{row['name']} cannot be requested in {row['display_name']}")
        out.append({"product_id": it.product_id, "packaging_option_id": it.packaging_option_id, "quantity": it.quantity, "pieces": it.quantity * int(row["piece_quantity"]), "name": row["name"]})
    return out


def _available(db: Session, salesman_id: UUID, loc: UUID, exclude: UUID | None) -> dict[UUID, int]:
    bal = {r[0]: int(r[1]) for r in db.execute(text("select product_id, quantity_pieces from stock_balances where stock_location_id = :l"), {"l": loc})}
    held = {r[0]: int(r[1]) for r in db.execute(text("""select i.product_id, sum(i.quantity_pieces)::bigint from bill_request_items i join bill_requests r on r.id = i.request_id
                                                         where r.salesman_id = :s and r.status in ('SUBMITTED', 'APPROVED') and (cast(:x as uuid) is null or r.id <> :x) group by 1"""),
                                      {"s": salesman_id, "x": exclude})}
    return {pid: q - held.get(pid, 0) for pid, q in bal.items()}


def _check_stock(db: Session, salesman_id: UUID, lines: list[dict], exclude: UUID | None) -> None:
    loc = _loc_for_salesman(db, salesman_id)
    if loc is None:
        raise conflict("NO_VEHICLE", "No single active vehicle is assigned to this salesman")
    avail = _available(db, salesman_id, loc, exclude)
    need: dict[UUID, int] = {}
    names: dict[UUID, str] = {}
    for line in lines:
        need[line["product_id"]] = need.get(line["product_id"], 0) + line["pieces"]
        names[line["product_id"]] = line["name"]
    for pid, pieces in need.items():
        have = max(avail.get(pid, 0), 0)
        if pieces > have:
            raise conflict("INSUFFICIENT_STOCK", f"Not enough {names[pid]} on the vehicle: {have} pieces are available for new requests")


_BILL_SQL = """
select r.id, r.request_number, r.status, r.salesman_id, su.full_name as salesman_name, r.customer_id, c.shop_name, r.notes, r.created_at, r.updated_at, r.submitted_at,
       r.reviewed_at, coalesce(ru.full_name, case when r.reviewed_by is not null then 'Office' end) as reviewed_by_name, r.review_note, r.cancelled_at, r.cancel_reason, r.corrects_request_id, cr.request_number as corrects_request_number,
       coalesce(r.created_by, r.salesman_id) as created_by, cu.full_name as created_by_name, r.delivery_notes, r.requested_for,
       r.order_id, o.order_number, (select v.invoice_number from invoices v where v.order_id = r.order_id and v.status <> 'CANCELLED' limit 1) as invoice_number,
       (select count(*) from bill_request_items i where i.request_id = r.id) as line_count,
       (select coalesce(sum(i.quantity_pieces), 0)::bigint from bill_request_items i where i.request_id = r.id) as pieces
from bill_requests r join users su on su.id = r.salesman_id join customers c on c.id = r.customer_id left join users ru on ru.id = r.reviewed_by
left join orders o on o.id = r.order_id left join bill_requests cr on cr.id = r.corrects_request_id left join users cu on cu.id = coalesce(r.created_by, r.salesman_id)
"""


def _view(row: dict, principal: Principal) -> dict:
    row["editable"] = row["status"] == "DRAFT" and row["salesman_id"] == principal.user_id and principal.has("request:bill:create")
    return row


def list_bill_requests(db: Session, principal: Principal, *, status: str | None, search: str | None, salesman_id: UUID | None, limit: int, offset: int,
                       date_from: date | None = None, date_to: date | None = None) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if not _is_reviewer(principal):
        where.append("r.salesman_id = :me")
        p["me"] = principal.user_id
    else:
        where.append("r.status <> 'DRAFT'")   # a draft is the salesman's private working copy until he submits it
        if salesman_id:
            where.append("r.salesman_id = :sm")
            p["sm"] = salesman_id
    if status:
        where.append("r.status = :st")
        p["st"] = status
    if date_from:
        where.append("r.created_at >= :df")
        p["df"] = date_from
    if date_to:
        where.append("r.created_at < cast(:dt as date) + 1")
        p["dt"] = date_to
    if search and search.strip():
        where.append("(r.request_number ilike :q or c.shop_name ilike :q or su.full_name ilike :q or c.owner_name ilike :q or c.phone ilike :q or c.customer_code ilike :q)")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from bill_requests r join users su on su.id = r.salesman_id join customers c on c.id = r.customer_id" + w), p).scalar_one()
    items = [_view(dict(r), principal) for r in db.execute(text(_BILL_SQL + w + " order by r.created_at desc, r.request_number desc limit :lim offset :off"), p).mappings()]
    scope = "" if _is_reviewer(principal) else " where salesman_id = :me"
    cards = {r[0]: int(r[1]) for r in db.execute(text("select status, count(*) from bill_requests" + scope + " group by 1"), {"me": principal.user_id})}
    return {"items": items, "total": total, "awaiting_review": cards.get("SUBMITTED", 0) if _is_reviewer(principal) else None,
            "submitted": cards.get("SUBMITTED", 0), "approved": cards.get("APPROVED", 0), "rejected": cards.get("REJECTED", 0), "fulfilled": cards.get("FULFILLED", 0)}


def get_bill_request(db: Session, principal: Principal, request_id: UUID) -> dict:
    row = db.execute(text(_BILL_SQL + " where r.id = :i"), {"i": request_id}).mappings().first()
    if row is None or (_is_reviewer(principal) and row["status"] == "DRAFT") or (not _is_reviewer(principal) and row["salesman_id"] != principal.user_id):
        raise not_found("Request")
    out = _view(dict(row), principal)
    out["items"] = [dict(r) for r in db.execute(text("""select i.id, i.product_id, p.product_code, p.name as product_name, o.display_name as unit_name, i.packaging_option_id, i.quantity, i.quantity_pieces as pieces
                                                      from bill_request_items i join products p on p.id = i.product_id join product_packaging_options o on o.id = i.packaging_option_id
                                                      where i.request_id = :i order by p.name, o.piece_quantity desc"""), {"i": request_id}).mappings()]
    out["events"] = [dict(r) for r in db.execute(text("""select e.id, e.event, e.note, e.created_at, coalesce(u.full_name, 'Office') as actor_name from bill_request_events e left join users u on u.id = e.actor_id
                                                       where e.request_id = :i order by e.created_at, e.id"""), {"i": request_id}).mappings()]
    if _is_reviewer(principal):   # the office sees what the vehicle holds and the price the post step will use; a salesman never sees a price
        _review_facts(db, out, request_id)
    return out


def _review_facts(db: Session, out: dict, request_id: UUID) -> None:
    out["pricing"] = out["stock_ok"] = None
    loc = _loc_for_salesman(db, out["salesman_id"])
    if out["status"] in ("SUBMITTED", "APPROVED") and loc is not None:
        avail = _available(db, out["salesman_id"], loc, request_id)
        need: dict = {}
        for it in out["items"]:
            need[it["product_id"]] = need.get(it["product_id"], 0) + int(it["pieces"])
        for it in out["items"]:
            it["available_pieces"] = max(avail.get(it["product_id"], 0), 0)
        out["stock_ok"] = all(q <= max(avail.get(pid, 0), 0) for pid, q in need.items())
    try:
        priced = osvc._price_lines(db, [SimpleNamespace(product_id=i["product_id"], packaging_option_id=i["packaging_option_id"], quantity=int(i["quantity"])) for i in out["items"]], customer=False, allow_unpriced=True)
        by = {(l["productId"], l["packagingOptionId"]): l for l in priced}
        for it in out["items"]:
            l = by.get((str(it["product_id"]), str(it["packaging_option_id"])))
            it["unit_price"], it["line_total"] = (l["unitPrice"], l["lineTotal"]) if l else (None, None)
        out["pricing"] = {"total": str(osvc._totals(priced)), "unpriced_lines": sum(1 for l in priced if l["lineTotal"] is None)}
    except Exception:   # a product retired since the request: the request itself is still readable, the post step will explain
        db.rollback()


def _own_customer(db: Session, customer_id: UUID) -> None:
    if db.execute(text("select 1 from customers where id = :c and status = 'ACTIVE' and app_salesman_has_customer(id)"), {"c": customer_id}).first() is None:
        raise forbidden("This customer is not on your route")


def _write_items(db: Session, request_id: UUID, lines: list[dict]) -> None:
    db.execute(text("delete from bill_request_items where request_id = :r"), {"r": request_id})
    for line in lines:
        db.execute(text("""insert into bill_request_items (request_id, product_id, packaging_option_id, quantity, quantity_pieces) values (:r, :p, :o, :q, :n)"""),
                   {"r": request_id, "p": line["product_id"], "o": line["packaging_option_id"], "q": line["quantity"], "n": line["pieces"]})


def _event(db: Session, request_id: UUID, event: str, actor: UUID, note: str | None = None) -> None:
    db.execute(text("insert into bill_request_events (request_id, event, actor_id, note, created_at) values (:r, :e, :a, :n, clock_timestamp())"), {"r": request_id, "e": event, "a": actor, "n": note})   # the real clock: two events in one transaction keep their order


def _salesman_serves(db: Session, salesman_id: UUID, customer_id: UUID) -> bool:
    """Can this salesman serve this ACTIVE customer today? The same rule as the row-level-security helper, evaluated for a named salesman rather than the signed-in user."""
    return db.execute(text("""select 1 from customers c join customer_route_assignments cra on cra.customer_id = c.id and current_date >= cra.effective_from
                                and (cra.effective_to is null or current_date <= cra.effective_to)
                              where c.id = :c and c.status = 'ACTIVE' and exists (select 1 from salesman_route_assignments sra where sra.salesman_id = :s and current_date >= sra.effective_from
                                and (sra.effective_to is null or current_date <= sra.effective_to)
                                and ((sra.assignment_mode = 'SPECIFIC' and sra.route_id = cra.route_id)
                                  or (sra.assignment_mode = 'ALL' and exists (select 1 from routes rt where rt.id = cra.route_id and rt.active))))"""), {"c": customer_id, "s": salesman_id}).first() is not None


def create_bill_request(db: Session, principal: Principal, req, key: str | None) -> tuple[dict, bool]:
    """A salesman raises a DRAFT for himself. Office staff raise a request on behalf of a salesman (whose vehicle supplies the goods): it is recorded as created by the office user and
    goes straight to review, because there is no private working copy to finish. Either way nothing moves stock until an approved request is posted."""
    on_behalf = principal.role != "SALESMAN"
    if on_behalf:
        if req.salesman_id is None:
            raise bad_request("SALESMAN_REQUIRED", "Choose the salesman whose vehicle supplies this order")
        if db.execute(text("select 1 from users where id = :s and role = 'SALESMAN' and status = 'ACTIVE'"), {"s": req.salesman_id}).first() is None:
            raise bad_request("SALESMAN_INVALID", "Choose an active salesman")
        owner = req.salesman_id
    else:
        if req.salesman_id not in (None, principal.user_id):
            raise forbidden("A salesman raises requests for himself")
        owner = principal.user_id
    if key:
        ex = db.execute(text("select id from bill_requests where salesman_id = :u and client_key = :k"), {"u": owner, "k": key}).scalar()
        if ex:
            return get_bill_request(db, principal, ex), True
    if on_behalf:
        if not _salesman_serves(db, owner, req.customer_id):
            raise bad_request("CUSTOMER_NOT_ON_ROUTE", "This customer is not on that salesman's route")
    else:
        _own_customer(db, req.customer_id)
    if req.requested_for and req.requested_for < db.execute(text("select current_date")).scalar_one():
        raise bad_request("DATE_IN_PAST", "The requested date cannot be in the past")
    if req.corrects_request_id:
        old = db.execute(text("select status, salesman_id from bill_requests where id = :i"), {"i": req.corrects_request_id}).first()
        if old is None or old[1] != owner:
            raise not_found("Request")
        if old[0] not in ("CANCELLED", "REJECTED"):
            raise conflict("NOT_CORRECTABLE", "Only a cancelled or rejected request can be corrected by a new one")
    lines = _lines(db, req.items)
    _check_stock(db, owner, lines, None)
    try:
        rid = db.execute(text("""insert into bill_requests (request_number, salesman_id, created_by, customer_id, notes, delivery_notes, requested_for, client_key, corrects_request_id)
                                 values (:n, :u, :cb, :c, :no, :dn, :rf, :k, :x) returning id"""),
                         {"n": _next(db, "seq_bill_request", "BRQ"), "u": owner, "cb": principal.user_id, "c": req.customer_id, "no": req.notes, "dn": req.delivery_notes, "rf": req.requested_for,
                          "k": key, "x": req.corrects_request_id}).scalar_one()
        _write_items(db, rid, lines)
        _event(db, rid, "CREATED", principal.user_id)
        if on_behalf:
            db.execute(text("update bill_requests set status = 'SUBMITTED', submitted_at = now() where id = :i"), {"i": rid})
            _event(db, rid, "SUBMITTED", principal.user_id)
        audit(db, actor_id=principal.user_id, action="bill_request.created", entity_type="bill_request", entity_id=rid, detail={"lines": len(lines)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_bill_request(db, principal, rid), False


def _owned_draft(db: Session, principal: Principal, request_id: UUID):
    row = db.execute(text("select id, status, salesman_id from bill_requests where id = :i"), {"i": request_id}).first()
    if row is None or row[2] != principal.user_id:
        raise not_found("Request")   # somebody else's request looks like nothing at all
    if row[1] != "DRAFT":
        raise conflict("REQUEST_LOCKED", "This request can no longer be edited. Cancel it and raise a corrected request instead")
    if db.execute(text("select id from bill_requests where id = :i and status = 'DRAFT' for update"), {"i": request_id}).first() is None:
        raise conflict("REQUEST_LOCKED", "This request can no longer be edited. Cancel it and raise a corrected request instead")
    return row


def update_bill_request(db: Session, principal: Principal, request_id: UUID, req) -> dict:
    _owned_draft(db, principal, request_id)
    _own_customer(db, req.customer_id)
    lines = _lines(db, req.items)
    _check_stock(db, principal.user_id, lines, request_id)
    try:
        db.execute(text("update bill_requests set customer_id = :c, notes = :n, delivery_notes = :dn, requested_for = :rf where id = :i"),
                   {"c": req.customer_id, "n": req.notes, "dn": req.delivery_notes, "rf": req.requested_for, "i": request_id})
        _write_items(db, request_id, lines)
        audit(db, actor_id=principal.user_id, action="bill_request.edited", entity_type="bill_request", entity_id=request_id, detail={"lines": len(lines)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_bill_request(db, principal, request_id)


def submit_bill_request(db: Session, principal: Principal, request_id: UUID) -> dict:
    _owned_draft(db, principal, request_id)
    items = db.execute(text("select product_id, packaging_option_id, quantity from bill_request_items where request_id = :i"), {"i": request_id}).all()
    if not items:
        raise bad_request("EMPTY_REQUEST", "Add at least one product before submitting")
    lines = _lines(db, [SimpleNamespace(product_id=a, packaging_option_id=b, quantity=int(c)) for a, b, c in items])
    _check_stock(db, principal.user_id, lines, request_id)
    try:
        db.execute(text("update bill_requests set status = 'SUBMITTED', submitted_at = now() where id = :i"), {"i": request_id})
        _event(db, request_id, "SUBMITTED", principal.user_id)
        audit(db, actor_id=principal.user_id, action="bill_request.submitted", entity_type="bill_request", entity_id=request_id)
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_bill_request(db, principal, request_id)


def _staff_row(db: Session, request_id: UUID):
    row = db.execute(text("select id, status, salesman_id from bill_requests where id = :i for update"), {"i": request_id}).first()
    if row is None or row[1] == "DRAFT":
        raise not_found("Request")
    return row


def approve_bill_request(db: Session, principal: Principal, request_id: UUID, note: str | None) -> dict:
    row = _staff_row(db, request_id)
    if row[1] != "SUBMITTED":
        raise conflict("NOT_SUBMITTED", "Only a submitted request can be approved")
    items = db.execute(text("select product_id, packaging_option_id, quantity from bill_request_items where request_id = :i"), {"i": request_id}).all()
    _check_stock(db, row[2], _lines(db, [SimpleNamespace(product_id=a, packaging_option_id=b, quantity=int(c)) for a, b, c in items]), request_id)
    try:
        db.execute(text("update bill_requests set status = 'APPROVED', reviewed_by = :u, reviewed_at = now(), review_note = :n where id = :i"), {"u": principal.user_id, "n": note, "i": request_id})
        _event(db, request_id, "APPROVED", principal.user_id, note)
        audit(db, actor_id=principal.user_id, action="bill_request.approved", entity_type="bill_request", entity_id=request_id)
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_bill_request(db, principal, request_id)


def reject_bill_request(db: Session, principal: Principal, request_id: UUID, reason: str) -> dict:
    row = _staff_row(db, request_id)
    if row[1] != "SUBMITTED":
        raise conflict("NOT_SUBMITTED", "Only a submitted request can be rejected")
    db.execute(text("update bill_requests set status = 'REJECTED', reviewed_by = :u, reviewed_at = now(), review_note = :n where id = :i"), {"u": principal.user_id, "n": reason, "i": request_id})
    _event(db, request_id, "REJECTED", principal.user_id, reason)
    audit(db, actor_id=principal.user_id, action="bill_request.rejected", entity_type="bill_request", entity_id=request_id)
    db.commit()
    return get_bill_request(db, principal, request_id)


def cancel_bill_request(db: Session, principal: Principal, request_id: UUID, reason: str | None) -> dict:
    """The salesman cancels his own DRAFT. Once submitted, only the office can cancel (the authorised correction path): the salesman then raises a corrected request."""
    if _is_reviewer(principal):
        row = _staff_row(db, request_id)
        if row[1] not in ("SUBMITTED", "APPROVED"):
            raise conflict("NOT_CANCELLABLE", "Only a submitted or approved request can be cancelled")
    else:
        row = _owned_draft(db, principal, request_id)
    db.execute(text("update bill_requests set status = 'CANCELLED', cancelled_by = :u, cancelled_at = now(), cancel_reason = :r where id = :i"), {"u": principal.user_id, "r": reason, "i": request_id})
    _event(db, request_id, "CANCELLED", principal.user_id, reason)
    audit(db, actor_id=principal.user_id, action="bill_request.cancelled", entity_type="bill_request", entity_id=request_id)
    db.commit()
    return get_bill_request(db, principal, request_id)


def fulfil_bill_request(db: Session, principal: Principal, request_id: UUID) -> dict:
    """Staff post an APPROVED request: prices come from approved prices only, and the salesman's own vehicle is deducted exactly once."""
    row = _staff_row(db, request_id)
    if row[1] == "FULFILLED":
        return get_bill_request(db, principal, request_id)
    if row[1] != "APPROVED":
        raise conflict("NOT_APPROVED", "Only an approved request can be posted")
    items = db.execute(text("select product_id, packaging_option_id, quantity from bill_request_items where request_id = :i"), {"i": request_id}).all()
    priced = osvc._price_lines(db, [SimpleNamespace(product_id=a, packaging_option_id=b, quantity=int(c)) for a, b, c in items], customer=False)
    try:
        db.execute(text("select bill_request_fulfil(:r, :n, cast(:l as jsonb))"), {"r": request_id, "n": _next(db, "doc_order_seq", "SAL"), "l": json.dumps(priced)})
        audit(db, actor_id=principal.user_id, action="bill_request.posted", entity_type="bill_request", entity_id=request_id, detail={"lines": len(priced)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_bill_request(db, principal, request_id)


# ---- what the office dashboard and the salesman dashboard count -------------------------------------------------------------------------------------------------

def request_counts(db: Session, principal: Principal) -> dict:
    if _is_reviewer(principal):
        return {"customer_requests_pending": db.execute(text("select count(*) from customer_requests where status = 'PENDING'")).scalar_one(),
                "bill_requests_awaiting": db.execute(text("select count(*) from bill_requests where status = 'SUBMITTED'")).scalar_one(),
                "bill_requests_to_post": db.execute(text("select count(*) from bill_requests where status = 'APPROVED'")).scalar_one()}
    return {"customer_requests_pending": db.execute(text("select count(*) from customer_requests where status = 'PENDING' and requested_by = :u"), {"u": principal.user_id}).scalar_one(),
            "bill_requests_draft": db.execute(text("select count(*) from bill_requests where status = 'DRAFT' and salesman_id = :u"), {"u": principal.user_id}).scalar_one(),
            "bill_requests_open": db.execute(text("select count(*) from bill_requests where status in ('SUBMITTED', 'APPROVED') and salesman_id = :u"), {"u": principal.user_id}).scalar_one()}


def salesman_options(db: Session, principal: Principal) -> list[dict]:
    """Who a bill request can be raised for: active salesmen and the vehicle that would supply the goods. A salesman is offered only himself."""
    where, p = "u.role = 'SALESMAN' and u.status = 'ACTIVE'", {}
    if principal.role == "SALESMAN":
        where += " and u.id = :me"
        p["me"] = principal.user_id
    return [dict(r) for r in db.execute(text(f"""select u.id, u.full_name, u.phone, v.vehicle_name, v.registration_number as vehicle_registration
        from users u left join vehicle_assignments a on a.salesman_id = u.id and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now())
        left join vehicles v on v.id = a.vehicle_id and v.active where {where} order by u.full_name"""), p).mappings()]
