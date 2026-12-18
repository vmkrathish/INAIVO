"""Order drafts: a creator's private working copy of an order (customer, product lines in cases / loose pieces, note). Dedicated tables (D1), row-level security limits every
read and write to the creator. A draft stores no prices and moves nothing: no invoice, payment, reservation or stock movement exists while it is saved. It becomes a normal
SUBMITTED CUSTOMER_ORDER only when its creator submits it, through exactly the same functions and checks as POST /orders (eligibility, stock, server pricing)."""
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.schemas.orders import OrderCreate, OrderForCustomerCreate
from app.security.principal import Principal
from app.services import order_prep as prep
from app.services import orders as osvc
from app.services.inventory import translate


def _submit_key(draft_id: UUID) -> str:
    return f"draft-{draft_id}"   # the order's idempotency key: one draft can never produce two orders, however often submit is sent


def _check_customer(db: Session, principal: Principal, customer_id: UUID | None) -> None:
    if principal.role == "CUSTOMER":
        if customer_id is not None:
            raise forbidden("A customer can only order for their own account")
        return
    prep.require_flow(db)
    if customer_id is None:
        return   # a staff draft may be saved before the shop is chosen; it cannot be submitted until it is
    if principal.role == "SALESMAN":
        ok = bool(db.execute(text("select app_salesman_can_order_for(:c)"), {"c": customer_id}).scalar())
    else:
        ok = db.execute(text("select status from customers where id = :c"), {"c": customer_id}).scalar() == "ACTIVE"
    if not ok:
        raise prep._not_eligible(principal)


def _check_items(db: Session, items) -> None:
    for i in items:
        ok = db.execute(text("""select 1 from product_packaging_options po join products p on p.id = po.product_id
                                where po.id = :po and po.product_id = :p and po.active and p.status = 'APPROVED'"""), {"po": i.packaging_option_id, "p": i.product_id}).first()
        if ok is None:
            raise bad_request("INVALID_LINE", "One of the products or units is not available to order any more. Remove it and save again.")


def _write_lines(db: Session, draft_id: UUID, items) -> None:
    db.execute(text("delete from order_draft_lines where draft_id = :d"), {"d": draft_id})
    for i in items:
        db.execute(text("insert into order_draft_lines (draft_id, product_id, packaging_option_id, quantity) values (:d, :p, :po, :q)"),
                   {"d": draft_id, "p": i.product_id, "po": i.packaging_option_id, "q": i.quantity})


def _blocker(db: Session, principal: Principal, head, lines) -> dict | None:
    """Why this working draft cannot be submitted right now (null when it can). Read-only and recomputed on every read: the draft itself is never changed or deleted by any of these
    conditions. It simply waits, with its data intact, until the condition is fixed or an authorised person discards it."""
    def b(code: str, msg: str) -> dict:
        return {"code": code, "message": msg}
    if head["status"] != "DRAFT":
        return None
    if principal.role == "CUSTOMER":
        st = db.execute(text("select status from customers where id = app_customer_id()")).scalar()
        if st is not None and st != "ACTIVE":
            return b("CUSTOMER_INACTIVE", "Your account is not active, so this draft cannot be submitted. Contact the agency. The draft is kept as it is.")
    else:
        if not osvc_flow_on(db):
            return b("FEATURE_OFF", "Order preparation is switched off, so this draft cannot be submitted for now. The draft is kept as it is.")
        if head["customer_id"] is not None:
            if principal.role == "SALESMAN":
                # A salesman cannot read a customer who left his route, so the state comes from a definer function that returns one word and nothing else (D3).
                state = db.execute(text("select order_draft_customer_state(:c)"), {"c": head["customer_id"]}).scalar()
                if state == "INACTIVE":
                    return b("CUSTOMER_INACTIVE", "This customer is no longer active, so the draft cannot be submitted. It is kept as it is: ask the office, or discard it.")
                if state != "OK":
                    return b("CUSTOMER_NOT_ON_YOUR_ROUTE", "This customer is no longer on a route you work, so you cannot submit this order. The draft is kept as it is: ask the office to place it, or to assign the customer to your route.")
            elif db.execute(text("select status from customers where id = :c"), {"c": head["customer_id"]}).scalar() != "ACTIVE":
                return b("CUSTOMER_INACTIVE", "This customer is no longer active, so the draft cannot be submitted. It is kept as it is: ask the office, or discard it.")
    for l in lines:
        ok = db.execute(text("""select 1 from product_packaging_options po join products p on p.id = po.product_id
                                where po.id = :po and po.product_id = :p and po.active and p.status = 'APPROVED'"""), {"po": l["packaging_option_id"], "p": l["product_id"]}).first()
        if ok is None:
            return b("LINE_UNAVAILABLE", f"{l['product_name']} is not available to order any more. Open the draft and remove that line.")
    return None


