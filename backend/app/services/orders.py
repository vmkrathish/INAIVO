"""Customer orders, salesman field sales, reservations, fulfilment and invoices.

The stock rules live in the database (migration 0013): this module prices lines from APPROVED prices only, validates the request, calls the SECURITY DEFINER
functions (order_confirm / order_cancel / order_fulfil / sale_post / order_invoice) and reads the results back. Nothing here writes the ledger directly.
  * a customer order reserves from the godown when the office CONFIRMS it, and deducts from the godown (or a vehicle) once, at delivery;
  * a salesman sale deducts at once from the salesman's own active vehicle;
  * every posting call carries an idempotency key, so a retry can never deduct twice;
  * invoices never touch stock, and refuse while tax rules are not configured (no HSN/GST is invented).
"""
from decimal import Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core import quantity as qty
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.domain.packaging import line_amount_decimal, piece_price
from app.security.principal import Principal
from app.services import inventory as inv
from app.services import order_prep
from app.services.inventory import _next, translate
from app.services.payments import modes_of
import json


def _customer_id(db: Session, principal: Principal) -> UUID:
    row = db.execute(text("select id, status from customers where user_id = :u"), {"u": principal.user_id}).first()
    if row is None:
        raise forbidden("Only customer accounts can place orders")
    if row[1] != "ACTIVE":
        raise forbidden("Your customer account is not active")
    return row[0]


# ---- pricing from approved prices only ---------------------------------------------------------------------------------------------------------------------

def _price_lines(db: Session, items, *, customer: bool, allow_unpriced: bool = False) -> list[dict]:
    out = []
    for it in items:
        p = db.execute(text("select id, name, product_code, status::text as status from products where id = :p"), {"p": it.product_id}).mappings().first()
        if p is None or p["status"] != "APPROVED":
            raise bad_request("PRODUCT_NOT_AVAILABLE", "One of the products is not available")
        opt = db.execute(text("""select id, display_name, piece_quantity, customer_order_allowed, office_order_allowed from product_packaging_options
                                 where id = :o and product_id = :p and active"""), {"o": it.packaging_option_id, "p": it.product_id}).mappings().first()
        if opt is None:
            raise bad_request("UNIT_NOT_AVAILABLE", f"That unit is not available for {p['name']}")
        if not (opt["customer_order_allowed"] if customer else opt["office_order_allowed"]):
            raise bad_request("UNIT_NOT_ALLOWED", f"{p['name']} cannot be ordered in {opt['display_name']}")
        case = db.execute(text("select piece_quantity from product_packaging_options where product_id = :p and unit_code = 'CASE' and active"), {"p": it.product_id}).scalar()
        price = db.execute(text("""select full_case_price from product_prices where product_id = :p and approval_status = 'APPROVED' and effective_from <= now()
                                   and (effective_to is null or effective_to > now()) order by effective_from desc limit 1"""), {"p": it.product_id}).scalar()
        if not case or (price is None and not allow_unpriced):
            raise bad_request("NO_APPROVED_PRICE", f"{p['name']} has no approved price yet, so it cannot be sold")
        pieces = it.quantity * int(opt["piece_quantity"])
        if price is None:   # a customer's request for a product the agency has not priced yet: the line is kept with no price, the agency prices it when it confirms the order
            out.append({"productId": str(it.product_id), "packagingOptionId": str(it.packaging_option_id), "quantity": it.quantity, "pieces": pieces,
                        "unitPrice": None, "lineTotal": None, "name": p["name"], "code": p["product_code"]})
            continue
        out.append({"productId": str(it.product_id), "packagingOptionId": str(it.packaging_option_id), "quantity": it.quantity, "pieces": pieces,
                    "unitPrice": str(piece_price(price, int(case))), "lineTotal": str(line_amount_decimal(price, int(case), pieces)), "name": p["name"], "code": p["product_code"]})
    return out


def _totals(lines: list[dict]) -> Decimal:
    return sum((Decimal(line["lineTotal"]) for line in lines if line["lineTotal"] is not None), Decimal("0"))


def _price_pending_lines(db: Session, order_id: UUID) -> int:
    """Gives every order line that was placed without a price the agency's CURRENT approved price (never a price copied from another product), then re-totals the order.
    Returns how many lines still have no approved price. Lines that already have a price are never touched."""
    pending = db.execute(text("""select i.id, i.product_id, i.quantity_pieces,
        (select o.piece_quantity from product_packaging_options o where o.product_id = i.product_id and o.unit_code = 'CASE' and o.active) as case_pieces,
        (select pp.full_case_price from product_prices pp where pp.product_id = i.product_id and pp.approval_status = 'APPROVED' and pp.effective_from <= now()
            and (pp.effective_to is null or pp.effective_to > now()) order by pp.effective_from desc limit 1) as case_price
        from order_items i where i.order_id = :o and i.unit_price is null"""), {"o": order_id}).mappings().all()
    if not pending:
        return 0
    left = 0
    for r in pending:
        if r["case_price"] is None or not r["case_pieces"]:
            left += 1
            continue
        db.execute(text("update order_items set unit_price = :u, line_total = :t where id = :i and unit_price is null"),
                   {"u": str(piece_price(r["case_price"], int(r["case_pieces"]))), "t": str(line_amount_decimal(r["case_price"], int(r["case_pieces"]), int(r["quantity_pieces"]))), "i": r["id"]})
    db.execute(text("""update orders set subtotal = coalesce((select sum(line_total) from order_items where order_id = :o), 0),
                       grand_total = coalesce((select sum(line_total) from order_items where order_id = :o), 0) where id = :o"""), {"o": order_id})
    return left


