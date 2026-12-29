"""Customer management for staff and field salesmen: a searchable list, a full profile, and the money / paper trail behind each customer.

Nothing here has its own ledger or formula. It reads what already exists and applies the SAME definitions the customer's own dashboard uses (services/customer_dashboard.py):
  * an invoice counts only while it is a real bill: status ISSUED, REVISION_PENDING or ACKNOWLEDGED (never a draft, never a cancelled one);
  * "received" on an invoice is v_invoice_payment_summary.paid_total, i.e. CONFIRMED payment allocations only (pending, rejected and reversed payments never count);
  * per invoice, paid = least(received, invoice total) and outstanding = greatest(total - received, 0), so an over-allocation can never reduce another invoice's balance.
Row-level security still decides which customers, invoices, orders and payments each role may read; the checks below only make the intended rules explicit and testable.

Salesmen see who a customer is, which route they are on, the issued invoices (as the invoice itself prints them) and their own orders. They never see balances, credit, payments or
the audit trail: the invoice screens already hide the balances behind an invoice from them, and the Payments area is paused for them.
"""
from __future__ import annotations

from datetime import date
from decimal import Decimal
from typing import Any
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.errors import bad_request, forbidden, not_found
from app.security.principal import Principal
from app.services.customer_dashboard import ISSUED
from app.services.users import _like

STATUSES = ("ACTIVE", "INACTIVE", "SUSPENDED")
BALANCE_FILTERS = ("outstanding", "zero", "credit")
SORTS = {"shop": "c.shop_name, c.customer_code", "outstanding": "coalesce(fin.outstanding, 0) desc, c.shop_name", "recent": "fin.last_invoice desc nulls last, c.shop_name"}
INVOICE_STATUSES = ("DRAFT", "ISSUED", "REVISION_PENDING", "ACKNOWLEDGED", "CANCELLED")

DEFINITIONS = {
    "totalInvoiced": "Value of this customer's issued invoices (issued, revision pending or acknowledged). Draft and cancelled invoices are not included.",
    "totalPaid": "Money received against those invoices: confirmed payments only, never more than an invoice's own total.",
    "outstanding": "What the customer still owes the agency: for every issued invoice, its total minus the confirmed money received, never below zero.",
    "creditBalance": "Credit the agency holds for the customer (their wallet balance). It is money owed TO the customer, separate from what they owe.",
    "awaitingVerification": "Payments recorded but not yet verified. They are not counted as received until confirmed.",
    "creditLimit": "The credit limit saved on the customer's profile. The current workflow does not enforce it, so credit used and remaining are not calculated.",
    "drafts": "Draft invoices are shown separately and are never part of the totals above.",
}

# One scan of the issued invoices, grouped by customer (set-based: the list never runs a query per customer).
_FIN_CTE = """fin as (
    select i.customer_id, count(*) as invoice_count, sum(v.grand_total) as invoiced, sum(least(s.paid_total, v.grand_total)) as paid,
           sum(greatest(v.grand_total - s.paid_total, 0)) as outstanding, count(*) filter (where v.grand_total - s.paid_total > 0) as open_count, max(i.invoice_date) as last_invoice
    from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id
    where i.status = any(:issued) group by i.customer_id)"""
_LAST_ONLY_CTE = """fin as (select i.customer_id, max(i.invoice_date) as last_invoice, null::numeric as outstanding, null::numeric as invoiced, null::numeric as paid, null::bigint as open_count
    from invoices i where i.status = any(:issued) group by i.customer_id)"""


def _money(v) -> str | None:
    return None if v is None else str(Decimal(v).quantize(Decimal("0.01")))


def is_staff(principal: Principal) -> bool:
    return principal.role in ("ADMIN", "OFFICE_STAFF")


def _guard(principal: Principal) -> None:
    """A customer account never reaches this module, whatever permissions it might carry."""
    if principal.role not in ("ADMIN", "OFFICE_STAFF", "SALESMAN"):
        raise forbidden("Customer accounts are managed by the agency")


def _staff_only(principal: Principal, what: str) -> None:
    _guard(principal)
    if not is_staff(principal):
        raise forbidden(f"{what} are not available to salesmen")


def _page(limit: int, offset: int) -> tuple[int, int]:
    return max(1, min(int(limit), 100)), max(0, int(offset))


def _dates(frm: date | None, to: date | None) -> None:
    if frm and to and frm > to:
        raise bad_request("BAD_DATE_RANGE", "The start date is after the end date")


