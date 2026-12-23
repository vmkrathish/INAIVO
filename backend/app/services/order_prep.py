"""Order preparation, the overall bill discount, rejected orders and orders placed by staff / salesmen (P1).

All rules live in the database (alembic/proposed/P1_order_preparation_discount.up.sql): this module validates the request, calls the SECURITY DEFINER functions, shapes the response by
role and never calculates money itself (the discount, the prepared subtotal and the final amount are the database's numbers; clients only display them).
Everything is OFF until the app_settings key `orders.preparation_flow` is true, and every query here degrades to "nothing" while the P1 migration is not applied, so this code can be
deployed before the migration without breaking an existing screen.
"""
import json
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import AppError, conflict, forbidden
from app.security.principal import Principal
from app.services import inventory as inv
from app.services import notifications
from app.services.inventory import _next, _sqlstate, translate

_installed = False   # once the migration is seen it is never un-seen in this process


def installed(db: Session) -> bool:
    global _installed
    if _installed:
        return True
    _installed = bool(db.execute(text("select exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'orders' and column_name = 'preparation_status')")).scalar())
    return _installed


def w1_installed(db: Session) -> bool:
    return bool(db.execute(text("select to_regclass('public.order_discount_requests') is not null")).scalar())


def flow_on(db: Session) -> bool:
    return installed(db) and bool(db.execute(text("select order_flow_enabled()")).scalar())


def require_flow(db: Session) -> None:
    if not flow_on(db):
        raise conflict("FEATURE_OFF", "Order preparation is not switched on")


def _error(e: DBAPIError):
    if _sqlstate(e) == "40001":
        return conflict("STALE_REVISION", "This order was changed by someone else. Reload it and try again.")
    return translate(e)


def _run(db: Session, sql: str, params: dict):
    try:
        out = db.execute(text(sql), params).scalar()
        db.commit()
        return out
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e


# ---- reading: what each role may see of the new fields (R8) ---------------------------------------------------------------------------------------------------