# ---- reading --------------------------------------------------------------------------------------------------------------------------------------------

_LIST_SQL = """
select o.id, o.order_number, o.order_type, o.status, o.order_date, o.grand_total, o.customer_id, c.shop_name, o.salesman_id, su.full_name as salesman_name,
       (select count(*) from order_items i where i.order_id = o.id) as line_count,
       (select coalesce(sum(i.quantity_pieces), 0)::bigint from order_items i where i.order_id = o.id) as pieces,
       (select coalesce(sum(i.fulfilled_pieces), 0)::bigint from order_items i where i.order_id = o.id) as fulfilled_pieces,
       (select count(*) from order_items i where i.order_id = o.id and i.unit_price is null) as unpriced_lines,
       (select coalesce(sum(x.quantity_pieces / cs.piece_quantity), 0)::bigint from order_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.order_id = o.id) as cases,
       (select coalesce(sum(case when cs.piece_quantity is null then x.quantity_pieces else x.quantity_pieces % cs.piece_quantity end), 0)::bigint from order_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.order_id = o.id) as loose_pieces,
       (select coalesce(sum(x.fulfilled_pieces / cs.piece_quantity), 0)::bigint from order_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.order_id = o.id) as fulfilled_cases,
       (select coalesce(sum(case when cs.piece_quantity is null then x.fulfilled_pieces else x.fulfilled_pieces % cs.piece_quantity end), 0)::bigint from order_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.order_id = o.id) as fulfilled_loose_pieces,
       inv.invoice_number, inv.status as invoice_status,
       case when inv.invoice_id is null or inv.status = 'DRAFT' then 'NOT_INVOICED'
            else (select case when ps.paid_total >= iv.grand_total then 'PAID' when ps.paid_total > 0 then 'PARTIALLY_PAID'
                              when ps.pending_on_invoice > 0 or invoice_has_pending_payment(ps.invoice_id) then 'PENDING_VERIFICATION' else 'UNPAID' end
                    from v_invoice_payment_summary ps join invoices i2 on i2.id = ps.invoice_id join invoice_versions iv on iv.id = i2.current_version_id where ps.invoice_id = inv.invoice_id) end as payment_status,
       c.customer_code, o.created_by, cb.full_name as created_by_name,
       (select r.route_name from routes r where r.id = c.route_id) as route_name
from orders o left join users cb on cb.id = o.created_by left join lateral (select v.id as invoice_id, v.invoice_number, v.status from invoices v where v.order_id = o.id and v.status <> 'CANCELLED' limit 1) inv on true left join customers c on c.id = o.customer_id left join users su on su.id = o.salesman_id
"""


def _attach_delivery(db: Session, rows: list[dict]) -> list[dict]:
    """The order's physical delivery state, read from the delivery records (the single source of truth for what reached the door).
    order_items.fulfilled_pieces only says the office RELEASED stock (order_fulfil); a salesman's delivery attempts live in delivery_items. Orders used to show the former as
    "delivered", so an order could read 100/100 while its delivery was still out at 0/100. delivery_progress is None when the order has no live delivery (or the caller may not read it:
    row-level security shows a salesman only his own deliveries), and clients then keep showing the released quantity. A redelivery carries only what was not delivered before, so summing
    over the chain counts each piece once; cancelled deliveries are ignored. Payment status is derived elsewhere and is untouched."""
    for r in rows:
        r["delivery_progress"] = None
    if not rows or not bool(db.execute(text("select to_regclass('public.deliveries') is not null and to_regclass('public.delivery_items') is not null")).scalar()):
        return rows
    got = {x[0]: x for x in db.execute(text("""
        select d.order_id, (array_agg(d.status order by d.created_at desc, d.id))[1], (array_agg(d.id order by d.created_at desc, d.id))[1],
               (array_agg(d.delivery_number order by d.created_at desc, d.id))[1],
               coalesce(sum((select coalesce(sum(i.delivered_quantity_pieces), 0) from delivery_items i where i.delivery_id = d.id)), 0)::bigint
        from deliveries d where d.order_id = any(cast(:i as uuid[])) and d.status <> 'CANCELLED' group by d.order_id"""), {"i": [r["id"] for r in rows]}).all()}
    for r in rows:
        g = got.get(r["id"])
        if g is not None:
            r["delivery_progress"] = {"status": g[1], "delivery_id": g[2], "delivery_number": g[3], "delivered_pieces": int(g[4])}
    return rows


