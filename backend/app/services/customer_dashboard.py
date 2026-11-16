"""The signed-in customer's own dashboard: what they owe the agency, and what they bought. Everything is computed from real invoices, payments and orders for THIS customer
(the customer is taken from the session, never from the request, and row-level security would hide anyone else's rows anyway)."""
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from zoneinfo import ZoneInfo

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.errors import bad_request
from app.security.principal import Principal
from app.services.orders import _customer_id

IST = ZoneInfo("Asia/Kolkata")
ISSUED = ("ISSUED", "REVISION_PENDING", "ACKNOWLEDGED")     # an invoice that is a real, uncancelled bill (not a draft, not cancelled)
PERIODS = {"7d": 7, "4w": 28, "2m": None}


def _money(v) -> str:
    return str((Decimal(v or 0)).quantize(Decimal("0.01")))


def _period(period: str, today: date) -> tuple[date, list[tuple[date, date, str]]]:
    """The first day and the chart buckets (start, end, label), all in India time. 7 days: one bar per day. 4 weeks and 2 months: one point per 7 days ending today."""
    if period not in PERIODS:
        raise bad_request("BAD_PERIOD", "Choose 7d, 4w or 2m")
    if period == "7d":
        start = today - timedelta(days=6)
        return start, [(start + timedelta(days=i), start + timedelta(days=i), (start + timedelta(days=i)).strftime("%a %d")) for i in range(7)]
    if period == "4w":
        start = today - timedelta(days=27)
    else:
        m = today.month - 2
        y = today.year + (m - 1) // 12
        m = (m - 1) % 12 + 1
        day = min(today.day, 28)
        start = date(y, m, day)
    buckets, s = [], start
    while s <= today:
        e = min(s + timedelta(days=6), today)
        buckets.append((s, e, f"{s.strftime('%d %b')}"))
        s = e + timedelta(days=1)
    return start, buckets


def balance(db: Session, customer_id) -> dict:
    rows = db.execute(text("""
        select i.id, i.invoice_number, i.invoice_date, i.status, v.grand_total,
               coalesce((select sum(a.allocated_amount) from payment_allocations a where a.invoice_id = i.id), 0) as paid
        from invoices i join invoice_versions v on v.id = i.current_version_id
        where i.customer_id = :c and i.status = any(:st) order by i.invoice_date desc"""), {"c": customer_id, "st": list(ISSUED)}).mappings().all()
    billed = paid = out = Decimal("0")
    open_rows = []
    for r in rows:
        total, got = Decimal(r["grand_total"]), Decimal(r["paid"])
        owed = max(total - got, Decimal("0"))
        billed += total
        paid += min(got, total)
        out += owed
        if owed > 0:
            open_rows.append({"id": r["id"], "invoice_number": r["invoice_number"], "invoice_date": r["invoice_date"], "total": _money(total), "paid": _money(min(got, total)), "balance": _money(owed)})
    return {"outstanding": _money(out), "total_billed": _money(billed), "paid": _money(paid), "open_invoice_count": len(open_rows), "open_invoices": open_rows[:20],
            "overdue_tracked": False}   # invoices carry no due date in the agreed workflow, so "overdue" is not computed