def osvc_flow_on(db: Session) -> bool:
    return bool(prep.flow_on(db))


def _read(db: Session, draft_id: UUID, principal: Principal | None = None) -> dict:
    head = db.execute(text("""select d.id, d.status, d.rev, d.customer_id, c.shop_name, c.customer_code, d.notes, d.order_id, o.order_number, d.created_at, d.updated_at, d.submitted_at
                              from order_drafts d left join customers c on c.id = d.customer_id left join orders o on o.id = d.order_id where d.id = :d"""), {"d": draft_id}).mappings().first()
    if head is None:
        raise not_found("Draft")   # RLS: another user's draft is indistinguishable from a missing one
    lines = [dict(r) for r in db.execute(text("""select l.product_id, l.packaging_option_id, l.quantity, coalesce(p.product_code, '') as product_code, coalesce(p.name, 'A product that is no longer available') as product_name, coalesce(po.unit_code, '') as unit_code, coalesce(po.display_name, '') as unit_name, coalesce(po.piece_quantity, 0) as unit_pieces
                                                 from order_draft_lines l left join products p on p.id = l.product_id left join product_packaging_options po on po.id = l.packaging_option_id
                                                 where l.draft_id = :d order by p.name nulls last, po.piece_quantity desc nulls last"""), {"d": draft_id}).mappings()]
    return {**dict(head), "lines": lines, "line_count": len(lines), "blocker": _blocker(db, principal, head, lines) if principal is not None else None}


def list_drafts(db: Session, principal: Principal, status: str = "DRAFT") -> list[dict]:
    ids = [r[0] for r in db.execute(text("select id from order_drafts where created_by = :u and status = :s order by updated_at desc limit 100"), {"u": principal.user_id, "s": status})]
    out = []
    for i in ids:
        d = _read(db, i, principal)
        d["pieces"] = sum(int(x["quantity"]) * int(x["unit_pieces"]) for x in d["lines"])
        d.pop("lines")
        out.append(d)
    return out


def get_draft(db: Session, principal: Principal, draft_id: UUID) -> dict:
    return _read(db, draft_id, principal)