def customer_exists(db: Session, customer_id: UUID) -> dict:
    """The customer row as this role may see it. Row-level security hides other salesmen's customers and the hidden test shop, so they read as 'not found'."""
    row = db.execute(text("select c.id, c.user_id from customers c where c.id = :c"), {"c": customer_id}).mappings().first()
    if row is None:
        raise not_found("Customer")
    return dict(row)


# ---- list --------------------------------------------------------------------------------------------------------------------------------------------------------
def list_customers(db: Session, principal: Principal, *, search: str | None, route_id: str | None, status: str | None, balance: str | None, sort: str, limit: int, offset: int) -> dict:
    _guard(principal)
    staff = is_staff(principal)
    if status and status not in STATUSES:
        raise bad_request("BAD_STATUS", "Status must be ACTIVE, INACTIVE or SUSPENDED")
    if balance and balance not in BALANCE_FILTERS:
        raise bad_request("BAD_BALANCE_FILTER", "Balance must be outstanding, zero or credit")
    if balance and not staff:
        raise forbidden("Balances are not available to salesmen")
    if sort not in SORTS or (sort == "outstanding" and not staff):
        raise bad_request("BAD_SORT", "Sort by shop, outstanding (staff only) or recent")
    rid = None
    if route_id and route_id != "none":
        try:
            rid = UUID(route_id)
        except ValueError:
            raise bad_request("BAD_ROUTE", "That is not a route id") from None
    limit, offset = _page(limit, offset)
    where = ["(cast(:q as text) is null or c.shop_name ilike :q escape '\\' or c.owner_name ilike :q escape '\\' or c.phone ilike :q escape '\\' or c.customer_code ilike :q escape '\\')",
             "(cast(:st as text) is null or c.status = :st)",
             "(cast(:rid as uuid) is null or c.route_id = :rid)", "(cast(:nor as boolean) is not true or c.route_id is null)"]
    if balance == "outstanding":
        where.append("coalesce(fin.outstanding, 0) > 0")
    elif balance == "zero":
        where.append("coalesce(fin.outstanding, 0) = 0")
    elif balance == "credit":
        where.append("coalesce(w.balance, 0) > 0")
    params: dict[str, Any] = {"q": _like(search), "st": status, "rid": rid, "nor": route_id == "none", "issued": list(ISSUED), "limit": limit, "offset": offset}
    cte = _FIN_CTE if staff else _LAST_ONLY_CTE
    join = f"from customers c left join users u on u.id = c.user_id left join routes r on r.id = c.route_id left join fin on fin.customer_id = c.id left join wallet_accounts w on w.customer_id = c.id"
    where_sql = " where " + " and ".join(where)
    rows = db.execute(text(f"""with {cte}
        select c.id, c.customer_code, c.owner_name, c.shop_name, c.phone, c.address, c.city, c.route_id, r.route_name, c.status as status, fin.last_invoice,
               fin.outstanding, w.balance as credit_balance, fin.open_count
        {join}{where_sql} order by {SORTS[sort]} limit :limit offset :offset"""), params).mappings().all()
    total = db.execute(text(f"with {cte} select count(*) {join}{where_sql}"), params).scalar_one()
    items = [{"id": r["id"], "customer_code": r["customer_code"], "owner_name": r["owner_name"], "shop_name": r["shop_name"], "phone": r["phone"], "address": r["address"], "city": r["city"],
              "route_id": r["route_id"], "route_name": r["route_name"], "status": r["status"], "last_invoice_date": r["last_invoice"],
              "outstanding": _money(r["outstanding"] or 0) if staff else None, "credit_balance": _money(r["credit_balance"]) if staff else None,   # no wallet row -> null ("unavailable"), never an invented 0
              "open_invoice_count": int(r["open_count"] or 0) if staff else None} for r in rows]
    return {"items": items, "total": total, "limit": limit, "offset": offset, "summary": summary(db, principal, route_id=route_id)}


