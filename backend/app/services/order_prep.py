"""Order preparation, the overall bill discount, rejected orders and orders placed by staff / salesmen (P1).

All rules live in the database (alembic/proposed/P1_order_preparation_discount.up.sql): this module validates the request, calls the SECURITY DEFINER functions, shapes the response by
role and never calculates money itself (the discount, the prepared subtotal and the final amount are the database's numbers; clients only display them).
Everything is OFF until the app_settings key `orders.preparation_flow` is true, and every query here degrades to "nothing" while the P1 migration is not applied, so this code can be
deployed before the migration without breaking an existing screen.
"""
import json
from decimal import ROUND_HALF_UP, Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core.errors import AppError, bad_request, conflict, forbidden, not_found
from app.schemas.orders import ApproveDiscount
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

def _amounts(grand_total, preparation_status, prepared_subtotal, final_amount) -> dict:
    """The one source of the order total every screen shows. gross = what is billed before the discount (the prepared quantities once prepared, else the order as placed);
    payable = the approved final amount, or the gross while no discount is confirmed. Nothing is stored and orders.grand_total is never changed."""
    gross = prepared_subtotal if preparation_status == "PREPARED" and prepared_subtotal is not None else grand_total
    return {"gross_amount": gross, "payable_amount": final_amount if final_amount is not None else gross}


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
    if e1_installed(db):
        x = db.execute(text("""select o.locked_at, p.order_number, n.order_number, o.billing_rev from orders o left join orders p on p.id = o.replaces_order_id
                                left join orders n on n.replaces_order_id = o.id where o.id = :o limit 1"""), {"o": oid}).first()
        out["locked_at"], out["replaces_order_number"], out["replaced_by_order_number"] = x[0], x[1], x[2]
        out["editable"] = staff and order.get("status") == "SUBMITTED" and order.get("order_type") == "CUSTOMER_ORDER" and flow_on(db)
        if staff:
            out["edit_history"] = _history(db, oid)
            was = db.execute(text("select o.discount_type, o.discount_value, o.discount_amount from orders n join orders o on o.id = n.replaces_order_id where n.id = :o"), {"o": oid}).first()
            out["replaced_discount"] = None if was is None else {"type": was[0], "value": was[1], "amount": was[2]}
            out["staff_note"] = db.execute(text("select staff_note from order_billing_internal where order_id = :o"), {"o": oid}).scalar()
    if principal.role != "SALESMAN":   # a salesman has his own read-only figures below
        out.update(_amounts(order.get("grand_total"), h["preparation_status"], h["prepared_subtotal"], h["final_amount"]))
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


def decorate_list(db: Session, rows: list[dict], *, money: bool = False) -> list[dict]:
    if not rows or not installed(db):
        return rows
    extra = {r[0]: r for r in db.execute(text("select id, origin, preparation_status, discount_amount, final_amount, prepared_subtotal from orders where id = any(cast(:i as uuid[]))"), {"i": [r["id"] for r in rows]}).all()}
    for r in rows:
        x = extra.get(r["id"])
        r["origin"], r["preparation_status"] = (x[1], x[2]) if x else (None, None)
        if money:   # staff, and a customer for their own orders; a salesman's list carries no money
            r["discount_amount"], r["final_amount"] = (x[3], x[4]) if x else (None, None)
            r.update(_amounts(r.get("grand_total"), r["preparation_status"], x[5] if x else None, r["final_amount"]))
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
    events.order_placed(db, principal.user_id, oid)
    return osvc.get_order(db, principal, oid), False


# ---- the workflow ---------------------------------------------------------------------------------------------------------------------------------------------

def _after(db: Session, principal: Principal, order_id: UUID) -> dict:
    from app.services import orders as osvc
    return osvc.get_order(db, principal, order_id)