def analytics(db: Session, customer_id, period: str) -> dict:
    today = datetime.now(IST).date()
    start, buckets = _period(period, today)
    lo = datetime.combine(start, datetime.min.time(), tzinfo=IST)
    hi = datetime.combine(today + timedelta(days=1), datetime.min.time(), tzinfo=IST)
    orders = db.execute(text("""select o.status, o.grand_total, (o.order_date at time zone 'Asia/Kolkata')::date as d from orders o
                                where o.customer_id = :c and o.order_type = 'CUSTOMER_ORDER' and o.order_date >= :lo and o.order_date < :hi"""), {"c": customer_id, "lo": lo, "hi": hi}).mappings().all()
    invs = db.execute(text("""select i.id, v.grand_total, (i.invoice_date at time zone 'Asia/Kolkata')::date as d from invoices i join invoice_versions v on v.id = i.current_version_id
                              where i.customer_id = :c and i.status = any(:st) and i.invoice_date >= :lo and i.invoice_date < :hi"""), {"c": customer_id, "st": list(ISSUED), "lo": lo, "hi": hi}).mappings().all()
    live = [o for o in orders if o["status"] != "CANCELLED"]
    by = lambda *s: [o for o in orders if o["status"] in s]   # noqa: E731
    sums = lambda rows, key="grand_total": sum((Decimal(r[key]) for r in rows), Decimal("0"))   # noqa: E731

    def bucket_total(rows, b, key="grand_total"):
        return _money(sum((Decimal(r[key]) for r in rows if b[0] <= r["d"] <= b[1]), Decimal("0")))

    trend = [{"label": b[2], "from": b[0].isoformat(), "to": b[1].isoformat(), "invoiced": bucket_total(invs, b), "ordered": bucket_total(live, b),
              "orders": sum(1 for r in live if b[0] <= r["d"] <= b[1])} for b in buckets]
    # What was bought, by category and product: the invoiced lines of this period; when nothing is invoiced yet, the (priced) lines of the orders that were not cancelled.
    inv_ids = [r["id"] for r in invs]
    source, lines = "INVOICED", []
    if inv_ids:
        lines = db.execute(text("""select coalesce(c.name, 'Uncategorised') as category, p.name as product, sum(it.line_total) as amount, sum(it.quantity_pieces)::bigint as pieces
              from invoices i join invoice_items it on it.invoice_version_id = i.current_version_id join products p on p.id = it.product_id left join categories c on c.id = p.category_id
              where i.id = any(cast(:ids as uuid[])) group by 1, 2"""), {"ids": inv_ids}).mappings().all()
    if not lines:
        source = "ORDERED"
        lines = db.execute(text("""select coalesce(c.name, 'Uncategorised') as category, p.name as product, sum(oi.line_total) as amount, sum(oi.quantity_pieces)::bigint as pieces
              from orders o join order_items oi on oi.order_id = o.id join products p on p.id = oi.product_id left join categories c on c.id = p.category_id
              where o.customer_id = :c and o.order_type = 'CUSTOMER_ORDER' and o.status <> 'CANCELLED' and o.order_date >= :lo and o.order_date < :hi and oi.line_total is not null
              group by 1, 2"""), {"c": customer_id, "lo": lo, "hi": hi}).mappings().all()
    cats: dict[str, Decimal] = {}
    for r in lines:
        cats[r["category"]] = cats.get(r["category"], Decimal("0")) + Decimal(r["amount"])
    top = sorted(lines, key=lambda r: Decimal(r["amount"]), reverse=True)[:6]
    return {
        "period": period, "from": start.isoformat(), "to": today.isoformat(),
        "totals": {"invoicedSales": _money(sums(invs)), "invoiceCount": len(invs), "ordersPlaced": len(live), "ordersPlacedValue": _money(sums(live)),
                   "ordersConfirmed": len(by("CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED", "DELIVERED")), "ordersDelivered": len(by("DELIVERED")),
                   "ordersCancelled": len(by("CANCELLED"))},
        "trend": trend, "contributionSource": source,
        "byCategory": [{"name": k, "amount": _money(v)} for k, v in sorted(cats.items(), key=lambda kv: kv[1], reverse=True)],
        "topProducts": [{"name": r["product"], "amount": _money(r["amount"]), "pieces": int(r["pieces"])} for r in top],
    }


def build(db: Session, principal: Principal, period: str) -> dict:
    cid = _customer_id(db, principal)
    return {"balance": balance(db, cid), "analytics": analytics(db, cid, period), "generatedAt": datetime.now(timezone.utc).isoformat()}
