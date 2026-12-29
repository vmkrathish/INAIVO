import json
"""Consolidated route dispatch (migration 0022): pick issued invoices by route and date, merge them into one product summary + per-shop breakdown, then
confirm a dispatch that puts those invoices out for delivery on a vehicle.

Rules this module enforces (the database repeats the important ones with unique indexes):
  * the original invoices are never changed (an issued invoice is immutable); "out for delivery" is derived from the dispatch link
  * an invoice sits on at most one live dispatch; a vehicle has at most one live dispatch per day
  * products are merged by product id only, quantities as integers: total pieces -> cases + loose with that product's own pieces-per-case
  * complimentary lines are reported separately and never add to a payable amount
  * a dispatch never moves stock (vehicle loading / fulfilment own that), so nothing can be deducted twice
  * each shop gets its own notification record; with no provider configured it says NOT_CONFIGURED instead of pretending to have been sent
"""
from datetime import date, datetime
from decimal import Decimal
from uuid import UUID, uuid4
from zoneinfo import ZoneInfo

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core import quantity as qty
from app.core.config import get_settings
from app.core.errors import AppError, bad_request, conflict, forbidden, not_found
from app.security.principal import Principal
from app.services.inventory import translate
from app.services.payments import modes_of
from app.services.notifications import notify

IST = ZoneInfo("Asia/Kolkata")
MAX_INVOICES = 200
_Z = Decimal("0.00")

# Issued, not cancelled, with something still to hand over (a part-delivered or closed delivery can be dispatched again for what is left; a fully delivered invoice cannot), not already handed over (an order whose released stock has all been delivered), and not on a live dispatch. A fully FULFILLED order is still dispatchable
# until the delivery module has recorded its goods as delivered: fulfilment releases the stock, the delivery records the hand-over.
_ELIGIBLE = """i.issued_at is not null and i.status in ('ISSUED','ACKNOWLEDGED') and coalesce(i.idempotency_key,'') not like 'LS:%'  -- a line sale is handed over on the spot, never dispatched
  
  and (o.id is null or (o.status <> 'CANCELLED' and (o.status <> 'DELIVERED'
        or (select coalesce(sum(oi.fulfilled_pieces), 0) from order_items oi where oi.order_id = o.id)
           > (select coalesce(sum(di.delivered_quantity_pieces), 0) from delivery_items di join deliveries dd on dd.id = di.delivery_id where dd.order_id = o.id))))
  and not exists (select 1 from route_dispatch_invoices di where di.invoice_id = i.id and di.state <> 'RELEASED')
  and not exists (select 1 from deliveries dl where dl.invoice_id = i.id and dl.review_required)
  and (select coalesce(sum(ii.quantity_pieces), 0) from invoice_items ii where ii.invoice_version_id = i.current_version_id)
      > (select coalesce(sum(di.delivered_quantity_pieces), 0) from delivery_items di join deliveries dl on dl.id = di.delivery_id where dl.invoice_id = i.id)"""
_ROUTE_OF = """coalesce(c.route_id, (select a.route_id from customer_route_assignments a where a.customer_id = c.id
                 and a.effective_from <= current_date and (a.effective_to is null or a.effective_to >= current_date) limit 1))"""
_PAID = "coalesce((select s.paid_total from v_invoice_payment_summary s where s.invoice_id = i.id), 0)"
_DATE = "(coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date"
_BASE = f"""from invoices i join customers c on c.id = i.customer_id join invoice_versions v on v.id = i.current_version_id
  left join orders o on o.id = i.order_id left join routes r on r.id = {_ROUTE_OF}"""
_COLS = f"""i.id as invoice_id, i.invoice_number, {_DATE} as invoice_date, c.id as customer_id, c.shop_name, c.owner_name, c.phone, c.customer_code,
  r.id as route_id, r.route_name, r.route_code, v.grand_total as total, {_PAID} as paid"""


def _money(v) -> str:
    return f"{Decimal(v or 0):.2f}"


def _pay_status(total: Decimal, paid: Decimal) -> str:
    total, paid = Decimal(total or 0), Decimal(paid or 0)
    if total > 0 and paid >= total:
        return "PAID"
    return "PARTIALLY_PAID" if paid > 0 else "UNPAID"


def _split(pieces: int, per: int | None) -> dict:
    c, l = qty.split(pieces, per)
    return {"cases": c, "loose": l, "pieces": pieces}