def summary(db: Session, principal: Principal, route_id: str | None = None) -> dict:
    """Cards above the list: every customer this role may see, whatever search, status or balance filter the list has. The ROUTE filter does scope them (a route id,
    or "none" for customers with no route), so the cards and the list always describe the same route. Balances are staff-only (null for a salesman)."""
    staff = is_staff(principal)
    rid = None
    if route_id and route_id != "none":
        try:
            rid = UUID(route_id)
        except ValueError:
            raise bad_request("BAD_ROUTE", "That is not a route id") from None
    row = db.execute(text(f"""with {_FIN_CTE if staff else _LAST_ONLY_CTE}
        select count(*) filter (where c.status = 'ACTIVE') as active_customers, count(*) as all_customers,
               coalesce(sum(fin.outstanding), 0) as outstanding, coalesce(sum(w.balance), 0) as credit,
               count(*) filter (where coalesce(fin.outstanding, 0) > 0) as with_dues
        from customers c left join users u on u.id = c.user_id left join fin on fin.customer_id = c.id left join wallet_accounts w on w.customer_id = c.id
        where (cast(:rid as uuid) is null or c.route_id = :rid) and (cast(:nor as boolean) is not true or c.route_id is null)"""),
                     {"issued": list(ISSUED), "rid": rid, "nor": route_id == "none"}).mappings().one()
    return {"active_customers": int(row["active_customers"]), "all_customers": int(row["all_customers"]),
            "total_outstanding": _money(row["outstanding"]) if staff else None, "total_credit": _money(row["credit"]) if staff else None,
            "customers_with_dues": int(row["with_dues"]) if staff else None}


# ---- profile -----------------------------------------------------------------------------------------------------------------------------------------------
def get_customer(db: Session, principal: Principal, customer_id: UUID) -> dict:
    _guard(principal)
    row = db.execute(text("""select c.id, c.user_id, c.customer_code, c.owner_name, c.shop_name, c.phone, u.email, c.status as status, c.address, c.city, c.postal_code, c.state, c.gstin,
               c.route_id, r.route_name, c.credit_limit, c.latitude, c.longitude, c.created_at, c.updated_at, u.full_name, cu.full_name as created_by_name, uu.full_name as updated_by_name,
               c.discount_type as default_discount_type, c.discount_value as default_discount_value
        from customers c left join users u on u.id = c.user_id left join routes r on r.id = c.route_id left join users cu on cu.id = c.created_by left join users uu on uu.id = c.updated_by
        where c.id = :c"""), {"c": customer_id}).mappings().first()
    if row is None:
        raise not_found("Customer")
    out = dict(row)
    if not is_staff(principal):
        out["credit_limit"] = None
        out["created_by_name"] = out["updated_by_name"] = None
        out["default_discount_type"] = out["default_discount_value"] = None      # the standing discount is commercial: staff only
    return out


def set_default_discount(db: Session, principal: Principal, customer_id: UUID, typ: str, value) -> dict:
    """Administrator only (the route requires `discount:configure`; the role is checked again here). Changes the standing default for NEW orders only: every existing order carries its own
    snapshot taken when it was created, and no order, invoice or payment is touched."""
    from decimal import Decimal

    from app.audit.service import audit
    if principal.role != "ADMIN":
        raise forbidden("Only an administrator can configure a customer's default discount")
    t = (typ or "").upper()
    v = Decimal(value or 0)
    if t == "NONE":
        t, v = None, None
    elif t == "PERCENT" and not (Decimal("0") < v <= Decimal("100")):
        raise bad_request("BAD_DISCOUNT", "A percentage discount must be greater than 0 and at most 100")
    elif t == "FIXED" and v <= 0:
        raise bad_request("BAD_DISCOUNT", "A fixed discount must be greater than 0")
    elif t not in ("PERCENT", "FIXED", None):
        raise bad_request("BAD_DISCOUNT", "The discount type must be PERCENT, FIXED or NONE")
    old = db.execute(text("select discount_type, discount_value from customers where id = :c for update"), {"c": customer_id}).first()
    if old is None:
        raise not_found("Customer")
    db.execute(text("update customers set discount_type = :t, discount_value = :v, updated_by = :u, updated_at = now() where id = :c"), {"t": t, "v": v, "u": principal.user_id, "c": customer_id})
    audit(db, actor_id=principal.user_id, action="customer.default_discount_changed", entity_type="customer", entity_id=customer_id,
          detail={"from": {"type": old[0], "value": str(old[1]) if old[1] is not None else None}, "to": {"type": t, "value": str(v) if v is not None else None}})
    db.commit()
    return get_customer(db, principal, customer_id)