def reject(db: Session, principal: Principal, order_id: UUID, reason: str, internal_note: str | None) -> dict:
    require_flow(db)
    _run(db, "select order_reject(:o, :r, :n)", {"o": order_id, "r": reason, "n": internal_note})
    events.order_decided(db, principal.user_id, order_id, False)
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
    if invoice_approved_without_preparation(db, order_id):   # approved before order preparation: invoiced from its approved lines, the order is not changed
        from app.services import orders as osvc
        if not flow_on(db):
            return osvc.invoice_order(db, principal, order_id)
        _run(db, "select order_invoice_approved(:o)", {"o": order_id})
        return _after(db, principal, order_id)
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
    events.invoice_issued(db, principal.user_id, inv_id)
    events.stock_check(db)
    out = _after(db, principal, order_id)
    out["generated_invoice_id"] = inv_id
    return out


def sync_invoice(db: Session, principal: Principal, order_id: UUID, expected_rev: int) -> dict:
    require_flow(db)
    _run(db, "select order_invoice_sync(:o, :r)", {"o": order_id, "r": expected_rev})
    return _after(db, principal, order_id)


# ---- approval in one step: review, stock, discount, approve -------------------------------------------------------------------------------------------------------

def _check_chosen_discount(mode: str, value) -> None:
    """A chosen percentage or amount must be more than zero: the database would otherwise read zero as "no discount". The upper limits (100 percent, the bill amount) are enforced by bill_discount_amount."""
    if mode in ("PERCENT", "FIXED") and not (value is not None and value > 0):
        raise bad_request("INVALID_DISCOUNT", "Enter a discount greater than zero, or choose no discount")


def approval_preview(db: Session, order_id: UUID, mode: str, value) -> dict:
    """What approving would produce. Nothing is stored or reserved. Every money figure is the database's; a discount the database would refuse is refused here the same way."""
    from decimal import ROUND_HALF_UP, Decimal
    require_flow(db)
    _check_chosen_discount(mode, value)
    cols = "default_discount_type, default_discount_value" if w1_installed(db) else "null as default_discount_type, null as default_discount_value"
    o = db.execute(text(f"select status, subtotal, {cols} from orders where id = :o"), {"o": order_id}).mappings().first()
    if o is None:
        raise not_found("Order")
    kind, val = (o["default_discount_type"], o["default_discount_value"]) if mode == "DEFAULT" else (None, 0) if mode == "NONE" else (mode, value)
    try:
        amount = db.execute(text("select bill_discount_amount(:s, :t, :v)"), {"s": o["subtotal"], "t": kind, "v": val or 0}).scalar() or Decimal("0")
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e
    rows = db.execute(text("""select product_id, product_name_snapshot as name, sum(quantity_pieces)::bigint as pieces, bool_or(unit_price is null) as unpriced
                              from order_items where order_id = :o group by product_id, product_name_snapshot order by product_name_snapshot"""), {"o": order_id}).mappings().all()
    free = inv.sellable_pieces(db, [r["product_id"] for r in rows])
    stock = [{"product_name": r["name"], "ordered_pieces": int(r["pieces"]), "available_pieces": int(free.get(r["product_id"], 0)), "enough": free.get(r["product_id"], 0) >= r["pieces"],
              "unpriced": bool(r["unpriced"]), "product_id": r["product_id"]} for r in rows]
    inv.with_case_size(db, stock)
    return {"subtotal": o["subtotal"], "discount_type": kind, "discount_value": val if kind else None, "discount_amount": amount,
            "final_amount": (Decimal(o["subtotal"]) - amount).quantize(Decimal("1"), rounding=ROUND_HALF_UP), "default_discount_type": o["default_discount_type"],
            "default_discount_value": o["default_discount_value"], "stock": stock}


def e1_installed(db: Session) -> bool:
    """E1: editing a submitted order, and the lock on an approved one."""
    return bool(db.execute(text("select exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'orders' and column_name = 'locked_at')")).scalar())