def _invoice_row(r: dict) -> dict:
    total, paid = Decimal(r["total"] or 0), Decimal(r["paid"] or 0)
    return {"invoice_id": r["invoice_id"], "invoice_number": r["invoice_number"], "invoice_date": r["invoice_date"], "customer_id": r["customer_id"], "shop_name": r["shop_name"],
            "owner_name": r["owner_name"], "phone": r["phone"], "customer_code": r["customer_code"], "route_id": r["route_id"], "route_name": r["route_name"], "route_code": r["route_code"],
            "total": _money(total), "paid": _money(paid), "due": _money(max(total - paid, _Z)), "payment_status": _pay_status(total, paid)}


def _lines_for(db: Session, invoice_ids: list[UUID]) -> list[dict]:
    return [dict(x) for x in db.execute(text("""select i.id as invoice_id, ii.product_id, coalesce(p.name, ii.product_name_snapshot) as name, ii.product_code_snapshot as code,
              b.name as brand, p.image_file_id, ii.pieces_per_case, ii.quantity_pieces, ii.line_type, ii.line_no
            from invoices i join invoice_items ii on ii.invoice_version_id = i.current_version_id
            left join products p on p.id = ii.product_id left join brands b on b.id = p.brand_id
            where i.id = any(:ids) order by ii.line_no nulls last, ii.id"""), {"ids": invoice_ids}).mappings()]


def build_report(db: Session, invoice_ids: list[UUID]) -> dict:
    """The merged sheet for these invoices, in the order given: product summary (A) and shop breakdown (B)."""
    rows = {r["invoice_id"]: dict(r) for r in db.execute(text(f"select {_COLS} {_BASE} where i.id = any(:ids)"), {"ids": invoice_ids}).mappings()}
    ordered = [rows[i] for i in invoice_ids if i in rows]
    lines = _lines_for(db, [r["invoice_id"] for r in ordered])
    per_invoice: dict[UUID, dict] = {}
    products: dict[UUID, dict] = {}
    for ln in lines:
        per = ln["pieces_per_case"] or None
        comp = ln["line_type"] == "COMPLEMENTARY"
        inv = per_invoice.setdefault(ln["invoice_id"], {})
        row = inv.setdefault((ln["product_id"], comp), {"product_id": ln["product_id"], "name": ln["name"], "brand": ln["brand"], "code": ln["code"], "pieces_per_case": per, "pieces": 0, "complementary": comp})
        row["pieces"] += int(ln["quantity_pieces"])
        p = products.setdefault(ln["product_id"], {"product_id": ln["product_id"], "name": ln["name"], "code": ln["code"], "brand": ln["brand"], "image_file_id": ln["image_file_id"],
                                                    "pieces_per_case": per, "ordered": 0, "comp": 0})
        p["pieces_per_case"] = per or p["pieces_per_case"]
        p["comp" if comp else "ordered"] += int(ln["quantity_pieces"])
    shops, tot_total, tot_paid, counts = [], _Z, _Z, {"PAID": 0, "PARTIALLY_PAID": 0, "UNPAID": 0}
    for n, r in enumerate(ordered, 1):
        base = _invoice_row(r)
        tot_total += Decimal(base["total"]); tot_paid += Decimal(base["paid"]); counts[base["payment_status"]] += 1
        items = [{**x, **_split(x["pieces"], x["pieces_per_case"])} for x in per_invoice.get(r["invoice_id"], {}).values()]
        shops.append({"sequence": n, **base, "items": [x for x in items if not x["complementary"]], "complementary_items": [x for x in items if x["complementary"]]})
    summary = []
    for p in products.values():
        per = p["pieces_per_case"]; tot = p["ordered"] + p["comp"]
        summary.append({"product_id": p["product_id"], "name": p["name"], "code": p["code"], "brand": p["brand"], "image_file_id": p["image_file_id"], "pieces_per_case": per,
                        "ordered": _split(p["ordered"], per), "complementary": _split(p["comp"], per), "total": _split(tot, per)})
    summary.sort(key=lambda x: (x["brand"] is None, (x["brand"] or "").lower(), (x["name"] or "").lower()))   # grouped by brand (no brand last), then by name
    brands: list[dict] = []
    for x in summary:
        if not brands or brands[-1]["brand"] != x["brand"]:
            brands.append({"brand": x["brand"], "product_count": 0, "ordered_pieces": 0, "complementary_pieces": 0, "total_pieces": 0, "cases": 0, "loose": 0})
        b = brands[-1]
        b["product_count"] += 1; b["ordered_pieces"] += x["ordered"]["pieces"]; b["complementary_pieces"] += x["complementary"]["pieces"]; b["total_pieces"] += x["total"]["pieces"]
        b["cases"] += x["total"]["cases"]; b["loose"] += x["total"]["loose"]   # each product keeps its own pieces per case; the subtotal adds the cases and the loose pieces as shown
    ordered_pieces = sum(p["ordered"] for p in products.values()); comp_pieces = sum(p["comp"] for p in products.values())
    return {"products": summary, "brands": brands, "shops": shops,
            "totals": {"invoice_count": len(shops), "shop_count": len({s["customer_id"] for s in shops}), "invoice_total": _money(tot_total), "paid": _money(tot_paid),
                       "due": _money(max(tot_total - tot_paid, _Z)), "paid_count": counts["PAID"], "partially_paid_count": counts["PARTIALLY_PAID"], "unpaid_count": counts["UNPAID"],
                       "ordered_pieces": ordered_pieces, "complementary_pieces": comp_pieces, "total_pieces": ordered_pieces + comp_pieces,
                       "complementary_value": "0.00"}}   # complimentary quantities carry no price and are never payable