def financial_summary(db: Session, principal: Principal, customer_id: UUID) -> dict:
    _staff_only(principal, "Balances")
    customer_exists(db, customer_id)
    f = db.execute(text(f"""with {_FIN_CTE} select coalesce(fin.invoice_count, 0) as invoice_count, coalesce(fin.invoiced, 0) as invoiced, coalesce(fin.paid, 0) as paid,
               coalesce(fin.outstanding, 0) as outstanding, coalesce(fin.open_count, 0) as open_count, fin.last_invoice
        from (select cast(:c as uuid) as id) x left join fin on fin.customer_id = x.id"""), {"c": customer_id, "issued": list(ISSUED)}).mappings().one()
    d = db.execute(text("select count(*) as n, coalesce(sum(v.grand_total), 0) as total from invoices i join invoice_versions v on v.id = i.current_version_id where i.customer_id = :c and i.status = 'DRAFT'"),
                   {"c": customer_id}).mappings().one()
    p = db.execute(text("select coalesce(sum(amount) filter (where status = 'PENDING'), 0) as pending, count(*) filter (where status = 'PENDING') as pending_n from payments where customer_id = :c"),
                   {"c": customer_id}).mappings().one()
    w = db.execute(text("select balance from wallet_accounts where customer_id = :c"), {"c": customer_id}).scalar()
    limit = db.execute(text("select credit_limit from customers where id = :c"), {"c": customer_id}).scalar()
    return {"total_invoiced": _money(f["invoiced"]), "total_paid": _money(f["paid"]), "outstanding": _money(f["outstanding"]), "issued_invoice_count": int(f["invoice_count"]),
            "outstanding_invoice_count": int(f["open_count"]), "last_invoice_date": f["last_invoice"], "credit_balance": _money(w or 0),
            "credit_limit": _money(limit) if limit is not None else None, "credit_limit_enforced": False,
            "awaiting_verification": _money(p["pending"]), "awaiting_verification_count": int(p["pending_n"]),
            "draft_invoice_count": int(d["n"]), "draft_invoice_total": _money(d["total"]), "definitions": DEFINITIONS}


# ---- invoices ----------------------------------------------------------------------------------------------------------------------------------------------
def list_invoices(db: Session, principal: Principal, customer_id: UUID, *, status: str | None, outstanding: bool, search: str | None, frm: date | None, to: date | None, limit: int, offset: int, paid: bool = False) -> dict:
    _guard(principal)
    staff = is_staff(principal)
    customer_exists(db, customer_id)
    if status and status not in INVOICE_STATUSES:
        raise bad_request("BAD_STATUS", "Unknown invoice status")
    if (outstanding or paid) and not staff:
        raise forbidden("Balances are not available to salesmen")
    if outstanding and paid:
        raise bad_request("BAD_PAYMENT_FILTER", "Choose either unpaid or paid invoices, not both")
    _dates(frm, to)
    limit, offset = _page(limit, offset)
    where = ["i.customer_id = :c", "(cast(:st as text) is null or i.status = :st)", "(cast(:q as text) is null or i.invoice_number ilike :q escape '\\')",
             "(cast(:frm as date) is null or (i.invoice_date at time zone 'Asia/Kolkata')::date >= :frm)", "(cast(:to as date) is null or (i.invoice_date at time zone 'Asia/Kolkata')::date <= :to)"]
    if outstanding:
        where.append("i.status = any(:issued) and v.grand_total - s.paid_total > 0")
    if paid:   # fully paid issued invoices: confirmed money received covers the whole total
        where.append("i.status = any(:issued) and v.grand_total - s.paid_total <= 0")
    params = {"c": customer_id, "st": status, "q": _like(search), "frm": frm, "to": to, "issued": list(ISSUED), "limit": limit, "offset": offset}
    base = "from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id where " + " and ".join(where)
    rows = db.execute(text(f"""select i.id, i.invoice_number, i.invoice_date, i.status, v.grand_total, s.paid_total, s.pending_on_invoice,
               (select count(*) from invoice_items ii where ii.invoice_version_id = v.id) as product_count
        {base} order by i.invoice_date desc, i.created_at desc limit :limit offset :offset"""), params).mappings().all()
    agg = db.execute(text(f"""select count(*) as n, coalesce(sum(v.grand_total) filter (where i.status = any(:issued)), 0) as invoiced,
               coalesce(sum(least(s.paid_total, v.grand_total)) filter (where i.status = any(:issued)), 0) as paid,
               coalesce(sum(greatest(v.grand_total - s.paid_total, 0)) filter (where i.status = any(:issued)), 0) as outstanding {base}"""), params).mappings().one()
    items = []
    for r in rows:
        live = r["status"] in ISSUED
        total, got = Decimal(r["grand_total"]), Decimal(r["paid_total"])
        if live and staff:
            pay = "PAID" if got >= total else "PART_PAID" if got > 0 else "UNPAID"
        else:
            pay = None
        items.append({"id": r["id"], "invoice_number": r["invoice_number"], "invoice_date": r["invoice_date"], "status": r["status"], "product_count": int(r["product_count"]),
                      "grand_total": _money(total), "amount_received": _money(min(got, total)) if live and staff else None,
                      "balance": _money(max(total - got, Decimal(0))) if live and staff else None, "payment_status": pay})
    totals = {"issued_invoiced": _money(agg["invoiced"]), "issued_received": _money(agg["paid"]), "issued_outstanding": _money(agg["outstanding"])} if staff else None
    return {"items": items, "total": int(agg["n"]), "limit": limit, "offset": offset, "totals": totals}