def decorate(db: Session, principal: Principal, order: dict) -> dict:
    """Adds the P1 fields to one order. Customers and salesmen get the customer-facing preparation and discount figures of orders they can already read (row-level security decides
    which); internal reasons, approvers, revisions and the internal rejection note exist only for staff, and the database table that holds them returns no row to anyone else."""
    if not installed(db):
        return order
    oid = order["id"]
    head = db.execute(text("""select origin, created_by_role, preparation_status, billing_rev, prepared_subtotal, discount_type, discount_value, discount_amount, final_amount,
                                     discount_confirmed_rev, rejected_at, subtotal from orders where id = :o"""), {"o": oid}).mappings().first()
    if head is None:
        return order
    h = dict(head)
    prepared = h["preparation_status"] == "PREPARED"
    reason = db.execute(text("select reason from order_rejection where order_id = :o"), {"o": oid}).scalar()   # row-level security: staff and the creator only; anyone else gets no row
    pieces = {r[0]: r[1] for r in db.execute(text("select id, prepared_pieces from order_items where order_id = :o"), {"o": oid}).all()}
    staff = principal.is_staff
    for it in order.get("items", []):
        p = pieces.get(it["id"])
        it["prepared_pieces"] = p if (staff or prepared) else None
    out = {**order, "origin": h["origin"], "preparation_status": h["preparation_status"], "rejection_reason": reason, "rejected_at": h["rejected_at"],
           "prepared_subtotal": h["prepared_subtotal"] if (staff or prepared) else None, "discount_type": h["discount_type"], "discount_value": h["discount_value"],
           "discount_amount": h["discount_amount"], "final_amount": h["final_amount"]}
    out["discount_confirmed"] = h["discount_confirmed_rev"] is not None and h["discount_confirmed_rev"] == h["billing_rev"]
    if principal.role == "SALESMAN":
        out["subtotal"] = h["subtotal"]   # the order's own subtotal before any discount (his detail view releases this key; the list and every other path strip it)
    if principal.role == "SALESMAN" and out["final_amount"] is None and order.get("grand_total") is not None:
        # the salesman sees the order's own line totals, subtotal, approved discount amount and final payable amount (read-only). Until the office has prepared the order there is no stored final
        # figure, so he is shown the server's total less any discount amount already recorded; the screens label it an estimate until preparation_status is PREPARED.
        out["final_amount"] = order["grand_total"] - (out["discount_amount"] or 0)
    if w1_installed(db) and staff:   # the default discount this order was created with (a snapshot of the customer's configured discount): staff only, like the customer profile; a salesman or customer sees only the discount that is applied
        d = db.execute(text("select default_discount_type, default_discount_value from orders where id = :o"), {"o": oid}).first()
        out["default_discount_type"], out["default_discount_value"] = (d[0], d[1]) if d else (None, None)
    if staff:
        out["invoice_mismatch"] = db.execute(text("select order_invoice_mismatch(:o)"), {"o": oid}).scalar()
        out["billing_rev"] = h["billing_rev"]
        out["created_by_role"] = h["created_by_role"]
        internal = db.execute(text("""select b.draft_discount_type, b.draft_discount_value, b.draft_discount_amount, b.discount_reason, ua.full_name as applied_by_name, b.discount_applied_at,
                                             uc.full_name as confirmed_by_name, b.discount_confirmed_at, up.full_name as prepared_by_name, b.prepared_at, b.internal_rejection_note, b.invoice_id
                                      from order_billing_internal b left join users ua on ua.id = b.discount_applied_by left join users uc on uc.id = b.discount_confirmed_by
                                      left join users up on up.id = b.prepared_by where b.order_id = :o"""), {"o": oid}).mappings().first()
        out["internal"] = dict(internal) if internal else None
        who = db.execute(text("""select o.confirmed_at, uc.full_name as confirmed_by_name, ur.full_name as rejected_by_name from orders o left join users uc on uc.id = o.confirmed_by
                                 left join users ur on ur.id = o.rejected_by where o.id = :o"""), {"o": oid}).mappings().first()
        if who:
            out["confirmed_at"], out["confirmed_by_name"], out["rejected_by_name"] = who["confirmed_at"], who["confirmed_by_name"], who["rejected_by_name"]
        if w1_installed(db):   # row-level security: an administrator sees every request, office staff their own; nobody else reads this table
            rq = db.execute(text("""select r.id, r.status, r.discount_type, r.discount_value, r.requested_amount, r.reason, r.created_at, r.decision_note, r.decided_at, u.full_name as requested_by_name,
                                           (r.billing_rev = :rev) as current
                                    from order_discount_requests r join users u on u.id = r.requested_by where r.order_id = :o order by r.created_at desc limit 5"""),
                            {"o": oid, "rev": h["billing_rev"]}).mappings().all()
            pend = next((dict(r) for r in rq if r["status"] == "PENDING"), None)
            last = next((dict(r) for r in rq if r["status"] in ("APPROVED", "REJECTED")), None)
            out["pending_discount_request"] = pend
            out["last_discount_decision"] = last
    return out


def decorate_list(db: Session, rows: list[dict]) -> list[dict]:
    if not rows or not installed(db):
        return rows
    extra = {r[0]: (r[1], r[2]) for r in db.execute(text("select id, origin, preparation_status from orders where id = any(cast(:i as uuid[]))"), {"i": [r["id"] for r in rows]}).all()}
    for r in rows:
        r["origin"], r["preparation_status"] = extra.get(r["id"], (None, None))
    return rows


# ---- staff and salesmen placing an order for a customer ----------------------------------------------------------------------------------------------------

def _not_eligible(principal: Principal) -> AppError:
    """A salesman may order only for customers on a route he works; everyone else is refused only when the customer is not active."""
    if principal.role == "SALESMAN":
        return AppError(403, "CUSTOMER_NOT_ON_YOUR_ROUTE", "This customer is not on a route you work. Ask the office to place the order, or to assign the customer to your route.")
    return forbidden("That customer is not available for a new order")