def _add_collection(db: Session, report: dict, invoice_ids: list, as_of) -> None:
    """What to collect: each shop's unpaid older bills (issued before this dispatch, not on it) plus what is unpaid on the bills being carried. Payments as recorded now."""
    rows = db.execute(text(f"""select i.customer_id, i.invoice_number, greatest(v.grand_total - {_PAID}, 0) as due
              from invoices i join invoice_versions v on v.id = i.current_version_id
             where i.customer_id = any(:cust) and not (i.id = any(:ids)) and i.status in ('ISSUED', 'REVISION_PENDING', 'ACKNOWLEDGED') and i.issued_at <= :as_of
               and v.grand_total - {_PAID} > 0 order by i.issued_at, i.invoice_number"""),
                      {"cust": list({s["customer_id"] for s in report["shops"]}), "ids": invoice_ids, "as_of": as_of}).all()
    older: dict = {}
    for customer_id, number, due in rows:
        older.setdefault(customer_id, []).append({"invoice_number": number, "due": _money(due)})
    total = _Z
    for customer_id in {s["customer_id"] for s in report["shops"]}:
        bills = older.get(customer_id, [])
        previous = sum((Decimal(b["due"]) for b in bills), _Z)
        mine = [s for s in report["shops"] if s["customer_id"] == customer_id]
        now = sum((Decimal(s["due"]) for s in mine), _Z)
        total += previous
        for s in mine:
            s["previous_due"] = _money(previous); s["previous_bills"] = bills; s["shop_to_collect"] = _money(previous + now)
    report["totals"]["previous_due"] = _money(total)
    report["totals"]["to_collect"] = _money(total + Decimal(report["totals"]["due"]))


# ---- picking invoices ----------------------------------------------------------------------------------------------------------------------------------

def eligible_invoices(db: Session, principal: Principal, *, route_ids: list[UUID], all_routes: bool, date_from: date | None, date_to: date | None, search: str | None, limit: int) -> dict:
    """Nothing is listed until the caller applies a filter (routes / All Routes, a date or a search), so the screen never dumps every invoice."""
    search = (search or "").strip()
    if not (route_ids or all_routes or date_from or date_to or search):
        return {"items": [], "total": 0, "filter_required": True}
    where, p = [_ELIGIBLE], {"lim": limit}
    if route_ids:
        where.append(f"{_ROUTE_OF} = any(:rids)"); p["rids"] = route_ids
    if date_from:
        where.append(f"{_DATE} >= :df"); p["df"] = date_from
    if date_to:
        where.append(f"{_DATE} <= :dt"); p["dt"] = date_to
    if search:
        where.append("(i.invoice_number ilike :q or c.shop_name ilike :q or c.owner_name ilike :q or c.customer_code ilike :q or c.phone ilike :q)"); p["q"] = f"%{search}%"
    w = " where " + " and ".join(where)
    total = db.execute(text(f"select count(*) {_BASE}{w}"), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"select {_COLS} {_BASE}{w} order by {_DATE} desc, i.invoice_number desc limit :lim"), p).mappings()]
    by_inv: dict[UUID, list] = {}
    for ln in _lines_for(db, [r["invoice_id"] for r in rows]):
        per = ln["pieces_per_case"] or None
        by_inv.setdefault(ln["invoice_id"], []).append({"name": ln["name"], "complementary": ln["line_type"] == "COMPLEMENTARY", **_split(int(ln["quantity_pieces"]), per)})
    return {"items": [{**_invoice_row(r), "products": by_inv.get(r["invoice_id"], [])} for r in rows], "total": total, "filter_required": False}