# ---- payments (read-only history) ------------------------------------------------------------------------------------------------------------------------------
def list_payments(db: Session, principal: Principal, customer_id: UUID, *, status: str | None, frm: date | None, to: date | None, limit: int, offset: int) -> dict:
    _staff_only(principal, "Payments")
    customer_exists(db, customer_id)
    if status and status not in ("PENDING", "CONFIRMED", "REJECTED", "REVERSED"):
        raise bad_request("BAD_STATUS", "Unknown payment status")
    _dates(frm, to)
    limit, offset = _page(limit, offset)
    where = ["p.customer_id = :c", "(cast(:st as text) is null or p.status = :st)",
             "(cast(:frm as date) is null or (coalesce(p.received_at, p.submitted_at) at time zone 'Asia/Kolkata')::date >= :frm)",
             "(cast(:to as date) is null or (coalesce(p.received_at, p.submitted_at) at time zone 'Asia/Kolkata')::date <= :to)"]
    params = {"c": customer_id, "st": status, "frm": frm, "to": to, "limit": limit, "offset": offset}
    base = "from payments p left join invoices i on i.id = p.context_invoice_id left join users rb on rb.id = p.received_by where " + " and ".join(where)
    rows = db.execute(text(f"""select p.id, coalesce(p.received_at, p.submitted_at) as paid_on, i.id as invoice_id, i.invoice_number, p.payment_method, coalesce(p.transaction_reference, p.payment_reference) as reference,
               p.amount, p.status, rb.full_name as recorded_by, p.verified_at {base} order by coalesce(p.received_at, p.submitted_at) desc nulls last, p.id limit :limit offset :offset"""), params).mappings().all()
    agg = db.execute(text(f"""select count(*) as n, coalesce(sum(p.amount) filter (where p.status = 'CONFIRMED'), 0) as confirmed, coalesce(sum(p.amount) filter (where p.status = 'PENDING'), 0) as pending,
               count(*) filter (where p.status in ('REJECTED', 'REVERSED')) as not_counted {base}"""), params).mappings().one()
    return {"items": [{**dict(r), "amount": _money(r["amount"])} for r in rows], "total": int(agg["n"]), "limit": limit, "offset": offset,
            "totals": {"confirmed": _money(agg["confirmed"]), "pending": _money(agg["pending"]), "rejected_or_reversed_count": int(agg["not_counted"])}}


