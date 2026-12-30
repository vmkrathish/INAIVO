"""Help Desk: a shop raises a query (words, a product, photos) and the office answers in the same thread. Row-level security limits a shop to its own queries."""
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import conflict, forbidden, not_found
from app.notifications import events
from app.security.principal import Principal
from app.services.inventory import _next
from app.services.orders import _customer_id

LABELS = {"DAMAGED": "Damaged product", "CANCEL": "Cancel order", "DELIVERY": "Delivery", "BILL": "Bill or payment", "ORDER": "Order", "OTHER": "Other"}

# state: CLOSED by the office, else ANSWERED when the office spoke last, else NEW (waiting for the office)
_SELECT = """
select c.id, c.complaint_number as number, c.category, c.subject, c.description, c.created_at, c.product_id, p.name as product_name, c.customer_id, s.shop_name,
       case when c.status = 'CLOSED' then 'CLOSED' when l.from_office then 'ANSWERED' else 'NEW' end as state,
       coalesce(l.created_at, c.created_at) as last_at,
       (select coalesce(sum(cardinality(u.photo_ids)), 0) from complaint_updates u where u.complaint_id = c.id)::int as photo_count
from complaints c
left join customers s on s.id = c.customer_id
left join products p on p.id = c.product_id
left join lateral (select u.from_office, u.created_at from complaint_updates u where u.complaint_id = c.id order by u.created_at desc limit 1) l on true
"""


def list_queries(db: Session, state: str | None = None) -> dict:
    items = [dict(r) for r in db.execute(text(f"select * from ({_SELECT}) q where (cast(:s as text) is null or q.state = :s) order by q.last_at desc limit 100"), {"s": state}).mappings()]
    waiting = db.execute(text(f"select count(*) from ({_SELECT}) q where q.state = 'NEW'")).scalar_one()
    return {"waiting": waiting, "items": items}


def get_query(db: Session, query_id: UUID) -> dict:
    row = db.execute(text(f"select * from ({_SELECT}) q where q.id = :i"), {"i": query_id}).mappings().first()
    if row is None:  # also what another shop gets
        raise not_found("Query")
    messages = db.execute(text("select id, comment as message, photo_ids, from_office, created_at from complaint_updates where complaint_id = :i order by created_at"),
                          {"i": query_id}).mappings()
    return {**row, "messages": [dict(m) for m in messages]}


def _check_photos(db: Session, principal: Principal, photo_ids: list[UUID]) -> None:
    if not photo_ids:
        return
    good = db.execute(text("select count(*) from file_assets where id = any(:p) and owner_user_id = :u and bucket_name = 'return-evidence' "
                           "and entity_type is null and upload_status = 'UPLOADED'"), {"p": list(photo_ids), "u": principal.user_id}).scalar_one()
    if good != len(set(photo_ids)):
        raise not_found("Photo")


def _add(db: Session, principal: Principal, query_id: UUID, message: str, photo_ids: list[UUID]) -> UUID:
    return db.execute(text("insert into complaint_updates (complaint_id, updated_by, status, comment, photo_ids) "
                           "values (:c, :u, 'OPEN', :m, cast(:p as uuid[])) returning id"),
                      {"c": query_id, "u": principal.user_id, "m": message, "p": [str(x) for x in dict.fromkeys(photo_ids)]}).scalar_one()


def create(db: Session, principal: Principal, req) -> dict:
    cid = _customer_id(db, principal)
    _check_photos(db, principal, req.photo_ids)
    if req.product_id and db.execute(text("select 1 from products where id = :p"), {"p": req.product_id}).first() is None:
        raise not_found("Product")
    number = _next(db, "doc_complaint_seq", "CMP")
    qid = db.execute(text("insert into complaints (complaint_number, customer_id, category, subject, description, product_id) values (:n, :c, :k, :s, :d, :p) returning id"),
                     {"n": number, "c": cid, "k": req.category, "s": LABELS[req.category], "d": req.message, "p": req.product_id}).scalar_one()
    message_id = _add(db, principal, qid, req.message, req.photo_ids)
    audit(db, actor_id=principal.user_id, action="query.created", entity_type="complaint", entity_id=qid)
    db.commit()
    events.query_message(db, principal.user_id, qid, message_id, from_office=False, first=True)
    return get_query(db, qid)


def reply(db: Session, principal: Principal, query_id: UUID, req) -> dict:
    current = get_query(db, query_id)
    if current["state"] == "CLOSED":
        raise conflict("QUERY_CLOSED", "This query is closed")
    _check_photos(db, principal, req.photo_ids)
    message_id = _add(db, principal, query_id, req.message, req.photo_ids)
    audit(db, actor_id=principal.user_id, action="query.replied", entity_type="complaint", entity_id=query_id)
    db.commit()
    events.query_message(db, principal.user_id, query_id, message_id, from_office=principal.has("query:manage"), first=False)
    return get_query(db, query_id)


def close(db: Session, principal: Principal, query_id: UUID) -> dict:
    if not principal.has("query:manage"):
        raise forbidden()
    current = get_query(db, query_id)
    if current["state"] != "CLOSED":
        db.execute(text("update complaints set status = 'CLOSED', resolved_at = now(), assigned_to = :u where id = :i"), {"u": principal.user_id, "i": query_id})
        audit(db, actor_id=principal.user_id, action="query.closed", entity_type="complaint", entity_id=query_id)
        db.commit()
    return get_query(db, query_id)