def preview(db: Session, ids: list[UUID]) -> dict:
    ids = _clean_ids(ids)
    rep = build_report(db, ids)
    if len(rep["shops"]) != len(ids):
        raise not_found("One of the selected invoices")
    return rep


def _clean_ids(ids: list[UUID]) -> list[UUID]:
    out = list(dict.fromkeys(ids))
    if not out:
        raise bad_request("NO_INVOICES", "Select at least one invoice")
    if len(out) > MAX_INVOICES:
        raise bad_request("TOO_MANY_INVOICES", f"Select at most {MAX_INVOICES} invoices for one dispatch")
    return out


# ---- confirming ------------------------------------------------------------------------------------------------------------------------------------------

def _next_number(db: Session, day: date) -> str:
    n = db.execute(text("insert into dispatch_day_counters (day, last_no) values (:d, 1) on conflict (day) do update set last_no = dispatch_day_counters.last_no + 1 returning last_no"), {"d": day}).scalar_one()
    return f"DSP-{day:%Y%m%d}-{n:03d}"


def _message(shop: str, agency: str, total: str, paid: str, due: str, when: str, comp: list[dict]) -> str:
    m = f"Hello {shop}, your order from {agency} is scheduled for delivery {when}. Order amount: Rs.{total}. Amount already paid: Rs.{paid}. Balance payable: Rs.{due}."
    if comp:
        m += " Complimentary items at no charge: " + ", ".join(f"{c['name']} ({qty.describe(c['pieces'], c['pieces_per_case'])})" for c in comp) + "."
    return m + (" Please keep the balance amount ready. Thank you." if Decimal(due) > 0 else " No balance is due. Thank you.")


def _take_order_stock(db: Session, dispatch_id: UUID, invoice_ids: list) -> None:
    """Goods leaving on a dispatch leave the godown: whatever each order still holds reserved is released through order_fulfil, the single deduction."""
    rows = db.execute(text("""select oi.order_id, oi.id, coalesce(oi.prepared_pieces, oi.quantity_pieces) - oi.fulfilled_pieces as pieces from order_items oi
                               where oi.order_id in (select order_id from invoices where id = any(:ids) and order_id is not null)
                                 and coalesce(oi.prepared_pieces, oi.quantity_pieces) > oi.fulfilled_pieces order by oi.order_id, oi.id"""), {"ids": invoice_ids}).all()
    orders: dict = {}
    for order_id, item_id, pieces in rows:
        orders.setdefault(order_id, []).append({"orderItemId": str(item_id), "pieces": int(pieces)})
    for order_id, lines in orders.items():
        db.execute(text("select order_fulfil(:o, :k, 'GODOWN', null, cast(:l as jsonb))"), {"o": order_id, "k": f"dispatch:{dispatch_id}:{order_id}", "l": json.dumps(lines)})


def _notify_salesmen(db: Session, dispatch_id: UUID, number: str, salesman, vehicle_id: UUID, report: dict, invoice_ids: list) -> None:
    """In-app notice to the dispatch's salesman and everyone assigned to the vehicle today."""
    people = {r[0] for r in db.execute(text("select salesman_id from vehicle_assignments where vehicle_id = :v and assigned_from <= now() and (assigned_to is null or assigned_to > now())"), {"v": vehicle_id})}
    if salesman:
        people.add(salesman)
    if not people:
        return
    sheet = {"shops": [dict(s) for s in report["shops"]], "totals": dict(report["totals"])}
    _add_collection(db, sheet, invoice_ids, datetime.now(IST))
    notify(db, people, title=f"Dispatch {number}: {len(invoice_ids)} bill(s) to deliver", body=f"Amount to collect: Rs {sheet['totals']['to_collect']}",
           kind="DISPATCH_ASSIGNED", ref_type="route_dispatch", ref_id=dispatch_id, dedupe=f"dispatch:{dispatch_id}")