# payment_status (read-only, derived on every read, never stored): the order's single live invoice against the ledger's CONFIRMED allocations (v_invoice_payment_summary.paid_total).
#   NOT_INVOICED = no live invoice (or only a DRAFT); PAID = confirmed >= the invoice total; PARTIALLY_PAID = some confirmed; PENDING_VERIFICATION = nothing confirmed yet but a payment is PENDING
#   (e.g. a salesman-recorded UPI payment awaiting verification: never counted as paid); UNPAID = otherwise. Customers cannot read PENDING payment rows, so the flag comes from
#   invoice_has_pending_payment() (proposed D2): a security-definer boolean, scoped to the caller's own invoices, exposing nothing else. No OVERDUE: the data model has no due-date rule.
_DELIVERY_SQL = {   # the delivery state of an ORDER, derived from its status; dispatch-level states (out for delivery, failed) join in with the route-dispatch phase
    "NOT_DISPATCHED": "o.status in ('SUBMITTED', 'CONFIRMED', 'INVOICED')",
    "PARTIALLY_DELIVERED": "o.status = 'PARTIALLY_DELIVERED'",
    "DELIVERED": "o.status = 'DELIVERED' and not exists (select 1 from deliveries dl where dl.order_id = o.id and dl.status not in ('DELIVERED', 'CANCELLED'))",   # a dispatch releases the stock; delivered means it reached the shop
    "CANCELLED": "o.status in ('CANCELLED', 'REJECTED')",
}
_INVOICE_SQL = {   # exists / does not exist, by the state of the (single) live invoice linked to the order
    "NONE": "not exists (select 1 from invoices v where v.order_id = o.id and v.status <> 'CANCELLED')",
    "DRAFT": "exists (select 1 from invoices v where v.order_id = o.id and v.status = 'DRAFT')",
    "ISSUED": "exists (select 1 from invoices v where v.order_id = o.id and v.status not in ('DRAFT', 'CANCELLED'))",
}


def _attach_schedule(db: Session, rows: list[dict]) -> None:
    """The Order Schedule's staff-only columns: who to call, what was ordered, who approved it and when."""
    ids = [r["id"] for r in rows]
    if not ids:
        return
    head = {x[0]: x for x in db.execute(text("""select o.id, c.phone, o.confirmed_at, u.full_name from orders o left join customers c on c.id = o.customer_id
                                                left join users u on u.id = o.confirmed_by where o.id = any(cast(:i as uuid[]))"""), {"i": ids}).all()}
    what: dict = {}
    for oid, name, qty, unit in db.execute(text("""select i.order_id, i.product_name_snapshot, i.ordered_quantity, po.display_name from order_items i
                                                   join product_packaging_options po on po.id = i.packaging_option_id where i.order_id = any(cast(:i as uuid[])) order by i.product_name_snapshot, i.id"""), {"i": ids}).all():
        what.setdefault(oid, []).append(f"{name}: {qty} × {unit}")
    for r in rows:
        x = head.get(r["id"])
        r["customer_phone"], r["confirmed_at"], r["confirmed_by_name"] = (x[1], x[2], x[3]) if x else (None, None, None)
        r["item_summary"] = what.get(r["id"], [])


def _discount_status_sql(db: Session) -> dict[str, str] | None:
    """Discount approval status filters exist only once W1 is installed; before that the filter is refused rather than silently ignored."""
    if not bool(db.execute(text("select to_regclass('public.order_discount_requests') is not null")).scalar()):
        return None
    return {
        "PENDING_ADMIN_APPROVAL": "exists (select 1 from order_discount_requests q where q.order_id = o.id and q.status = 'PENDING')",
        "APPROVED": "o.discount_confirmed_rev is not null and o.discount_confirmed_rev = o.billing_rev and o.discount_type is not null",
        "REJECTED": "exists (select 1 from order_discount_requests q where q.order_id = o.id and q.status = 'REJECTED' and not exists (select 1 from order_discount_requests q2 where q2.order_id = o.id and q2.status in ('PENDING', 'APPROVED') and q2.created_at > q.created_at))",
        "NONE": "o.discount_type is null and not exists (select 1 from order_discount_requests q where q.order_id = o.id and q.status = 'PENDING')",
    }