def lock_applies(db: Session, order_id: UUID) -> bool:
    return installed(db) and flow_on(db) and e1_installed(db) and db.execute(text("select order_type from orders where id = :o"), {"o": order_id}).scalar() == "CUSTOMER_ORDER"


def _check_edit_stock(db: Session, old, lines: list[dict]) -> None:
    """Refuses an edit that asks for MORE of a product than can be sold. A quantity that stays or goes down is never refused (approval checks the whole order against stock again,
    under row locks). Nothing is reserved or deducted here."""
    before: dict[str, int] = {}
    for was in old:
        before[str(was.product_id)] = before.get(str(was.product_id), 0) + int(was.quantity_pieces)
    after: dict[str, int] = {}
    names: dict[str, str] = {}
    for line in lines:
        after[line["productId"]] = after.get(line["productId"], 0) + int(line["pieces"])
        names[line["productId"]] = line["name"]
    up = [pid for pid, n in after.items() if n > before.get(pid, 0)]
    have = inv.sellable_pieces(db, [UUID(pid) for pid in up])
    for pid in up:
        free = max(0, have.get(UUID(pid), 0))
        if after[pid] > free:
            raise conflict("INSUFFICIENT_STOCK", f"Only {free} pieces of {names[pid]} are available; you asked for {after[pid]}")