def create_draft(db: Session, principal: Principal, body, key: str) -> tuple[dict, bool]:
    db.execute(text("select pg_advisory_xact_lock(hashtextextended(:k, 0))"), {"k": f"draft:{principal.user_id}:{key}"})
    ex = db.execute(text("select id from order_drafts where created_by = :u and client_key = :k"), {"u": principal.user_id, "k": key}).scalar()
    if ex:
        return _read(db, ex, principal), True   # the same save sent twice: the first draft, nothing new
    _check_customer(db, principal, body.customer_id)
    _check_items(db, body.items)
    try:
        did = db.execute(text("""insert into order_drafts (created_by, created_by_role, customer_id, notes, client_key) values (:u, :r, :c, :n, :k) returning id"""),
                         {"u": principal.user_id, "r": principal.role, "c": body.customer_id, "n": (body.notes or "").strip() or None, "k": key}).scalar_one()
        _write_lines(db, did, body.items)
        audit(db, actor_id=principal.user_id, action="order_draft.saved", entity_type="order_draft", entity_id=did, detail={"lines": len(body.items)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        again = db.execute(text("select id from order_drafts where created_by = :u and client_key = :k"), {"u": principal.user_id, "k": key}).scalar()
        if again:
            return _read(db, again, principal), True
        raise translate(e) from e
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return _read(db, did, principal), False


def _lock(db: Session, draft_id: UUID) -> dict:
    row = db.execute(text("select id, status, rev, order_id, customer_id from order_drafts where id = :d for update"), {"d": draft_id}).mappings().first()
    if row is None:
        raise not_found("Draft")
    return dict(row)


def _already_became_an_order(db: Session, principal: Principal, draft_id: UUID) -> UUID | None:
    """A submit that created the order but stopped before the draft was marked: the order exists under the draft's key. Mark the draft and report it."""
    oid = db.execute(text("select id from orders where created_by = :u and client_key = :k"), {"u": principal.user_id, "k": _submit_key(draft_id)}).scalar()
    if oid:
        db.execute(text("update order_drafts set status = 'SUBMITTED', order_id = :o, submitted_at = coalesce(submitted_at, now()), updated_at = now() where id = :d and status = 'DRAFT'"), {"o": oid, "d": draft_id})
        db.commit()
    return oid


def update_draft(db: Session, principal: Principal, draft_id: UUID, body) -> dict:
    cur = _lock(db, draft_id)
    if cur["status"] != "DRAFT":
        db.rollback()
        raise conflict("DRAFT_NOT_OPEN", "This draft was already submitted or discarded, so it cannot be changed.")
    if cur["rev"] != body.rev:
        db.rollback()
        raise conflict("STALE_DRAFT", "This draft was changed somewhere else. Reopen it to see the latest version.")
    if _already_became_an_order(db, principal, draft_id):
        raise conflict("DRAFT_NOT_OPEN", "This draft was already submitted, so it cannot be changed.")
    _check_customer(db, principal, body.customer_id)
    _check_items(db, body.items)
    try:
        db.execute(text("update order_drafts set customer_id = :c, notes = :n, rev = rev + 1, updated_at = now() where id = :d"),
                   {"c": body.customer_id, "n": (body.notes or "").strip() or None, "d": draft_id})
        _write_lines(db, draft_id, body.items)
        audit(db, actor_id=principal.user_id, action="order_draft.updated", entity_type="order_draft", entity_id=draft_id, detail={"lines": len(body.items)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return _read(db, draft_id, principal)


def discard_draft(db: Session, principal: Principal, draft_id: UUID) -> None:
    cur = _lock(db, draft_id)
    if cur["status"] == "DISCARDED":
        db.rollback()
        return   # repeat-safe
    if cur["status"] != "DRAFT":
        db.rollback()
        raise conflict("DRAFT_NOT_OPEN", "This draft was already submitted, so it cannot be discarded.")
    if _already_became_an_order(db, principal, draft_id):
        raise conflict("DRAFT_NOT_OPEN", "This draft was already submitted, so it cannot be discarded.")
    db.execute(text("update order_drafts set status = 'DISCARDED', rev = rev + 1, updated_at = now() where id = :d"), {"d": draft_id})
    audit(db, actor_id=principal.user_id, action="order_draft.discarded", entity_type="order_draft", entity_id=draft_id, detail={})
    db.commit()


def submit_draft(db: Session, principal: Principal, draft_id: UUID, rev: int) -> tuple[dict, bool]:
    """Submit the draft as a normal order. Safe to repeat and safe against two submits at once: the order's idempotency key is derived from the draft, so a second call
    returns the first order and creates nothing."""
    cur = _lock(db, draft_id)
    if cur["status"] == "SUBMITTED":
        db.rollback()
        return osvc.get_order(db, principal, cur["order_id"]), True
    if cur["status"] != "DRAFT":
        db.rollback()
        raise conflict("DRAFT_NOT_OPEN", "This draft was discarded, so it cannot be submitted.")
    if cur["rev"] != rev:
        db.rollback()
        raise conflict("STALE_DRAFT", "This draft was changed somewhere else. Reopen it to see the latest version.")
    d = _read(db, draft_id)
    if not d["lines"]:
        db.rollback()
        raise bad_request("EMPTY_DRAFT", "Add at least one product before submitting.")
    items = [{"productId": str(x["product_id"]), "packagingOptionId": str(x["packaging_option_id"]), "quantity": int(x["quantity"])} for x in d["lines"]]
    key = _submit_key(draft_id)
    db.rollback()   # release the row lock: the order functions run their own transaction (and advisory lock on the key)
    if principal.role == "CUSTOMER":
        order, replayed = osvc.place_order(db, principal, OrderCreate(items=items, notes=d["notes"]), key)
    else:
        if d["customer_id"] is None:
            raise bad_request("CUSTOMER_REQUIRED", "Choose the customer this order is for")
        prep.require_flow(db)
        order, replayed = prep.place_for_customer(db, principal, OrderForCustomerCreate(customer_id=d["customer_id"], items=items, notes=d["notes"]), key)
    db.execute(text("update order_drafts set status = 'SUBMITTED', order_id = :o, submitted_at = coalesce(submitted_at, now()), rev = rev + 1, updated_at = now() where id = :d and status = 'DRAFT'"),
               {"o": order["id"], "d": draft_id})
    audit(db, actor_id=principal.user_id, action="order_draft.submitted", entity_type="order_draft", entity_id=draft_id, detail={"orderId": str(order["id"])})
    db.commit()
    return order, replayed