def customer_picker(db: Session, principal: Principal, search: str | None, limit: int = 25, route_id: UUID | None = None) -> list[dict]:
    require_flow(db)
    try:
        if route_id is None:
            return [dict(r) for r in db.execute(text("select * from order_customer_picker(:q, :n)"), {"q": search, "n": limit}).mappings()]
        # A route filter narrows what the picker already offers (a salesman's list is already limited to his own routes, so a route that is not his returns nothing).
        return [dict(r) for r in db.execute(text("""select p.id, p.shop_name, p.owner_name, p.city, p.phone from order_customer_picker(:q, 200) p
                                                    where exists (select 1 from customer_route_assignments a where a.customer_id = p.id and a.route_id = :r
                                                                  and current_date >= a.effective_from and (a.effective_to is null or current_date <= a.effective_to))
                                                    order by p.shop_name limit :n"""), {"q": search, "r": route_id, "n": limit}).mappings()]
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e


def place_for_customer(db: Session, principal: Principal, req, key: str) -> tuple[dict, bool]:
    from app.services import orders as osvc   # (circular import avoided: orders imports this module's decorate helpers lazily too)
    require_flow(db)
    existing = osvc.replay_of(db, principal, key, req.customer_id, req.items, req.notes)
    if existing:
        return osvc.get_order(db, principal, existing), True
    if principal.role == "SALESMAN":
        ok = bool(db.execute(text("select app_salesman_can_order_for(:c)"), {"c": req.customer_id}).scalar())
    else:
        ok = db.execute(text("select status from customers where id = :c"), {"c": req.customer_id}).scalar() == "ACTIVE"
    if not ok:
        raise _not_eligible(principal)
    lines = osvc._price_lines(db, req.items, customer=False)
    ids = list({UUID(line["productId"]) for line in lines})
    sellable = inv.sellable_pieces(db, ids)
    asked: dict[str, int] = {}
    for line in lines:
        asked[line["productId"]] = asked.get(line["productId"], 0) + int(line["pieces"])
    for line in lines:
        have = sellable.get(UUID(line["productId"]), 0)
        if have <= 0:
            raise conflict("OUT_OF_STOCK", f"{line['name']} is out of stock right now")
        if asked[line["productId"]] > have:
            raise conflict("INSUFFICIENT_STOCK", f"Only {have} pieces of {line['name']} are available; you asked for {asked[line['productId']]}")
    sub = osvc._totals(lines)
    try:
        oid = db.execute(text("""insert into orders (order_number, customer_id, salesman_id, status, subtotal, grand_total, notes, created_by, client_key, order_type)
                                 values (:n, :c, :s, 'SUBMITTED', :t, :t, :notes, :u, :k, 'CUSTOMER_ORDER') returning id"""),
                         {"n": _next(db, "doc_order_seq", "ORD"), "c": req.customer_id, "s": principal.user_id if principal.role == "SALESMAN" else None, "t": sub,
                          "notes": (req.notes or "").strip() or None, "u": principal.user_id, "k": key}).scalar_one()
        for line in lines:
            db.execute(text("""insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot)
                               values (:o, :p, :po, :q, :pc, :up, :lt, :n, :c)"""),
                       {"o": oid, "p": line["productId"], "po": line["packagingOptionId"], "q": line["quantity"], "pc": line["pieces"], "up": line["unitPrice"], "lt": line["lineTotal"],
                        "n": line["name"], "c": line["code"]})
        audit(db, actor_id=principal.user_id, action="order.placed_for_customer", entity_type="order", entity_id=oid,
              detail={"lines": len(lines), "total": str(sub), "customer_id": str(req.customer_id), "by_role": principal.role})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        again = db.execute(text("select id from orders where created_by = :u and client_key = :k"), {"u": principal.user_id, "k": key}).scalar()
        if again:
            return osvc.get_order(db, principal, again), True
        raise translate(e) from e
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e
    return osvc.get_order(db, principal, oid), False