# ---- orders ------------------------------------------------------------------------------------------------------------------------------------------------
def list_orders(db: Session, principal: Principal, customer_id: UUID, *, status: str | None, search: str | None, frm: date | None, to: date | None, limit: int, offset: int) -> dict:
    _guard(principal)
    customer_exists(db, customer_id)
    _dates(frm, to)
    limit, offset = _page(limit, offset)
    where = ["o.customer_id = :c", "(cast(:st as text) is null or o.status = :st)", "(cast(:q as text) is null or o.order_number ilike :q escape '\\')",
             "(cast(:frm as date) is null or (o.order_date at time zone 'Asia/Kolkata')::date >= :frm)", "(cast(:to as date) is null or (o.order_date at time zone 'Asia/Kolkata')::date <= :to)"]
    params = {"c": customer_id, "st": status, "q": _like(search), "frm": frm, "to": to, "limit": limit, "offset": offset}
    base = "from orders o left join lateral (select count(*) as n, string_agg(x.product_name_snapshot, ', ' order by x.product_name_snapshot) as names, coalesce(sum(x.quantity_pieces), 0) as ordered, " \
           "coalesce(sum(x.fulfilled_pieces), 0) as done from order_items x where x.order_id = o.id) it on true where " + " and ".join(where)
    rows = db.execute(text(f"""select o.id, o.order_number, o.order_date, o.status, o.grand_total, o.confirmed_at, it.n as product_count, it.names as products, it.ordered, it.done
        {base} order by o.order_date desc, o.id limit :limit offset :offset"""), params).mappings().all()
    total = db.execute(text(f"select count(*) {base}"), params).scalar_one()
    items = []
    for r in rows:
        ordered, done = int(r["ordered"]), int(r["done"])
        fulfil = "CANCELLED" if r["status"] == "CANCELLED" else "NOT_STARTED" if done == 0 else "FULFILLED" if done >= ordered else "PARTIAL"
        confirm = "CANCELLED" if r["status"] == "CANCELLED" else "CONFIRMED" if r["confirmed_at"] else "AWAITING_CONFIRMATION"
        items.append({"id": r["id"], "order_number": r["order_number"], "order_date": r["order_date"], "status": r["status"], "grand_total": _money(r["grand_total"]),
                      "product_count": int(r["product_count"]), "products": r["products"], "confirmation_status": confirm, "fulfilment_status": fulfil,
                      "ordered_pieces": ordered, "fulfilled_pieces": done})
    return {"items": items, "total": total, "limit": limit, "offset": offset}


# ---- activity (audit trail) ----------------------------------------------------------------------------------------------------------------------------------
_NOISE = {"updated_at", "updated_by", "created_at", "created_by", "password_hash", "last_login_at", "version"}
_AREA = {"customers": "Customer", "customer": "Customer", "users": "Account", "user": "Account", "invoices": "Invoice", "invoice": "Invoice", "orders": "Order", "order": "Order",
         "payments": "Payment", "payment": "Payment"}


def list_activity(db: Session, principal: Principal, customer_id: UUID, *, limit: int, offset: int) -> dict:
    """Recorded events only (the audit log is the source; nothing is made up). The audit log is readable by administrators alone, so this is too.
    Only the NAMES of changed fields are returned, never before / after values (they can hold phone numbers, hashes and other private data)."""
    _guard(principal)
    if principal.role != "ADMIN":
        raise forbidden("The activity history is available to administrators")
    c = customer_exists(db, customer_id)
    limit, offset = _page(limit, offset)
    base = """from audit_logs a left join users u on u.id = a.actor_user_id where
        (a.entity_type in ('customers', 'customer') and a.entity_id = :c) or (a.entity_type in ('users', 'user') and a.entity_id = :u)
        or (a.entity_type in ('invoices', 'invoice') and a.entity_id in (select id from invoices where customer_id = :c))
        or (a.entity_type in ('orders', 'order') and a.entity_id in (select id from orders where customer_id = :c))
        or (a.entity_type in ('payments', 'payment') and a.entity_id in (select id from payments where customer_id = :c))"""
    params = {"c": customer_id, "u": c["user_id"], "limit": limit, "offset": offset}
    rows = db.execute(text(f"select a.id, a.action, a.entity_type, a.entity_id, a.created_at, u.full_name as actor, a.before_data, a.after_data {base} order by a.created_at desc, a.id limit :limit offset :offset"), params).mappings().all()
    total = db.execute(text(f"select count(*) {base}"), params).scalar_one()
    items = []
    for r in rows:
        b, af = r["before_data"] or {}, r["after_data"] or {}
        changed = sorted(k for k in set(b) | set(af) if k not in _NOISE and b.get(k) != af.get(k)) if isinstance(b, dict) and isinstance(af, dict) and b and af else []
        items.append({"id": r["id"], "action": r["action"], "area": _AREA.get(r["entity_type"], r["entity_type"]), "entity_id": r["entity_id"], "at": r["created_at"],
                      "actor": r["actor"], "changed_fields": changed})
    return {"items": items, "total": total, "limit": limit, "offset": offset}


def name_check(db: Session, shop_name: str | None, phone: str | None, user_id, request_id) -> dict:
    return db.execute(text("select customer_name_check(:s, :p, cast(:u as uuid), cast(:r as uuid))"), {"s": shop_name, "p": phone, "u": user_id, "r": request_id}).scalar_one()