def list_orders(db: Session, principal: Principal | None = None, *, status: str | None, order_type: str | None, search: str | None, customer_id: UUID | None, limit: int, offset: int,
                order_number: str | None = None, customer_code: str | None = None, shop: str | None = None, route_id: UUID | None = None, date_from=None, date_to=None,
                origin: str | None = None, created_by: UUID | None = None, preparation_status: str | None = None, discount_status: str | None = None,
                invoice_status: str | None = None, delivery_status: str | None = None) -> dict:
    if principal is not None and not principal.is_staff and (created_by or origin or preparation_status or discount_status):
        raise forbidden("These filters are for office staff and administrators")      # internal information (who created it, its preparation and discount handling) is not inferable by filtering
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("o.status = :st")
        p["st"] = status
    if order_type:
        where.append("o.order_type = :ot")
        p["ot"] = order_type
    if customer_id:
        where.append("o.customer_id = :cu")
        p["cu"] = customer_id
    if search and search.strip():
        where.append("(o.order_number ilike :q or c.shop_name ilike :q or c.customer_code ilike :q or c.owner_name ilike :q or c.phone ilike :q)")
        p["q"] = f"%{search.strip()}%"
    if order_number and order_number.strip():
        where.append("o.order_number ilike :onum")
        p["onum"] = f"%{order_number.strip()}%"
    if customer_code and customer_code.strip():
        where.append("c.customer_code ilike :ccode")
        p["ccode"] = f"%{customer_code.strip()}%"
    if shop and shop.strip():
        where.append("c.shop_name ilike :shop")
        p["shop"] = f"%{shop.strip()}%"
    if route_id:
        where.append("(c.route_id = :rt or exists (select 1 from customer_route_assignments a where a.customer_id = c.id and a.route_id = :rt "
                     "and a.effective_from <= current_date and (a.effective_to is null or a.effective_to >= current_date)))")
        p["rt"] = route_id
    if date_from and date_to and date_from > date_to:
        raise bad_request("BAD_DATE_RANGE", "The start date is after the end date")
    if date_from:       # whole business days in Asia/Kolkata: [start of the first day, start of the day after the last day); order_date is a timestamptz and the database runs in UTC
        where.append("o.order_date >= (cast(:d1 as timestamp) at time zone 'Asia/Kolkata')")
        p["d1"] = date_from
    if date_to:
        where.append("o.order_date < ((cast(:d2 as timestamp) + interval '1 day') at time zone 'Asia/Kolkata')")
        p["d2"] = date_to
    if created_by:
        where.append("o.created_by = :cb")
        p["cb"] = created_by
    if (origin or preparation_status or discount_status) and not order_prep.installed(db):
        raise conflict("FILTER_UNAVAILABLE", "This filter is not available yet")
    if origin:
        where.append("o.origin = :org")
        p["org"] = origin
    if preparation_status == "NOT_STARTED":
        where.append("o.preparation_status is null")
    elif preparation_status:
        where.append("o.preparation_status = :ps")
        p["ps"] = preparation_status
    if discount_status:
        table = _discount_status_sql(db)
        if table is None:
            raise conflict("FILTER_UNAVAILABLE", "This filter is not available yet")
        where.append(table[discount_status])
    if invoice_status:
        where.append(_INVOICE_SQL[invoice_status])
    if delivery_status:
        where.append(_DELIVERY_SQL[delivery_status])
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from orders o left join customers c on c.id = o.customer_id" + w), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(_LIST_SQL + w + " order by o.order_date desc, o.order_number desc limit :lim offset :off"), p).mappings()]
    if principal is not None and principal.is_staff:
        _attach_schedule(db, rows)
    return {"items": _attach_delivery(db, order_prep.decorate_list(db, rows, money=principal is not None and principal.role != "SALESMAN")), "total": total}


def get_order(db: Session, principal: Principal, order_id: UUID) -> dict:
    head = db.execute(text(_LIST_SQL.replace("select o.id,", "select o.notes, o.confirmed_at, o.cancelled_at, o.cancel_reason, sl.name as source_location, o.id,")
                           .replace("from orders o left join users cb", "from orders o left join stock_locations sl on sl.id = o.source_location_id left join users cb") + " where o.id = :i"),
                      {"i": order_id}).mappings().first()
    if head is None:
        raise not_found("Order")
    items = [dict(r) for r in db.execute(text("""
        select i.id, i.product_id, i.product_code_snapshot as product_code, i.product_name_snapshot as product_name, i.packaging_option_id, po.display_name as unit_name, (i.quantity_pieces / i.ordered_quantity)::int as unit_pieces, (select cs.piece_quantity from product_packaging_options cs where cs.product_id = i.product_id and cs.unit_code = 'CASE' and cs.active) as case_pieces, i.ordered_quantity, i.quantity_pieces,
               i.fulfilled_pieces, i.unit_price, i.line_total, r.reserved_pieces, r.consumed_pieces, r.released_pieces, r.status as reservation_status
        from order_items i join product_packaging_options po on po.id = i.packaging_option_id left join stock_reservations r on r.order_item_id = i.id
        where i.order_id = :i order by i.product_name_snapshot, i.id"""), {"i": order_id}).mappings()]
    staff = principal.is_staff
    if not staff:   # customers and salesmen never see reservation internals
        for it in items:
            for k in ("reserved_pieces", "consumed_pieces", "released_pieces", "reservation_status"):
                it.pop(k, None)
    fulfilments = [dict(r) for r in db.execute(text("""
        select f.id, f.created_at, f.source_type, case when :staff then sl.name end as source_location, u.full_name as created_by_name,
               (select coalesce(sum(x.pieces), 0)::bigint from order_fulfilment_items x where x.fulfilment_id = f.id) as pieces
        from order_fulfilments f join stock_locations sl on sl.id = f.source_location_id join users u on u.id = f.created_by where f.order_id = :i order by f.created_at"""),
                                    {"i": order_id, "staff": staff}).mappings()]
    invoice = db.execute(text("select id, invoice_number, status, invoice_date from invoices where order_id = :i and status <> 'CANCELLED'"), {"i": order_id}).mappings().first()
    events = []
    if staff:
        events = [dict(r) for r in db.execute(text("""
            select e.id, e.created_at, e.event, e.pieces, e.note, p.name as product_name, u.full_name as created_by_name
            from stock_reservation_events e join stock_reservations r on r.id = e.reservation_id join products p on p.id = r.product_id join users u on u.id = e.created_by
            where e.order_id = :i order by e.created_at, e.id"""), {"i": order_id}).mappings()]
    detail = {**dict(head), "items": items, "fulfilments": fulfilments, "invoice": {**invoice, "paid_by": modes_of(db, [invoice["id"]]).get(invoice["id"])} if invoice else None, "reservation_events": events}
    if staff:
        detail["customer_phone"] = db.execute(text("select c.phone from orders o join customers c on c.id = o.customer_id where o.id = :i"), {"i": order_id}).scalar()
    _attach_delivery(db, [detail])
    return order_prep.decorate(db, principal, detail)