# ---- the workflow ---------------------------------------------------------------------------------------------------------------------------------------------

def _after(db: Session, principal: Principal, order_id: UUID) -> dict:
    from app.services import orders as osvc
    return osvc.get_order(db, principal, order_id)


def reject(db: Session, principal: Principal, order_id: UUID, reason: str, internal_note: str | None) -> dict:
    require_flow(db)
    _run(db, "select order_reject(:o, :r, :n)", {"o": order_id, "r": reason, "n": internal_note})
    return _after(db, principal, order_id)


def prepare_start(db: Session, principal: Principal, order_id: UUID) -> dict:
    require_flow(db)
    _run(db, "select order_prepare_start(:o)", {"o": order_id})
    return _after(db, principal, order_id)


def prepare_set(db: Session, principal: Principal, order_id: UUID, req) -> dict:
    require_flow(db)
    lines = [{"orderItemId": str(line.order_item_id), "preparedPieces": line.prepared_pieces} for line in req.lines]
    _run(db, "select order_prepare_set(:o, cast(:l as jsonb), :r)", {"o": order_id, "l": json.dumps(lines), "r": req.expected_rev})
    return _after(db, principal, order_id)


def prepare_confirm(db: Session, principal: Principal, order_id: UUID, expected_rev: int) -> dict:
    require_flow(db)
    _run(db, "select order_prepare_confirm(:o, :r)", {"o": order_id, "r": expected_rev})
    return _after(db, principal, order_id)


def discount_set(db: Session, principal: Principal, order_id: UUID, req) -> dict:
    """Stores the discount; with confirm=True also confirms it, in the same transaction (the set bumps the revision by exactly one)."""
    require_flow(db)
    try:
        db.execute(text("select order_discount_set(:o, :t, :v, :x, :r)"), {"o": order_id, "t": req.type, "v": req.value, "x": req.reason, "r": req.expected_rev})
        if req.confirm:
            db.execute(text("select order_discount_confirm(:o, :r)"), {"o": order_id, "r": req.expected_rev + 1})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e
    return _after(db, principal, order_id)


def discount_confirm(db: Session, principal: Principal, order_id: UUID, expected_rev: int) -> dict:
    require_flow(db)
    _run(db, "select order_discount_confirm(:o, :r)", {"o": order_id, "r": expected_rev})
    return _after(db, principal, order_id)


def generate_invoice(db: Session, principal: Principal, order_id: UUID, expected_rev: int, key: str | None) -> dict:
    """RETIRED for new work (Phase D): an order is invoiced with issue_invoice, in one atomic step. Existing order-linked drafts stay readable, synchronisable and issuable."""
    require_flow(db)
    raise conflict("ORDER_DRAFTS_RETIRED", "Order invoices are no longer created as drafts. Use Issue invoice on the order.")
    inv_id = _run(db, "select order_generate_invoice(:o, :r, :k)", {"o": order_id, "r": expected_rev, "k": key})
    out = _after(db, principal, order_id)
    out["generated_invoice_id"] = inv_id
    return out


def _invoice_of(db: Session, order_id: UUID):
    return db.execute(text("select i.id, i.status from order_billing_internal b join invoices i on i.id = b.invoice_id and i.status <> 'CANCELLED' where b.order_id = :o"), {"o": order_id}).first()