def _plan_edit(db: Session, order_id: UUID, req) -> tuple[list[dict], dict]:
    """The lines after the edit and what changes, without writing anything. A line that stays keeps its own unit, pack size and agreed price. A new unit (cases or loose pieces) of a
    product already on the order takes that product's agreed price; only a product that was not on the order is priced today. Stock is checked for any product whose quantity goes up."""
    from app.services import orders as osvc
    require_flow(db)
    if not e1_installed(db):
        raise conflict("FEATURE_OFF", "Editing a submitted order is not available on this server yet")
    head = db.execute(text("select status, order_type, billing_rev, subtotal, notes from orders where id = :o"), {"o": order_id}).first()
    if head is None:
        raise not_found("Order")
    if head.order_type != "CUSTOMER_ORDER" or head.status != "SUBMITTED":
        raise conflict("NOT_EDITABLE", "Only an order waiting for approval can be changed")
    if head.billing_rev != req.expected_rev:
        raise conflict("STALE_REVISION", "This order was changed by someone else. Reload it and try again.")
    old = {r.id: r for r in db.execute(text("""select i.id, i.product_id, i.packaging_option_id, i.ordered_quantity, i.quantity_pieces, i.unit_price, i.line_total, i.product_name_snapshot as name,
                                             po.display_name as unit_name, po.unit_code, po.piece_quantity, po.active from order_items i join product_packaging_options po on po.id = i.packaging_option_id
                                             where i.order_id = :o order by i.id"""), {"o": order_id}).all()}
    kept = [i.item_id for i in req.items if i.item_id is not None]
    if len(set(kept)) != len(kept) or any(k not in old for k in kept):
        raise bad_request("LINE_NOT_ON_ORDER", "A line does not belong to this order")
    new = [i for i in req.items if i.item_id is None]
    have = {(old[k].product_id, old[k].packaging_option_id) for k in kept}
    keys = [(i.product_id, i.packaging_option_id) for i in new]
    if len(set(keys)) != len(keys) or have & set(keys):
        raise bad_request("DUPLICATE_LINE", "That product and unit is already on the order. Change its quantity instead")
    lines: list[dict] = []
    changes: list[dict] = []

    def change(kind: str, name: str, unit: str, before, after, price, total_before, total_after) -> None:
        changes.append({"kind": kind, "productName": name, "unitName": unit, "quantityBefore": before, "quantityAfter": after, "unitPrice": price, "lineTotalBefore": total_before, "lineTotalAfter": total_after})

    for i in req.items:
        if i.item_id is None:
            continue
        was = old[i.item_id]
        per = was.quantity_pieces // was.ordered_quantity
        line = {"itemId": str(was.id), "productId": str(was.product_id), "name": was.name, "quantity": i.quantity, "pieces": per * i.quantity, "lineTotal": None if was.line_total is None else str(was.line_total)}
        if i.quantity != was.ordered_quantity:
            if per != was.piece_quantity or not was.active:
                raise conflict("PACK_SIZE_CHANGED", f"The {was.unit_name} of {was.name} has changed since this order was placed. Keep the quantity, or remove the line and add it again at today's price.")
            if was.line_total is not None:
                amount = was.unit_price * line["pieces"] if was.unit_code == "PIECE" else was.line_total * i.quantity / was.ordered_quantity   # loose pieces: the agreed piece price, not a rounded line total multiplied up
                line["lineTotal"] = str(amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
            change("QUANTITY", was.name, was.unit_name, was.ordered_quantity, i.quantity, was.unit_price, was.line_total, None if line["lineTotal"] is None else Decimal(line["lineTotal"]))
        lines.append(line)
    for was in old.values():
        if was.id not in kept:
            change("REMOVED", was.name, was.unit_name, was.ordered_quantity, None, was.unit_price, was.line_total, None)
    agreed: dict[str, list] = {}   # every priced line the order had for a product, removed ones included: that is the price agreed with the shop
    for was in old.values():
        if was.unit_price is not None and was.line_total is not None:
            agreed.setdefault(str(was.product_id), []).append(was)
    for i in new:
        basis = agreed.get(str(i.product_id))
        line = osvc._price_lines(db, [i], customer=False, allow_unpriced=bool(basis))[0]
        if basis:
            case = next((w for w in basis if w.unit_code == "CASE"), None)
            sib = case or max(basis, key=lambda w: w.quantity_pieces)
            amount = sib.line_total * line["pieces"] / sib.quantity_pieces if case else sib.unit_price * line["pieces"]   # a case line divides exactly; otherwise the stored piece price
            line["unitPrice"], line["lineTotal"] = str(sib.unit_price), str(amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        unit = db.execute(text("select display_name from product_packaging_options where id = :i"), {"i": line["packagingOptionId"]}).scalar()
        change("ADDED", line["name"], unit, None, line["quantity"], None if line["unitPrice"] is None else Decimal(line["unitPrice"]), None, Decimal(line["lineTotal"]))
        changes[-1]["priceBasis"] = "AGREED" if basis else "CURRENT"
        lines.append(line)
    _check_edit_stock(db, old.values(), lines)
    after = sum((Decimal(line["lineTotal"]) for line in lines if line["lineTotal"] is not None), Decimal("0"))
    return lines, {"changes": changes, "subtotalBefore": head.subtotal, "subtotalAfter": after, "notesChanged": (req.notes or "").strip() != (head.notes or "")}


def edit_preview(db: Session, order_id: UUID, req) -> dict:
    return _plan_edit(db, order_id, req)[1]


def edit_submitted(db: Session, principal: Principal, order_id: UUID, req) -> dict:
    lines, _ = _plan_edit(db, order_id, req)
    _run(db, "select order_edit_lines(:o, cast(:l as jsonb), :n, :s, :r)", {"o": order_id, "l": json.dumps(lines), "n": req.notes, "s": req.staff_note, "r": req.expected_rev})
    return _after(db, principal, order_id)


def replace(db: Session, principal: Principal, order_id: UUID, reason: str) -> dict:
    """Correction after approval: the approved order is cancelled (its stock released) and a new SUBMITTED copy is created, linked to it. One transaction."""
    from app.services import orders as osvc
    require_flow(db)
    if not e1_installed(db):
        raise conflict("FEATURE_OFF", "Replacing an order is not available on this server yet")
    try:
        new_id = db.execute(text("select order_replace(:o, :r, :n)"), {"o": order_id, "r": reason, "n": osvc._next(db, "doc_order_seq", "ORD")}).scalar_one()
        audit(db, actor_id=principal.user_id, action="order.replaced", entity_type="order", entity_id=order_id, detail={"reason": reason, "replacementId": str(new_id)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e
    return _after(db, principal, new_id)


def approve(db: Session, principal: Principal, order_id: UUID, godown_id: UUID | None, note: str | None, discount) -> dict:
    """Approves a submitted order with its discount in ONE transaction: stock is reserved, the ordered quantities are taken as the prepared ones and the discount is confirmed, so the
    order is ready to invoice. Anything refused (stock, discount, permission) leaves the order exactly as it was. Office staff cannot set a discount themselves (W1): a percentage or
    amount they choose becomes a request for the administrator, and the order cannot be invoiced until it is decided."""
    from app.services import orders as osvc
    require_flow(db)
    head = db.execute(text("select status, order_type, order_number from orders where id = :o"), {"o": order_id}).first()
    if head is None:
        raise not_found("Order")
    if head.order_type != "CUSTOMER_ORDER" or head.status != "SUBMITTED":
        raise conflict("NOT_AWAITING_APPROVAL", "Only a submitted order can be approved")
    if discount is not None:
        _check_chosen_discount(discount.mode, discount.value)
    locking = e1_installed(db)
    pending = db.execute(text("select discount_type, discount_value from order_discount_requests where order_id = :o and status = 'PENDING'"), {"o": order_id}).first() if locking else None
    unpriced = osvc._price_pending_lines(db, order_id)
    if locking and unpriced:   # an approved order is locked, so it must be complete before approval
        db.commit()
        raise bad_request("NO_APPROVED_PRICE", "Some products on this order have no approved price yet. Approve their prices, then approve the order.")
    requested = None
    if discount is None:   # no choice sent: the customer's standing discount when there is one, otherwise none
        has_default = w1_installed(db) and db.execute(text("select default_discount_type from orders where id = :o"), {"o": order_id}).scalar() is not None
        discount = ApproveDiscount(mode="DEFAULT" if has_default else "NONE")
    custom = discount.mode in ("PERCENT", "FIXED")
    if locking and principal.role != "ADMIN" and w1_installed(db):
        if custom:   # the order stays submitted: the administrator approves it together with this discount
            try:
                requested = db.execute(text("select order_discount_propose(:o, :t, :v, :x)"), {"o": order_id, "t": discount.mode, "v": discount.value, "x": discount.reason}).scalar()
                db.commit()
            except DBAPIError as e:
                db.rollback()
                raise _error(e) from e
            _notify_safe(db, lambda: notifications.notify(db, notifications.admin_ids(db), title="Discount approval needed", body=f"Order {head.order_number}: office staff requested a discount.",
                                                          kind="DISCOUNT_REQUESTED", ref_type="order", ref_id=order_id, dedupe=f"discount-requested:{requested}"))
            return _after(db, principal, order_id)
        if pending is not None:
            raise conflict("DISCOUNT_WITH_ADMIN", "A discount on this order is waiting for the administrator")

    def rev() -> int:
        return db.execute(text("select billing_rev from orders where id = :o"), {"o": order_id}).scalar_one()

    def call(sql: str, **params):
        return db.execute(text(sql), {"o": order_id, **params}).scalar()

    try:
        call("select order_confirm(:o, :g)", g=godown_id)
        call("select order_prepare_start(:o)")
        call("select order_prepare_confirm(:o, :r)", r=rev())
        if discount.mode == "DEFAULT":
            call("select order_discount_apply_default(:o, :r)", r=rev())
        elif discount.mode != "NONE" and principal.role != "ADMIN" and w1_installed(db):
            requested = call("select order_discount_request(:o, :t, :v, :x, :r)", t=discount.mode, v=discount.value, x=discount.reason, r=rev())
        else:
            call("select order_discount_set(:o, :t, :v, :x, :r)", t=discount.mode, v=discount.value, x=discount.reason, r=rev())
            call("select order_discount_confirm(:o, :r)", r=rev())
        if locking:
            if pending is not None:
                same = custom and pending[0] == discount.mode and pending[1] == discount.value
                call("select order_discount_proposal_close(:o, :s, :n)", s="APPROVED" if same else "SUPERSEDED", n=None if same else "approved with a different discount")
        audit(db, actor_id=principal.user_id, action="order.confirmed", entity_type="order", entity_id=order_id,
              detail={"note": (note or "").strip() or None, "godownId": str(godown_id) if godown_id else None, "discount": discount.mode})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise _error(e) from e
    events.order_decided(db, principal.user_id, order_id, True)
    if requested:
        _notify_safe(db, lambda: notifications.notify(db, notifications.admin_ids(db), title="Discount approval needed", body=f"Order {head.order_number}: office staff requested a discount.",
                                                      kind="DISCOUNT_REQUESTED", ref_type="order", ref_id=order_id, dedupe=f"discount-requested:{requested}"))
    return _after(db, principal, order_id)


# ---- R5 support: an invoice generated from an order is changed only through Order Preparation ----------------------------------------------------------------------

def invoice_is_order_controlled(db: Session, invoice_id: UUID) -> bool:
    if not installed(db):
        return False
    return bool(db.execute(text("select exists (select 1 from order_billing_internal where invoice_id = :i)"), {"i": invoice_id}).scalar())


def refuse_if_order_controlled(db: Session, invoice_id: UUID) -> None:
    if e1_installed(db) and db.execute(text("select exists (select 1 from invoices i join orders o on o.id = i.order_id where i.id = :i and o.locked_at is not null)"), {"i": invoice_id}).scalar():
        raise conflict("ORDER_APPROVED", "This invoice follows an approved order, so its products, quantities and discount cannot be changed.")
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
    early = db.execute(text("select o.id, o.status from order_discount_requests r join orders o on o.id = r.order_id where r.id = :r and r.status = 'PENDING'"), {"r": request_id}).first()
    if early is not None and early.status == "SUBMITTED" and e1_installed(db):
        if approve:
            raise conflict("APPROVE_THE_ORDER", "This order is still waiting for approval. Open it and approve it with the discount")
        if not (note or "").strip() or len(note.strip()) < 3:
            raise bad_request("REASON_REQUIRED", "Give a reason for rejecting the discount")
        _run(db, "select order_discount_proposal_close(:o, 'REJECTED', :n)", {"o": early.id, "n": note})
        result = "REJECTED"
    else:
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


def _history(db: Session, order_id) -> list[dict]:
    """Every edit made before approval, with the lines removed or changed exactly as they were."""
    out = []
    for h in db.execute(text("select order_edit_history(:o)"), {"o": order_id}).scalar() or []:
        d = h["detail"] or {}
        after = {line["id"]: line for line in d.get("after") or []}
        before = {line["id"]: line for line in d.get("before") or []}

        def text_of(line) -> str:
            price = "price not set" if line["unit_price"] is None else f'₹{Decimal(str(line["unit_price"])):.2f} a piece'
            return f'{line["product_name_snapshot"]}: {line["ordered_quantity"]} unit(s), {line["quantity_pieces"]} pieces, {price}'

        entries = [f"Removed {text_of(v)}" for k, v in before.items() if k not in after]
        entries += [f'Changed {v["product_name_snapshot"]}: {v["ordered_quantity"]} to {after[k]["ordered_quantity"]} unit(s)' for k, v in before.items() if k in after and after[k]["ordered_quantity"] != v["ordered_quantity"]]
        entries += [f"Added {text_of(v)}" for k, v in after.items() if k not in before]
        out.append({"at": h["at"], "by": h["by"], "totalBefore": d.get("totalBefore"), "totalAfter": d.get("totalAfter"), "entries": entries})
    return out


def invoice_approved_without_preparation(db: Session, order_id: UUID) -> bool:
    return e1_installed(db) and bool(db.execute(text("select locked_at is not null and preparation_status is null from orders where id = :o"), {"o": order_id}).scalar())