def list_reservations(db: Session, *, status: str | None, product_id: UUID | None, order_id: UUID | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    for col, key, val in (("r.status", "st", status), ("r.product_id", "pr", product_id), ("r.order_id", "od", order_id)):
        if val:
            where.append(f"{col} = :{key}")
            p[key] = val
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from stock_reservations r" + w), p).scalar_one()
    rows = [dict(r) for r in db.execute(text("""
        select r.id, r.order_id, o.order_number, c.shop_name, r.product_id, pr.product_code, pr.name as product_name, l.name as location, r.reserved_pieces, r.consumed_pieces, r.released_pieces,
               r.reserved_pieces - r.consumed_pieces - r.released_pieces as active_pieces, r.status, r.created_at
        from stock_reservations r join orders o on o.id = r.order_id join products pr on pr.id = r.product_id join stock_locations l on l.id = r.stock_location_id
        left join customers c on c.id = o.customer_id""" + w + " order by r.created_at desc, r.id limit :lim offset :off"), p).mappings()]
    inv.with_case_size(db, rows)
    return {"items": rows, "total": total}


# ---- catalogue for ordering and selling ---------------------------------------------------------------------------------------------------------------------

def _vehicle_location(db: Session, vehicle_id: UUID | None = None) -> UUID | None:
    """The stock place of the salesman's vehicle: the one he chose (None when it is not his), else the first of his vehicles."""
    return db.execute(text("""select sl.id from stock_locations sl join vehicles v on v.id = sl.vehicle_id where sl.location_type = 'VEHICLE' and sl.active and v.active
                              and app_salesman_has_location(sl.id) and (cast(:v as uuid) is null or v.id = cast(:v as uuid))
                              order by v.vehicle_name, v.registration_number limit 1"""), {"v": vehicle_id}).scalar()


def order_catalogue(db: Session, principal: Principal, *, search: str | None, in_stock_only: bool, limit: int, offset: int = 0) -> list[dict]:
    customer = principal.role == "CUSTOMER"
    q = f"%{search.strip()}%" if search and search.strip() else None
    prods = [dict(r) for r in db.execute(text("""
        select p.id, p.product_code, p.name, p.image_file_id, br.name as brand, p.brand_id, p.category_id, cg.name as category
        from products p left join brands br on br.id = p.brand_id left join categories cg on cg.id = p.category_id
        where p.status = 'APPROVED' and (cast(:q as text) is null or p.name ilike cast(:q as text) or p.product_code ilike cast(:q as text) or br.name ilike cast(:q as text))
        order by p.name, p.id limit :lim offset :off"""), {"q": q, "lim": limit, "off": offset}).mappings()]
    ids = [r["id"] for r in prods]
    if not ids:
        return []
    units = db.execute(text("""select id, product_id, unit_code, display_name, piece_quantity, customer_order_allowed, office_order_allowed from product_packaging_options
                               where active and product_id = any(cast(:ids as uuid[])) order by piece_quantity desc"""), {"ids": ids}).mappings().all()
    prices = {r[0]: r[1] for r in db.execute(text("""select distinct on (product_id) product_id, full_case_price from product_prices where approval_status = 'APPROVED' and effective_from <= now()
                                                     and (effective_to is null or effective_to > now()) and product_id = any(cast(:ids as uuid[])) order by product_id, effective_from desc"""), {"ids": ids}).all()}
    # The figure an ORDER is checked against is godown stock that is not already promised (inventory_availability: physical GODOWN stock minus ACTIVE reservations), the same
    # for every role, because place_order / place_for_customer validate against exactly this. Vehicle stock is a different thing (direct sales) and is only added for the sale screen.
    avail = {a["product_id"]: a for a in db.execute(text("select product_id, physical_pieces, reserved_pieces, available_pieces from inventory_availability(cast(:ids as uuid[]))"), {"ids": ids}).mappings()}
    status = {pid: "AVAILABLE" if int(a["available_pieces"]) > 0 else "OUT_OF_STOCK" for pid, a in avail.items()}
    orderable = {pid: int(a["available_pieces"]) for pid, a in avail.items()}
    on_vehicle: dict = {}
    if not customer:
        loc = _vehicle_location(db)
        if loc:
            on_vehicle = {r[0]: int(r[1]) for r in db.execute(text("select product_id, quantity_pieces from stock_balances where stock_location_id = :l"), {"l": loc}).all()}
    out = []
    for r in prods:
        mine = [u for u in units if u["product_id"] == r["id"] and (u["customer_order_allowed"] if customer else u["office_order_allowed"])]
        case = next((u for u in units if u["product_id"] == r["id"] and u["unit_code"] == "CASE"), None)
        price = prices.get(r["id"])
        priced = price is not None and case is not None
        row = {"product_id": r["id"], "product_code": r["product_code"], "name": r["name"], "brand": r["brand"], "image_file_id": r["image_file_id"], "priced": priced,
               "brand_id": r["brand_id"], "category_id": r["category_id"], "category": r["category"],
               "case_pieces": int(case["piece_quantity"]) if case else None, "case_label": case["display_name"] if case else None,
               "units": [{"id": u["id"], "unit_code": u["unit_code"], "display_name": u["display_name"], "piece_quantity": int(u["piece_quantity"]),
                          "unit_price": str(line_amount_decimal(price, int(case["piece_quantity"]), int(u["piece_quantity"]))) if priced else None} for u in mine]}
        row["availability"] = status.get(r["id"], "OUT_OF_STOCK")
        row["orderable_pieces"] = max(0, int(orderable.get(r["id"], 0)))   # early feedback only; the order endpoints re-check. Nothing is reserved by showing it.
        if not customer:
            row["on_vehicle_pieces"] = on_vehicle.get(r["id"], 0)             # kept for the direct-sale screen; NOT the figure for orders
            if principal.role in ("ADMIN", "OFFICE_STAFF"):                    # the breakdown behind "available" is for the people who manage stock, not for salesmen or shops
                a = avail.get(r["id"])
                row["godown_physical_pieces"] = int(a["physical_pieces"]) if a else 0
                row["godown_reserved_pieces"] = int(a["reserved_pieces"]) if a else 0
        if not mine:
            continue
        if not customer and in_stock_only and row["on_vehicle_pieces"] <= 0:
            continue
        out.append(row)
    return out


# ---- customer orders ----------------------------------------------------------------------------------------------------------------------------------------

def replay_of(db: Session, principal: Principal, key: str, customer_id, items, notes) -> UUID | None:
    """Idempotency for every order-creating call. Takes a transaction lock on (user, key), so two identical requests that arrive together run one after the other
    and the second sees the first's committed order. Returns that order's id when the SAME request is sent again (the caller answers 200, nothing is created or
    deducted twice), None when the key is new, and raises 409 when the key is reused for a DIFFERENT request (other shop, products, units, quantities or note)."""
    db.execute(text("select pg_advisory_xact_lock(hashtextextended(:k, 0))"), {"k": f"{principal.user_id}:{key}"})
    ex = db.execute(text("select id, customer_id, notes from orders where created_by = :u and client_key = :k"), {"u": principal.user_id, "k": key}).mappings().first()
    if ex is None:
        return None
    have = {(r[0], r[1], int(r[2])) for r in db.execute(text("select product_id::text, packaging_option_id::text, ordered_quantity from order_items where order_id = :o"), {"o": ex["id"]})}
    want = {(str(i.product_id), str(i.packaging_option_id), int(i.quantity)) for i in items}
    note = lambda v: (v or "").strip() or None   # noqa: E731
    if have != want or (customer_id is not None and str(ex["customer_id"]) != str(customer_id)) or note(ex["notes"]) != note(notes):
        raise conflict("IDEMPOTENCY_KEY_REUSED", "This Idempotency-Key was already used for a different request. Send a new key for a new order.")
    return ex["id"]


def place_order(db: Session, principal: Principal, req, key: str) -> tuple[dict, bool]:
    cid = _customer_id(db, principal)
    existing = replay_of(db, principal, key, cid, req.items, req.notes)
    if existing:
        return get_order(db, principal, existing), True
    lines = _price_lines(db, req.items, customer=True, allow_unpriced=True)
    ids = list({UUID(line["productId"]) for line in lines})
    sellable = inv.sellable_pieces(db, ids)
    asked: dict[str, int] = {}
    for line in lines:                         # a case line and a loose-piece line of the same product are added together
        asked[line["productId"]] = asked.get(line["productId"], 0) + int(line["pieces"])
    for line in lines:
        have = sellable.get(UUID(line["productId"]), 0)
        if have <= 0:
            raise conflict("OUT_OF_STOCK", f"{line['name']} is out of stock right now")
        if asked[line["productId"]] > have:   # authoritative check: the screen only gives early feedback. Nothing is deducted or reserved here.
            raise conflict("INSUFFICIENT_STOCK", f"Only {have} pieces of {line['name']} are available; you asked for {asked[line['productId']]}")
    sub = _totals(lines)
    try:
        oid = db.execute(text("""insert into orders (order_number, customer_id, status, subtotal, grand_total, notes, created_by, client_key)
                                 values (:n, :c, 'SUBMITTED', :s, :s, :notes, :u, :k) returning id"""),
                         {"n": _next(db, "doc_order_seq", "ORD"), "c": cid, "s": sub, "notes": (req.notes or "").strip() or None, "u": principal.user_id, "k": key}).scalar_one()
        for line in lines:
            db.execute(text("""insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot)
                               values (:o, :p, :po, :q, :pc, :up, :lt, :n, :c)"""),
                       {"o": oid, "p": line["productId"], "po": line["packagingOptionId"], "q": line["quantity"], "pc": line["pieces"], "up": line["unitPrice"], "lt": line["lineTotal"],
                        "n": line["name"], "c": line["code"]})
        audit(db, actor_id=principal.user_id, action="order.placed", entity_type="order", entity_id=oid, detail={"lines": len(lines), "total": str(sub)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        again = db.execute(text("select id from orders where created_by = :u and client_key = :k"), {"u": principal.user_id, "k": key}).scalar()
        if again:   # the same request arrived twice at once: return the first, create nothing
            return get_order(db, principal, again), True
        raise translate(e) from e
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    events.order_placed(db, principal.user_id, oid)
    return get_order(db, principal, oid), False


def _call(db: Session, principal: Principal, sql: str, params: dict, *, action: str, order_id: UUID | None, detail: dict | None = None):
    try:
        result = db.execute(text(sql), params).scalar()
        audit(db, actor_id=principal.user_id, action=action, entity_type="order", entity_id=order_id, detail=detail or {})
        db.commit()
        return result
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e


def cancel_order(db: Session, principal: Principal, order_id: UUID, reason: str | None) -> dict:
    """Cancel an order. Any unissued DRAFT invoice linked to it is cancelled in the SAME transaction (the record stays, status CANCELLED, audited); an issued invoice is never
    touched: an order that already has one is refused, so the order and its invoices can never disagree."""
    why = (reason or "").strip() or None
    try:
        # lock the order's invoices first (the same order invoice_issue_draft takes its locks in), then look at them
        invs = db.execute(text("select id, status from invoices where order_id = :o and status in ('DRAFT', 'ISSUED') order by id for update"), {"o": order_id}).all()
        if any(r[1] == "ISSUED" for r in invs):
            db.rollback()
            raise conflict("ORDER_HAS_ISSUED_INVOICE", "This order already has an issued invoice, so it cannot be cancelled. Cancel or correct the invoice first.")
        drafts = [r[0] for r in invs]
        for inv_id in drafts:
            db.execute(text("select invoice_cancel(:i, :r)"), {"i": inv_id, "r": "Order cancelled" + (f": {why}" if why else "")})
            audit(db, actor_id=principal.user_id, action="invoice.cancelled", entity_type="invoice", entity_id=inv_id, detail={"reason": "order cancelled", "orderId": str(order_id), "draft": True})
        result = db.execute(text("select order_cancel(:o, :r)"), {"o": order_id, "r": why}).scalar()   # noqa: F841
        audit(db, actor_id=principal.user_id, action="order.cancelled", entity_type="order", entity_id=order_id,
              detail={"reason": reason, "cancelledDraftInvoices": [str(i) for i in drafts]})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    events.order_cancelled(db, principal.user_id, order_id)
    return get_order(db, principal, order_id)


def confirm_order(db: Session, principal: Principal, order_id: UUID, godown_id: UUID | None, note: str | None = None) -> dict:
    unpriced = _price_pending_lines(db, order_id)      # a price approved since the customer asked is applied now
    from app.services import order_prep
    if unpriced and order_prep.e1_installed(db):       # an approved order is locked, so it must be complete before approval
        db.commit()
        raise bad_request("NO_APPROVED_PRICE", "Some products on this order have no approved price yet. Approve their prices, then approve the order.")
    _call(db, principal, "select order_confirm(:o, :g)", {"o": order_id, "g": godown_id}, action="order.confirmed", order_id=order_id,
          detail={"note": (note or "").strip() or None, "godownId": str(godown_id) if godown_id else None})   # who approved and when is also on the order (confirmed_by / confirmed_at)
    events.order_decided(db, principal.user_id, order_id, True)
    return get_order(db, principal, order_id)


def invoice_order(db: Session, principal: Principal, order_id: UUID) -> dict:
    if _price_pending_lines(db, order_id):
        db.commit()
        raise bad_request("NO_APPROVED_PRICE", "Some products on this order have no approved price yet. Approve their prices, then issue the invoice.")
    db.commit()
    _call(db, principal, "select order_invoice(:o)", {"o": order_id}, action="order.invoiced", order_id=order_id)
    return get_order(db, principal, order_id)


def fulfil_order(db: Session, principal: Principal, order_id: UUID, req, key: str) -> tuple[dict, bool]:
    replay = db.execute(text("select 1 from order_fulfilments where client_key = :k"), {"k": key}).first() is not None
    if req.lines:
        lines = [{"orderItemId": str(line.order_item_id), "pieces": line.pieces} for line in req.lines]
    else:
        qty = "coalesce(prepared_pieces, quantity_pieces)" if order_prep.installed(db) else "quantity_pieces"   # a prepared order delivers its PREPARED quantity (P1b / R1)
        lines = [{"orderItemId": str(r[0]), "pieces": int(r[1])} for r in db.execute(text(
            f"select id, {qty} - fulfilled_pieces from order_items where order_id = :o and {qty} > fulfilled_pieces order by id"), {"o": order_id}).all()]
    if not lines and not replay:
        raise conflict("NOTHING_TO_FULFIL", "Every line on this order has already been delivered")
    _call(db, principal, "select order_fulfil(:o, :k, :s, :v, cast(:l as jsonb))",
          {"o": order_id, "k": key, "s": req.source, "v": req.vehicle_id, "l": json.dumps(lines)}, action="order.fulfilled", order_id=order_id,
          detail={"source": req.source, "lines": len(lines)})
    if not replay:
        events.order_delivered(db, principal.user_id, order_id, key)
        events.stock_check(db)
    return get_order(db, principal, order_id), replay


# ---- salesman field sales ---------------------------------------------------------------------------------------------------------------------------------------

def sale_customers(db: Session, search: str | None) -> list[dict]:
    q = f"%{search.strip()}%" if search and search.strip() else None
    return [dict(r) for r in db.execute(text("""select c.id, c.shop_name, c.owner_name, c.city, c.phone from customers c where c.status = 'ACTIVE' and app_salesman_has_customer(c.id)
                                                and (cast(:q as text) is null or c.shop_name ilike cast(:q as text) or c.owner_name ilike cast(:q as text))
                                                order by c.shop_name limit 200"""), {"q": q}).mappings()]


def create_sale(db: Session, principal: Principal, req, key: str) -> tuple[dict, bool]:
    existing = replay_of(db, principal, key, req.customer_id, req.items, req.notes)
    if existing:
        return get_order(db, principal, existing), True
    lines = _price_lines(db, req.items, customer=False)
    loc = _vehicle_location(db)
    if loc is None:
        raise conflict("NO_VEHICLE", "You have no active vehicle assigned, so you cannot record a sale")
    need: dict[str, int] = {}
    for line in lines:
        need[line["productId"]] = need.get(line["productId"], 0) + int(line["pieces"])
    for pid, pieces in need.items():
        have = db.execute(text("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p"), {"l": loc, "p": pid}).scalar_one()
        if int(have) < pieces:
            name = next(line["name"] for line in lines if line["productId"] == pid)
            raise conflict("INSUFFICIENT_STOCK", f"Not enough {name} on your vehicle: you have {int(have)} pieces")
    try:
        oid = db.execute(text("select sale_post(:k, :c, :n, cast(:l as jsonb), :notes)"),
                         {"k": key, "c": req.customer_id, "n": _next(db, "doc_order_seq", "SAL"), "l": json.dumps(lines), "notes": req.notes}).scalar_one()
        audit(db, actor_id=principal.user_id, action="sale.recorded", entity_type="order", entity_id=oid, detail={"lines": len(lines), "customer_id": str(req.customer_id)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        again = replay_of(db, principal, key, req.customer_id, req.items, req.notes)
        if again:
            return get_order(db, principal, again), True
        raise translate(e) from e
    done = get_order(db, principal, oid)
    events.sale_recorded(db, principal.user_id, oid, number=done.get("order_number") or "A sale", customer_id=req.customer_id, buyer=None, ref_type="order", ref_id=oid)
    return done, False


def sales_dashboard(db: Session, principal: Principal) -> dict:
    vloc = _vehicle_location(db)
    v = db.execute(text("""select ve.id, ve.vehicle_name, ve.registration_number from vehicles ve join stock_locations sl on sl.vehicle_id = ve.id where sl.id = :l"""), {"l": vloc}).mappings().first() if vloc else None
    tz = db.execute(text("select coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata')")).scalar()
    today = db.execute(text("""select count(*) as sales,
                                      coalesce((select sum(i.quantity_pieces) from order_items i join orders x on x.id = i.order_id where x.salesman_id = :u and x.order_type = 'FIELD_SALE'
                                                and (x.order_date at time zone :tz)::date = (now() at time zone :tz)::date), 0) as pieces
                               from orders o where o.salesman_id = :u and o.order_type = 'FIELD_SALE' and (o.order_date at time zone :tz)::date = (now() at time zone :tz)::date"""),
                       {"u": principal.user_id, "tz": tz}).mappings().first()
    held = db.execute(text("select coalesce(sum(quantity_pieces), 0), count(*) filter (where quantity_pieces > 0) from stock_balances where stock_location_id = :l"), {"l": vloc}).first() if vloc else (0, 0)
    closing = db.execute(text("""select id, closing_number, status from vehicle_closings where salesman_id = :u and closing_date = (now() at time zone :tz)::date and status <> 'REJECTED'"""),
                         {"u": principal.user_id, "tz": tz}).mappings().first()
    pending_loads = db.execute(text("select count(*) from vehicle_loads where salesman_id = :u and status = 'PENDING'"), {"u": principal.user_id}).scalar_one()
    case_of = "(select cs.piece_quantity from product_packaging_options cs where cs.product_id = {0}.product_id and cs.unit_code = 'CASE' and cs.active)"
    sold = db.execute(text("select i.quantity_pieces, " + case_of.format("i") + " as per from order_items i join orders x on x.id = i.order_id where x.salesman_id = :u and x.order_type = 'FIELD_SALE' "
                           "and (x.order_date at time zone :tz)::date = (now() at time zone :tz)::date"), {"u": principal.user_id, "tz": tz}).all()
    on_board = db.execute(text("select b.quantity_pieces, " + case_of.format("b") + " as per from stock_balances b where b.stock_location_id = :l"), {"l": vloc}).all() if vloc else []
    today_cases, today_loose = qty.mixed_pack_split(sold)
    held_cases, held_loose = qty.mixed_pack_split(on_board)
    recent = [dict(r) for r in db.execute(text(_LIST_SQL + " where o.salesman_id = :u and o.order_type = 'FIELD_SALE' order by o.order_date desc limit 8"), {"u": principal.user_id}).mappings()]
    return {"vehicle": dict(v) if v else None, "today": {"sales": int(today["sales"]), "pieces": int(today["pieces"]), "cases": today_cases, "loose_pieces": today_loose},
            "stock": {"pieces": int(held[0]), "products": int(held[1]), "cases": held_cases, "loose_pieces": held_loose}, "closing": dict(closing) if closing else None, "pending_loads": int(pending_loads), "recent": recent}