def create_dispatch(db: Session, principal: Principal, req, key: str | None) -> tuple[dict, bool]:
    if key:
        old = db.execute(text("select id from route_dispatches where created_by = :u and idempotency_key = :k"), {"u": principal.user_id, "k": key}).scalar()
        if old:
            return get_dispatch(db, principal, old), False
    ids = _clean_ids(req.invoice_ids)
    day = req.dispatch_date or datetime.now(IST).date()
    try:
        veh = db.execute(text("select id, registration_number, active from vehicles where id = :v for update"), {"v": req.vehicle_id}).mappings().first()
        if not veh or not veh["active"]:
            raise bad_request("VEHICLE_UNAVAILABLE", "Choose an active vehicle")
        busy = db.execute(text("select dispatch_number from route_dispatches where vehicle_id = :v and dispatch_date = :d and status = 'OUT_FOR_DELIVERY'"), {"v": req.vehicle_id, "d": day}).scalar()
        if busy:
            raise conflict("DISPATCH_CONFLICT", f"{veh['registration_number']} already has dispatch {busy} out for delivery on {day:%d-%m-%Y}. Complete or cancel it first.")
        assigned = [r[0] for r in db.execute(text("select salesman_id from vehicle_assignments where vehicle_id = :v and assigned_from <= now() and (assigned_to is null or assigned_to > now())"), {"v": req.vehicle_id})]
        if not req.salesman_id and len(assigned) > 1:
            raise bad_request("SALESMAN_REQUIRED", "This vehicle has more than one salesman. Choose who takes this dispatch.")
        salesman = req.salesman_id or (assigned[0] if assigned else None)
        if req.salesman_id:
            ok = db.execute(text("select 1 from users u where u.id = :s and u.role = 'SALESMAN' and u.status = 'ACTIVE'"), {"s": req.salesman_id}).first()
            if not ok:
                raise bad_request("SALESMAN_INVALID", "Choose an active salesman")
            if assigned and req.salesman_id not in assigned:
                raise bad_request("SALESMAN_VEHICLE_MISMATCH", "That vehicle is assigned to a different salesman")
        # lock the invoices in a stable order, then re-check eligibility on the locked rows
        db.execute(text("select id from invoices where id = any(:ids) order by id for update"), {"ids": ids})
        ok_rows = {r["invoice_id"]: dict(r) for r in db.execute(text(f"select {_COLS}, {_ROUTE_OF} as rid {_BASE} where i.id = any(:ids) and {_ELIGIBLE}"), {"ids": ids}).mappings()}
        if len(ok_rows) != len(ids):
            gone = [str(x) for x in ids if x not in ok_rows]
            nums = [r[0] or "draft" for r in db.execute(text("select invoice_number from invoices where id = any(:g)"), {"g": [UUID(x) for x in gone]}).all()]
            live = db.execute(text("select 1 from route_dispatch_invoices where invoice_id = any(:g) and state <> 'RELEASED' limit 1"), {"g": [UUID(x) for x in gone]}).first()
            raise conflict("INVOICE_ALREADY_DISPATCHED" if live else "INVOICE_NOT_ELIGIBLE",
                           ("Already on another dispatch or delivered: " if live else "Not eligible for dispatch (not issued, cancelled or already delivered): ") + ", ".join(nums))
        route_ids = list(dict.fromkeys(r["route_id"] for r in ok_rows.values() if r["route_id"]))
        if req.route_ids:
            extra = [r["shop_name"] for r in ok_rows.values() if r["route_id"] not in set(req.route_ids)]
            if extra:
                raise bad_request("ROUTE_MISMATCH", "These shops are not on the selected routes: " + ", ".join(extra[:5]))
        number = _next_number(db, day)
        did = uuid4()
        db.execute(text("insert into route_dispatches (id, dispatch_number, dispatch_date, vehicle_id, salesman_id, notes, idempotency_key, created_by) values (:i, :n, :d, :v, :s, :no, :k, :u)"),
                   {"i": did, "n": number, "d": day, "v": req.vehicle_id, "s": salesman, "no": (req.notes or None), "k": key, "u": principal.user_id})
        for rid in route_ids:
            db.execute(text("insert into route_dispatch_routes (dispatch_id, route_id) values (:d, :r)"), {"d": did, "r": rid})
        agency = db.execute(text("select display_name from agency_profile limit 1")).scalar() or "our agency"
        report = build_report(db, ids)
        comp_by = {s["invoice_id"]: s["complementary_items"] for s in report["shops"]}
        provider = bool(getattr(get_settings(), "notify_provider", None))
        when = "today" if day == datetime.now(IST).date() else f"on {day:%d-%m-%Y}"
        for seq, s in enumerate(report["shops"], 1):
            r = ok_rows[s["invoice_id"]]
            di = uuid4()
            db.execute(text("""insert into route_dispatch_invoices (id, dispatch_id, invoice_id, customer_id, route_id, invoice_number, invoice_total, paid_at_dispatch, balance_at_dispatch, sequence)
                               values (:i, :d, :inv, :c, :r, :n, :t, :p, :b, :s)"""),
                       {"i": di, "d": did, "inv": s["invoice_id"], "c": s["customer_id"], "r": r["route_id"], "n": s["invoice_number"], "t": s["total"], "p": s["paid"], "b": s["due"], "s": seq})
            db.execute(text("select delivery_assign(:s)"), {"s": di})        # one traceable delivery per invoice stop (or the unfinished one re-attached)
            phone = (s["phone"] or "").strip()
            status = "NO_PHONE" if not phone else ("PENDING" if provider else "NOT_CONFIGURED")
            db.execute(text("""insert into route_dispatch_notifications (dispatch_id, dispatch_invoice_id, customer_id, channel, recipient_phone, message, status)
                               values (:d, :di, :c, :ch, :ph, :m, :st) on conflict (dispatch_invoice_id, kind) do nothing"""),
                       {"d": did, "di": di, "c": s["customer_id"], "ch": "SMS" if provider else "NONE", "ph": phone or None, "st": status,
                        "m": _message(s["shop_name"], agency, s["total"], s["paid"], s["due"], when, comp_by.get(s["invoice_id"], []))})
        _take_order_stock(db, did, ids)
        _notify_salesmen(db, did, number, salesman, req.vehicle_id, report, ids)
        db.execute(text("insert into route_dispatch_events (dispatch_id, event, note, created_by) values (:d, 'PREPARED', :n, :u)"), {"d": did, "n": f"{len(ids)} invoices", "u": principal.user_id})
        audit(db, actor_id=principal.user_id, action="dispatch.create", entity_type="route_dispatch", entity_id=did, detail={"number": number, "invoices": len(ids), "vehicle": str(req.vehicle_id)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("DISPATCH_CONFLICT", "Another dispatch was prepared at the same moment for one of these invoices or this vehicle. Reload and try again.") from e
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    except AppError:
        db.rollback()
        raise
    events.out_for_delivery(db, principal.user_id, did)
    events.stock_check(db)
    return get_dispatch(db, principal, did), True


def _warnings(db: Session, did: UUID) -> list[str]:
    rows = db.execute(text("""select r.route_name, v.registration_number from route_dispatch_routes dr join routes r on r.id = dr.route_id
            join route_dispatches d on d.id = dr.dispatch_id join vehicles v on v.id = d.vehicle_id where dr.dispatch_id = :d and r.vehicle_id is not null and r.vehicle_id <> d.vehicle_id"""), {"d": did}).all()
    return [f"Route {n} normally uses a different vehicle than {v}." for n, v in rows]


_HEAD = """select d.id, d.dispatch_number, d.dispatch_date, d.status, d.notes, d.vehicle_id, v.registration_number, v.vehicle_name, d.salesman_id, u.full_name as salesman_name,
       d.created_at, d.completed_at, d.cancelled_at, d.cancel_reason,
       (select count(*) from route_dispatch_invoices di where di.dispatch_id = d.id) as invoice_count,
       coalesce((select sum(di.invoice_total) from route_dispatch_invoices di where di.dispatch_id = d.id), 0) as invoice_total,
       coalesce((select string_agg(r.route_name, ', ' order by r.route_name) from route_dispatch_routes dr join routes r on r.id = dr.route_id where dr.dispatch_id = d.id), '') as route_names
from route_dispatches d join vehicles v on v.id = d.vehicle_id left join users u on u.id = d.salesman_id"""


def _head(r) -> dict:
    d = dict(r)
    d["invoice_total"] = _money(d["invoice_total"])
    return d


def list_dispatches(db: Session, principal: Principal, *, status: str | None, date_from: date | None, date_to: date | None, search: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("d.status = :st"); p["st"] = status
    if date_from:
        where.append("d.dispatch_date >= :df"); p["df"] = date_from
    if date_to:
        where.append("d.dispatch_date <= :dt"); p["dt"] = date_to
    if search and search.strip():
        where.append("""(d.dispatch_number ilike :q or v.registration_number ilike :q or exists (select 1 from route_dispatch_invoices di join customers c on c.id = di.customer_id
                         where di.dispatch_id = d.id and (di.invoice_number ilike :q or c.shop_name ilike :q)))""")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text(f"select count(*) from route_dispatches d join vehicles v on v.id = d.vehicle_id{w}"), p).scalar_one()
    rows = [_head(r) for r in db.execute(text(f"{_HEAD}{w} order by d.dispatch_date desc, d.created_at desc limit :lim offset :off"), p).mappings()]
    return {"items": rows, "total": total}


def get_dispatch(db: Session, principal: Principal, dispatch_id: UUID) -> dict:
    head = db.execute(text(f"{_HEAD} where d.id = :i"), {"i": dispatch_id}).mappings().first()
    if not head:
        raise not_found("Dispatch")
    ids = [r[0] for r in db.execute(text("select invoice_id from route_dispatch_invoices where dispatch_id = :d order by sequence"), {"d": dispatch_id}).all()]
    out = _head(head)
    out["report"] = build_report(db, ids)
    out["deliveries"] = [dict(r) for r in db.execute(text("""select di.invoice_id, d.id as delivery_id, d.status, di.invoice_total,
            coalesce((select sum(p.amount) from payments p where p.context_invoice_id = di.invoice_id and p.status in ('PENDING','CONFIRMED') and p.payment_method = 'CASH'), 0)::numeric(14,2) as cash,
            coalesce((select sum(p.amount) from payments p where p.context_invoice_id = di.invoice_id and p.status in ('PENDING','CONFIRMED') and p.payment_method <> 'CASH'), 0)::numeric(14,2) as upi,
            coalesce((select sum(p.amount) from payments p where p.context_invoice_id = di.invoice_id and p.status = 'PENDING'), 0)::numeric(14,2) as waiting
        from route_dispatch_invoices di left join deliveries d on d.dispatch_invoice_id = di.id where di.dispatch_id = :d order by di.sequence"""), {"d": dispatch_id}).mappings()]
    if principal.is_staff:          # balances are for the admin and the office only: a salesman's account cannot read every payment, so his figure would be wrong
        _add_collection(db, out["report"], ids, head["created_at"])
    states = {r[0]: (r[1], r[2], r[3]) for r in db.execute(text("select invoice_id, state, paid_at_dispatch, balance_at_dispatch from route_dispatch_invoices where dispatch_id = :d"), {"d": dispatch_id}).all()}
    deliveries = {r["invoice_id"]: dict(r) for r in db.execute(text("""select d.invoice_id, d.id, d.delivery_number, d.status, d.attempts_used, d.attempt_limit, d.review_required from deliveries d
            join route_dispatch_invoices di on di.invoice_id = d.invoice_id and di.dispatch_id = :d where d.dispatch_id = :d or d.id in (select id from deliveries where invoice_id = di.invoice_id and closed_at is null)"""), {"d": dispatch_id}).mappings()}
    how = modes_of(db, list(states))
    for s in out["report"]["shops"]:
        st, paid0, bal0 = states[s["invoice_id"]]
        s["paid_by"] = how.get(s["invoice_id"])
        s["delivery_status"] = st; s["delivery"] = deliveries.get(s["invoice_id"]); s["paid_at_dispatch"] = _money(paid0); s["balance_at_dispatch"] = _money(bal0)
    out["routes"] = [dict(r) for r in db.execute(text("select r.id, r.route_name, r.route_code from route_dispatch_routes dr join routes r on r.id = dr.route_id where dr.dispatch_id = :d order by r.route_name"), {"d": dispatch_id}).mappings()]
    out["events"] = [dict(r) for r in db.execute(text("select e.event, e.note, e.created_at, u.full_name as by_name from route_dispatch_events e left join users u on u.id = e.created_by where e.dispatch_id = :d order by e.created_at"), {"d": dispatch_id}).mappings()]
    out["notifications"] = [dict(r) for r in db.execute(text("""select n.id, n.customer_id, c.shop_name, n.channel, n.recipient_phone, n.message, n.status, n.sent_at from route_dispatch_notifications n
                              join customers c on c.id = n.customer_id where n.dispatch_id = :d order by c.shop_name"""), {"d": dispatch_id}).mappings()] if principal.is_staff else []
    out["warnings"] = _warnings(db, dispatch_id)
    return out


def _transition(db: Session, principal: Principal, dispatch_id: UUID, *, to: str, reason: str | None) -> dict:
    try:
        d = db.execute(text("select id, status from route_dispatches where id = :i for update"), {"i": dispatch_id}).mappings().first()
        if not d:
            raise not_found("Dispatch")
        if to == "COMPLETED" and d["status"] == "COMPLETED" and [r[0] for r in db.execute(text("select note from route_dispatch_events where dispatch_id = :i and event = 'COMPLETED'"), {"i": dispatch_id})] == ["all bills delivered"]:
            db.execute(text("insert into route_dispatch_events (dispatch_id, event, note, created_by) values (:i, 'COMPLETED', 'confirmed by the office', :u)"), {"i": dispatch_id, "u": principal.user_id})
            audit(db, actor_id=principal.user_id, action="dispatch.completed", entity_type="route_dispatch", entity_id=dispatch_id, detail={"finished_by": "last delivery"})
            db.commit()          # its last delivery already finished it: the office's first press is recorded and succeeds
            return get_dispatch(db, principal, dispatch_id)
        if d["status"] != "OUT_FOR_DELIVERY":
            raise conflict("DISPATCH_NOT_ACTIVE", f"This dispatch is already {d['status'].lower().replace('_', ' ')}")
        if to == "COMPLETED":
            db.execute(text("update route_dispatches set status = 'COMPLETED', completed_at = now(), completed_by = :u where id = :i"), {"u": principal.user_id, "i": dispatch_id})
            db.execute(text("select delivery_dispatch_close(:i, 'COMPLETE')"), {"i": dispatch_id})     # refuses while a stop has no outcome; the stops are settled from their deliveries
        else:
            db.execute(text("update route_dispatches set status = 'CANCELLED', cancelled_at = now(), cancelled_by = :u, cancel_reason = :r where id = :i"), {"u": principal.user_id, "r": reason, "i": dispatch_id})
            db.execute(text("select delivery_dispatch_close(:i, 'CANCEL')"), {"i": dispatch_id})      # untouched deliveries are cancelled, unfinished ones wait for the next dispatch; the invoices become selectable again
            db.execute(text("select dispatch_stock_return(:i)"), {"i": dispatch_id})             # order goods taken by this dispatch go back to the godown, reserved again
        db.execute(text("insert into route_dispatch_events (dispatch_id, event, note, created_by) values (:i, :e, :n, :u)"), {"i": dispatch_id, "e": to, "n": reason, "u": principal.user_id})
        audit(db, actor_id=principal.user_id, action=f"dispatch.{to.lower()}", entity_type="route_dispatch", entity_id=dispatch_id, detail={"reason": reason} if reason else {})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    except AppError:
        db.rollback()
        raise
    return get_dispatch(db, principal, dispatch_id)


def complete_dispatch(db: Session, principal: Principal, dispatch_id: UUID) -> dict:
    return _transition(db, principal, dispatch_id, to="COMPLETED", reason=None)


def cancel_dispatch(db: Session, principal: Principal, dispatch_id: UUID, reason: str) -> dict:
    if not (reason or "").strip():
        raise bad_request("REASON_REQUIRED", "Give a reason for cancelling the dispatch")
    return _transition(db, principal, dispatch_id, to="CANCELLED", reason=reason.strip())


def vehicle_options(db: Session) -> list[dict]:
    """Active vehicles with the salesman currently assigned (the dispatch screens use this for the vehicle dropdown)."""
    return [dict(r) for r in db.execute(text("""select v.id, v.registration_number, v.vehicle_name,
                   case when count(u.id) = 1 then (array_agg(u.id))[1] end as salesman_id, string_agg(u.full_name, ', ' order by a.assigned_from, u.full_name) as salesman_name,
                   coalesce(json_agg(json_build_object('id', u.id, 'name', u.full_name) order by a.assigned_from, u.full_name) filter (where u.id is not null), '[]'::json) as salesmen
            from vehicles v left join vehicle_assignments a on a.vehicle_id = v.id and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now())
            left join users u on u.id = a.salesman_id where v.active group by v.id order by v.registration_number"""), {}).mappings()]