def issue_invoice(db: Session, principal: Principal, order_id: UUID, expected_rev: int, key: str | None) -> dict:
    """Phase D: generate the invoice from the approved, prepared order AND issue it, in ONE transaction. No draft is ever left behind: if anything is refused (a pending discount request, an
    unconfirmed discount, a stale revision, a mismatch between the order and the invoice), nothing is created. Repeating the request after success returns the same issued invoice."""
    require_flow(db)
    done = _invoice_of(db, order_id)
    if done is not None and done.status == "ISSUED":
        out = _after(db, principal, order_id)
        out["generated_invoice_id"] = done.id
        return out
    try:
        inv_id = db.execute(text("select order_generate_invoice(:o, :r, :k)"), {"o": order_id, "r": expected_rev, "k": key}).scalar()
        db.execute(text("select invoice_issue_draft(:i)"), {"i": inv_id})          # the issue-time trigger re-proves the invoice equals the approved order
        audit(db, actor_id=principal.user_id, action="order.invoice_issued", entity_type="order", entity_id=order_id, detail={"invoiceId": str(inv_id)})
        audit(db, actor_id=principal.user_id, action="invoice.issued", entity_type="invoice", entity_id=inv_id, detail={"order_id": str(order_id)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        again = _invoice_of(db, order_id)       # a concurrent identical request may have won: the order then has exactly one issued invoice, which is the answer
        if again is not None and again.status == "ISSUED":
            out = _after(db, principal, order_id)
            out["generated_invoice_id"] = again.id
            return out
        raise _error(e) from e
    out = _after(db, principal, order_id)
    out["generated_invoice_id"] = inv_id
    return out


def sync_invoice(db: Session, principal: Principal, order_id: UUID, expected_rev: int) -> dict:
    require_flow(db)
    _run(db, "select order_invoice_sync(:o, :r)", {"o": order_id, "r": expected_rev})
    return _after(db, principal, order_id)


# ---- R5 support: an invoice generated from an order is changed only through Order Preparation ----------------------------------------------------------------------

def invoice_is_order_controlled(db: Session, invoice_id: UUID) -> bool:
    if not installed(db):
        return False
    return bool(db.execute(text("select exists (select 1 from order_billing_internal where invoice_id = :i)"), {"i": invoice_id}).scalar())


def refuse_if_order_controlled(db: Session, invoice_id: UUID) -> None:
    if invoice_is_order_controlled(db, invoice_id):
        raise conflict("ORDER_LINKED_DRAFT_LOCKED", "This invoice follows its order. Change the quantities or the discount in Order Preparation, then synchronise the invoice.")


# ---- W1: customer default discount and office discount requests ---------------------------------------------------------------------------------------------------

def _notify_safe(db: Session, fn) -> None:
    """Notifications are in-app rows only (no push). A failure here must never undo the business change that was already committed."""
    try:
        fn()
        db.commit()
    except Exception:  # pragma: no cover - best effort
        db.rollback()


def discount_apply_default(db: Session, principal: Principal, order_id: UUID, expected_rev: int) -> dict:
    require_flow(db)
    _run(db, "select order_discount_apply_default(:o, :r)", {"o": order_id, "r": expected_rev})
    return _after(db, principal, order_id)


def discount_request(db: Session, principal: Principal, order_id: UUID, req) -> dict:
    require_flow(db)
    rid = _run(db, "select order_discount_request(:o, :t, :v, :x, :r)", {"o": order_id, "t": req.type, "v": req.value, "x": req.reason, "r": req.expected_rev})
    num = db.execute(text("select order_number from orders where id = :o"), {"o": order_id}).scalar()
    _notify_safe(db, lambda: notifications.notify(db, notifications.admin_ids(db), title="Discount approval needed", body=f"Order {num}: office staff requested a discount.",
                                                  kind="DISCOUNT_REQUESTED", ref_type="order", ref_id=order_id, dedupe=f"discount-requested:{rid}"))
    out = _after(db, principal, order_id)
    out["discount_request_id"] = rid
    return out


def discount_decide(db: Session, principal: Principal, request_id: UUID, approve: bool, note: str | None) -> dict:
    require_flow(db)
    result = _run(db, "select order_discount_decide(:r, :a, :n)", {"r": request_id, "a": approve, "n": note})
    row = db.execute(text("select r.order_id, r.requested_by, o.order_number from order_discount_requests r join orders o on o.id = r.order_id where r.id = :r"), {"r": request_id}).first()
    if row is not None and result in ("APPROVED", "REJECTED"):
        verb = "approved" if result == "APPROVED" else "rejected"
        _notify_safe(db, lambda: notifications.notify(db, [row.requested_by], title=f"Discount {verb}", body=f"Order {row.order_number}: the discount request was {verb}.",
                                                      kind=f"DISCOUNT_{result}", ref_type="order", ref_id=row.order_id, dedupe=f"discount-{result.lower()}:{request_id}"))
    out = _after(db, principal, row.order_id) if row is not None else {}
    out["result"] = result
    return out


def discount_requests(db: Session, principal: Principal, status: str | None, order_id: UUID | None) -> list[dict]:
    """Row-level security shows an administrator every request and office staff only their own."""
    rows = db.execute(text("""select r.id, r.order_id, o.order_number, r.requested_by, u.full_name as requested_by_name, r.discount_type, r.discount_value, r.requested_amount, r.reason,
                                     r.status, r.decided_by, r.decided_at, r.decision_note, r.applied_amount, r.created_at
                              from order_discount_requests r join orders o on o.id = r.order_id join users u on u.id = r.requested_by
                              where (cast(:s as text) is null or r.status = :s) and (cast(:o as uuid) is null or r.order_id = :o) order by r.created_at desc limit 200"""),
                      {"s": status, "o": order_id}).mappings().all()
    return [dict(r) for r in rows]


# ---- the order quote: the server prices the lines and shows the discount that will apply, so no screen ever calculates a price ---------------------------------------------

def quote(db: Session, principal: Principal, req) -> dict:
    """Prices a would-be order exactly as POST /orders would, WITHOUT creating anything: nothing is stored, reserved or deducted. A customer quotes for their own account; everybody else
    names the customer. The discount shown is the customer's default (the snapshot a new order would take): it is information, never something this call authorises or changes."""
    from decimal import ROUND_HALF_UP, Decimal
    from app.services import orders as osvc
    if principal.role == "CUSTOMER":
        if req.customer_id is not None:
            raise forbidden("A customer can only order for their own account")
        cid = osvc._customer_id(db, principal)
        lines = osvc._price_lines(db, req.items, customer=True, allow_unpriced=True)
    else:
        require_flow(db)
        if req.customer_id is None:
            from app.core.errors import bad_request
            raise bad_request("CUSTOMER_REQUIRED", "Choose the customer this order is for")
        cid = req.customer_id
        ok = bool(db.execute(text("select app_salesman_can_order_for(:c)"), {"c": cid}).scalar()) if principal.role == "SALESMAN" else db.execute(text("select status from customers where id = :c"), {"c": cid}).scalar() == "ACTIVE"
        if not ok:
            raise _not_eligible(principal)
        lines = osvc._price_lines(db, req.items, customer=False)
    sub = osvc._totals(lines)
    row = db.execute(text("select discount_type, discount_value from customers where id = :c"), {"c": cid}).first()    # row-level security: a salesman sees customers on his routes
    discount = {"state": "UNKNOWN", "type": None, "value": None, "amount": None}
    if row is not None:
        if row[0] and row[1] and Decimal(row[1]) > 0 and w1_installed(db):
            amt = db.execute(text("select bill_discount_amount(:s, :t, :v)"), {"s": sub, "t": row[0], "v": row[1]}).scalar() if sub > 0 else Decimal("0")
            discount = {"state": "DEFAULT_APPLIES", "type": row[0], "value": row[1], "amount": amt}
        else:
            discount = {"state": "NONE", "type": None, "value": None, "amount": Decimal("0")}
    if principal.role == "SALESMAN":   # the amount and the result are his; the customer's discount configuration (type, value) is not
        discount = {"state": discount["state"], "amount": discount["amount"]}
    final = None
    if sub > 0 and discount["amount"] is not None:
        final = (sub - Decimal(discount["amount"])).quantize(Decimal("1"), rounding=ROUND_HALF_UP)
    return {"lines": lines, "product_count": len({line["productId"] for line in lines}), "total_pieces": sum(int(line["pieces"]) for line in lines), "subtotal": sub,
            "unpriced_lines": sum(1 for line in lines if line["lineTotal"] is None), "discount": discount, "final_amount": final}
