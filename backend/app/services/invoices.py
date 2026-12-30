"""Invoices: drafts, issue, cancel / re-issue, payments, PDF and secure share links.

The rules live in the database (migration 0015): this module validates the request, turns "cases + loose pieces" into pieces, defaults a missing rate from the
APPROVED price (never invents one), calls the SECURITY DEFINER functions, and renders / stores the PDF. An invoice never touches stock; an issued invoice is
an immutable snapshot. There is no invoice-tax switch: no tax is calculated, and an invoice is never blocked for a missing HSN code or GST rule.
"""
import hashlib
import json
import logging
import secrets
from datetime import datetime, timezone
from decimal import Decimal
from urllib.parse import quote
from uuid import UUID, uuid4

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core.errors import AppError, bad_request, conflict, not_found
from app.domain.invoice_calc import amount_in_words, describe_product, money, piece_rate
from app.security.principal import Principal
from app.core import quantity as qty
from app.services import order_prep
from app.services.inventory import _case_size, _sqlstate, sellable_pieces, translate
from app.services.invoice_pdf import render_invoice_pdf
from app.services.payments import modes_of
from app.storage.supabase import SupabaseStorage

log = logging.getLogger("inaivo.invoices")

DISPLAY_STATUS = """case when i.status = 'CANCELLED' then 'CANCELLED' when i.status = 'DRAFT' then 'DRAFT'
                         when v.payment_status = 'PAID' then 'PAID' when v.payment_status = 'PARTIALLY_PAID' then 'PARTIALLY_PAID' else 'ISSUED' end"""


def _translate(e: DBAPIError) -> AppError:
    if _sqlstate(e) == "40001":
        return conflict("STALE_DRAFT", "This draft was changed by someone else. Reload it and try again.")
    return translate(e)


def _run(db: Session, principal: Principal, sql: str, params: dict, *, action: str, invoice_id: UUID | None = None, detail: dict | None = None):
    try:
        result = db.execute(text(sql), params).scalar()
        audit(db, actor_id=principal.user_id, action=action, entity_type="invoice", entity_id=invoice_id or (result if isinstance(result, UUID) else None), detail=detail or {})
        db.commit()
        return result
    except DBAPIError as e:
        db.rollback()
        raise _translate(e) from e


# ---- lines -----------------------------------------------------------------------------------------------------------------------------------------------------

def _approved_case_price(db: Session, product_id: UUID) -> Decimal | None:
    return db.execute(text("""select full_case_price from product_prices where product_id = :p and approval_status = 'APPROVED' and effective_from <= now()
                              and (effective_to is null or effective_to > now()) order by effective_from desc limit 1"""), {"p": product_id}).scalar()


def _build_lines(db: Session, lines, actor: UUID | None = None, existing: dict | None = None) -> list[dict]:
    """existing maps (product, pieces) of this draft's complementary lines to who authorised them and when, so re-saving keeps the original authorisation."""
    out = []
    for ln in lines:
        ppc = _case_size(db, ln.product_id)
        if not ppc:
            raise bad_request("NO_CASE_SIZE", "A product on this invoice has no case size, so it cannot be invoiced per case")
        if ln.line_type == "COMPLEMENTARY":
            rate = Decimal(0)
        elif ln.rate_per_case is not None:
            rate = ln.rate_per_case
        else:
            rate = _approved_case_price(db, ln.product_id)
            if rate is None:
                name = db.execute(text("select name from products where id = :p"), {"p": ln.product_id}).scalar() or "A product"
                raise bad_request("NO_APPROVED_PRICE", f"{name} has no approved price: enter the rate for this invoice, or have the price approved")
        pcs = ln.cases * int(ppc) + ln.pieces
        row = {"product_id": str(ln.product_id), "quantity_pieces": pcs, "rate_per_case": str(rate), "line_type": ln.line_type,
               "order_item_id": str(ln.order_item_id) if ln.order_item_id else None}
        if ln.line_type == "COMPLEMENTARY":
            by, at = (existing or {}).get((str(ln.product_id), pcs), (actor, None))
            row["authorised_by"], row["authorised_at"] = (str(by) if by else None), (at.isoformat() if at else None)
        out.append(row)
    return out


def check_manual_stock(db: Session, lines) -> None:
    """A bill typed in by hand takes goods out of the godown, so it may not ask for more than the godown can still sell (stock not already promised to confirmed
    orders). The check never moves stock: an invoice stays a document. Per-product advisory locks (the same ones loading uses) make the read consistent with a load
    that is committing at the same moment. Ordered and complementary lines of one product are added together."""
    want: dict[UUID, int] = {}
    for ln in lines or []:
        ppc = _case_size(db, ln.product_id)
        if not ppc:
            continue   # _build_lines reports a product without a case size
        want[ln.product_id] = want.get(ln.product_id, 0) + ln.cases * int(ppc) + ln.pieces
    if not want:
        return
    for pid in sorted(want, key=str):
        db.execute(text("select pg_advisory_xact_lock(hashtextextended(:k, 0))"), {"k": f"stock:{pid}:GODOWN"})
    got = sellable_pieces(db, list(want))
    for pid, total in want.items():
        have = max(0, got.get(pid, 0))
        if total > have:
            name = db.execute(text("select name from products where id = :p"), {"p": pid}).scalar() or "This product"
            ppc = _case_size(db, pid)
            raise conflict("INSUFFICIENT_STOCK", f"{name}: only {qty.describe(have, int(ppc) if ppc else None)} {'is' if have == 1 else 'are'} available in the godown. Requested quantity exceeds available stock.")


def lookup_products(db: Session, search: str | None, limit: int | None = 40) -> list[dict]:
    # limit=None returns every matching product (SQL "limit null"): the invoice screen shows the whole billable catalogue
    """Approved products that have a case size, with the approved rate per case when one exists (never a guess), brand, picture and the pieces the godown can still sell.
    Used by Create Bill and the draft editor."""
    like = f"%{(search or '').strip()}%"
    rows = db.execute(text("""select p.id as product_id, p.product_code, p.name, p.hsn_code, o.piece_quantity as pieces_per_case, br.name as brand, p.image_file_id,
                  (select pp.full_case_price from product_prices pp where pp.product_id = p.id and pp.approval_status = 'APPROVED' and pp.effective_from <= now()
                      and (pp.effective_to is null or pp.effective_to > now()) order by pp.effective_from desc limit 1) as rate_per_case,
                  (select pp.piece_mrp from product_prices pp where pp.product_id = p.id and pp.approval_status = 'APPROVED' and pp.effective_from <= now()
                      and (pp.effective_to is null or pp.effective_to > now()) order by pp.effective_from desc limit 1) as piece_mrp
           from products p join product_packaging_options o on o.product_id = p.id and o.unit_code = 'CASE' and o.active left join brands br on br.id = p.brand_id
           where p.status = 'APPROVED' and (:e or p.name ilike :s or p.product_code ilike :s or br.name ilike :s) order by p.name limit :n"""), {"s": like, "e": not (search or "").strip(), "n": limit}).mappings().all()
    sell = sellable_pieces(db, [r["product_id"] for r in rows])
    return [{**dict(r), "sellable_pieces": max(0, sell.get(r["product_id"], 0))} for r in rows]


def lookup_customers(db: Session, search: str | None, limit: int = 40, route_id: UUID | None = None) -> list[dict]:
    """Active shops by name, owner, phone or customer ID, optionally only those on one route (their own route, or an effective route assignment)."""
    like = f"%{(search or '').strip()}%"
    rows = db.execute(text("""select c.id, c.shop_name, c.owner_name, c.customer_code, c.city, c.phone, c.route_id, r.route_name, r.route_code
           from customers c left join routes r on r.id = c.route_id
           where c.status = 'ACTIVE' and (:e or c.shop_name ilike :s or c.owner_name ilike :s or c.customer_code ilike :s or c.phone ilike :s)
             and (cast(:r as uuid) is null or c.route_id = :r or exists (select 1 from customer_route_assignments a where a.customer_id = c.id and a.route_id = :r
                  and a.effective_from <= current_date and (a.effective_to is null or a.effective_to >= current_date)))
           order by c.shop_name limit :n"""), {"s": like, "e": not (search or "").strip(), "n": limit, "r": route_id}).mappings().all()
    return [dict(r) for r in rows]


# ---- reading ---------------------------------------------------------------------------------------------------------------------------------------------------

_SELECT = f"""
select i.id, i.invoice_number, i.status, {DISPLAY_STATUS} as display_status, i.customer_id, c.shop_name, c.owner_name, c.customer_code,
       i.order_id, o.order_number, i.source_type, i.invoice_date, i.issued_at, i.created_at, i.updated_at, i.vehicle_number, i.notes,
       i.cancelled_at, i.cancel_reason, i.replaces_invoice_id, rep.invoice_number as replaces_number,
       (select r.id from invoices r where r.replaces_invoice_id = i.id and r.status <> 'CANCELLED' limit 1) as replaced_by_id,
       i.current_version_id as version_id, v.version_number, v.subtotal, v.cgst_total, v.sgst_total, v.igst_total, v.round_off,
       v.grand_total, v.balance_payable, v.credit_available, v.amount_payable, v.payment_status, v.snapshot,
       v.discount_total, v.discount_type, v.discount_value, v.discount_reason, v.discount_source, v.discount_applied_at, du.full_name as discount_applied_by_name,
       ps.received_on_invoice, ps.paid_total, ps.pending_on_invoice
from invoices i join v_invoice_payment_summary ps on ps.invoice_id = i.id join customers c on c.id = i.customer_id left join orders o on o.id = i.order_id left join invoices rep on rep.id = i.replaces_invoice_id
left join invoice_versions v on v.id = i.current_version_id left join users du on du.id = v.discount_applied_by
"""


def _parties_live(db: Session, customer_id: UUID) -> tuple[dict, dict]:
    ag = db.execute(text("""select legal_name, display_name, address_line1, address_line2, locality, city, district, state, postal_code, phone, email, gstin, fssai_number, upi_id,
                                   to_jsonb(agency_profile) ->> 'upi_payee_name' as upi_payee_name,   -- null until migration 0017 is applied
                                   to_jsonb(agency_profile) ->> 'bank_name' as bank_name, to_jsonb(agency_profile) ->> 'bank_account_number' as bank_account_number,
                                   to_jsonb(agency_profile) ->> 'bank_ifsc' as bank_ifsc,   -- null until migration 0038 is applied
                                   invoice_footer, invoice_declaration, logo_file_id from agency_profile limit 1""")).mappings().first()
    by = db.execute(text("""select c.shop_name, c.owner_name, c.customer_code, c.phone, c.address, c.city, c.postal_code, c.gstin, c.state, r.route_name as route
                            from customers c left join routes r on r.id = c.route_id where c.id = :c"""), {"c": customer_id}).mappings().first()
    ag = dict(ag) if ag else {}
    return ag, dict(by) if by else {}


def _frozen_agency(snapshot: dict) -> dict:
    """THE rule for an issued invoice's agency block (shown by the on-screen sheet, the preview / print / download PDF and the shared-link PDF alike): exactly what was frozen into the
    invoice-version snapshot when it was issued, and nothing from today's Agency Profile. A key the snapshot never had (for example the bank details of an invoice issued before
    migration 0041) stays absent: it is never filled in from the live profile, so the sheet and every PDF print the same thing and the printed document never silently changes.
    The proprietor's name is never part of an invoice, even in older snapshots."""
    return {k: v for k, v in (snapshot.get("agency") or {}).items() if k != "owner_name"}


def _blank(v) -> bool:
    return v is None or not str(v).strip()


def _live_blockers(db: Session, invoice_id: UUID) -> list[str]:
    """What stops this DRAFT being issued, judged the way issuing judges it: the only blocker is a missing invoice prefix in the Agency Profile (invoice_blockers() in the database).
    There is no tax switch, so a missing HSN code, GST rule or place of supply never blocks an invoice. The HSN code stays on the product and on each invoice line as information."""
    prefix = db.execute(text("select invoice_prefix from agency_profile limit 1")).scalar()
    if _blank(prefix):
        return ["Set the invoice prefix in the Agency Profile first"]
    return []


def get_invoice(db: Session, principal: Principal, invoice_id: UUID, redact: bool = True) -> dict:
    row = db.execute(text(_SELECT + " where i.id = :i"), {"i": invoice_id}).mappings().first()   # row-level security hides other customers' invoices and every draft from non-staff
    if row is None:
        raise not_found("Invoice")
    inv = dict(row)
    lines = [dict(r) for r in db.execute(text("""select line_no, product_id, product_code_snapshot as product_code, product_name_snapshot as product_name, hsn_code_snapshot as hsn_code,
                  quantity_pieces, pieces_per_case, rate_per_case, unit_price, piece_mrp, piece_rate, line_total, tax_rate, cgst_amount, sgst_amount, igst_amount, line_type, order_item_id, discount as discount_share, authorised_at,
                  (select u.full_name from users u where u.id = authorised_by) as authorised_by_name
           from invoice_items where invoice_version_id = :v order by line_no nulls last, id"""), {"v": inv["version_id"]}).mappings()]
    inv["lines"] = lines
    inv["outstanding"] = inv["grand_total"] - inv["paid_total"] if inv["grand_total"] is not None and inv["status"] != "DRAFT" else None
    inv["previous_outstanding"] = inv["balance_payable"] if inv["status"] != "DRAFT" or inv["balance_payable"] is not None else None
    inv["total_payable"] = inv["amount_payable"]
    inv["return_credit"] = db.execute(text("select invoice_return_credit(:i)"), {"i": invoice_id}).scalar_one()
    inv["remaining_balance"] = (inv["amount_payable"] - inv["received_on_invoice"] - inv["return_credit"]) if inv["amount_payable"] is not None else None
    inv["payments"] = []
    if principal.role == "CUSTOMER":   # a customer sees the payments against their own invoice (row-level security already limits which invoices they can open)
        inv["payments"] = [dict(r) for r in db.execute(text("""select p.id, p.payment_reference, p.payment_method as method, a.allocated_amount as amount, p.transaction_reference as reference, p.received_at
                  from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = :i and p.status = 'CONFIRMED' order by p.received_at"""), {"i": invoice_id}).mappings()]
    if principal.is_staff:
        inv["payments"] = [dict(r) for r in db.execute(text("""select p.id, p.payment_reference, p.payment_method as method, a.allocated_amount as amount, p.transaction_reference as reference, p.received_at
                  from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = :i and p.status = 'CONFIRMED' order by p.received_at"""), {"i": invoice_id}).mappings()]
        if inv["status"] == "DRAFT":
            blockers = _live_blockers(db, invoice_id)
            inv["blockers"], inv["can_issue"] = blockers, not blockers
    else:
        inv.pop("notes", None)
    inv["money_waiting"] = (inv.get("pending_on_invoice") or 0) > 0   # kept even for salesmen: it only says "already entered", so it is not entered twice
    if redact and principal.role == "SALESMAN":   # salesmen see the invoice, not the balances behind it (the printed document itself is unchanged)
        for k in ("previous_outstanding", "total_payable", "remaining_balance", "received_on_invoice", "pending_on_invoice"):
            inv[k] = None
    inv["is_snapshot"] = inv["status"] != "DRAFT" and bool(inv["snapshot"])
    if inv["status"] == "DRAFT" or not inv["snapshot"]:
        ag, by = _parties_live(db, inv["customer_id"])
        inv["agency"], inv["buyer"], inv["tax_enabled"] = ag, by, False   # a draft never carries tax: there is no tax switch any more
    else:
        inv["agency"], inv["buyer"], inv["tax_enabled"] = _frozen_agency(inv["snapshot"]), inv["snapshot"]["buyer"], bool(inv["snapshot"].get("tax_enabled"))
    inv.pop("snapshot", None)
    inv["amount_in_words"] = amount_in_words(inv["grand_total"]) if inv["grand_total"] is not None else None
    inv["agency"] = {k: v for k, v in inv["agency"].items() if k != "owner_name"}   # older snapshots carry the proprietor: it is never part of an invoice
    if redact and principal.role == "SALESMAN":   # a salesman collects against the invoice; the agency's bank account is not his to see
        inv["agency"] = {k: v for k, v in inv["agency"].items() if k not in ("bank_name", "bank_account_number", "bank_ifsc")}
    return inv


def list_invoices(db: Session, principal: Principal, *, status: str | None, customer_id: UUID | None, search: str | None, date_from, date_to, source: str | None,
                  limit: int, offset: int, kind: str | None = None) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append(f"({DISPLAY_STATUS}) = :st")
        p["st"] = status
    if customer_id:
        where.append("i.customer_id = :cu")
        p["cu"] = customer_id
    if source:
        where.append("i.source_type = :src")
        p["src"] = source
    if kind == "LINE":   # line sales carry their own LS- bill series
        where.append("i.invoice_number like 'LS-%'")
    elif kind == "DIRECT":   # made by hand, not on a salesman's line
        where.append("i.source_type = 'MANUAL' and coalesce(i.invoice_number, '') not like 'LS-%'")
    if date_from:
        where.append("(coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date >= :df")
        p["df"] = date_from
    if date_to:
        where.append("(coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date <= :dt")
        p["dt"] = date_to
    if search and search.strip():
        where.append("(i.invoice_number ilike :q or c.shop_name ilike :q or o.order_number ilike :q or c.customer_code ilike :q)")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    base = "from invoices i join customers c on c.id = i.customer_id left join orders o on o.id = i.order_id left join invoice_versions v on v.id = i.current_version_id" + w
    total = db.execute(text("select count(*) " + base), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"""select i.id, i.invoice_number, i.status, {DISPLAY_STATUS} as display_status, i.customer_id, c.shop_name, c.customer_code, i.order_id, o.order_number,
        i.source_type, coalesce(i.issued_at, i.created_at) as invoice_date, v.grand_total, v.amount_payable
        {base} order by coalesce(i.issued_at, i.created_at) desc, i.invoice_number desc nulls first limit :lim offset :off"""), p).mappings()]
    sums = db.execute(text("select coalesce(sum(v.grand_total) filter (where i.status <> 'CANCELLED' and i.status <> 'DRAFT'), 0) " + base), p).scalar_one()
    return {"items": rows, "total": total, "issued_total": sums}


# ---- drafts and lifecycle --------------------------------------------------------------------------------------------------------------------------------------

def _guard_staff_only(principal: Principal, lines, discount) -> None:
    """Discounts and complementary goods are given by the administrator or office staff only (the API role check, not just the screen)."""
    if discount is not None and discount.type != "NONE" or any(ln.line_type == "COMPLEMENTARY" for ln in (lines or [])):
        from app.services.shop import require_discount_rights
        require_discount_rights(principal)


def _set_discount(db: Session, principal: Principal, invoice_id: UUID, dtype: str, value, reason: str | None, source: str) -> None:
    """Stores the invoice's discount and re-totals the draft in the database (rules and rounding live there). The audit row records who, what and how much was actually taken off."""
    _run(db, principal, "select invoice_set_discount(:i, :t, :v, :r, :s)", {"i": invoice_id, "t": dtype, "v": value, "r": reason, "s": source},
         action="invoice.discount_set", invoice_id=invoice_id, detail={"type": dtype, "value": str(value), "reason": reason, "source": source})
    amount = db.execute(text("select v.discount_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i"), {"i": invoice_id}).scalar()
    audit(db, actor_id=principal.user_id, action="invoice.discount_applied", entity_type="invoice", entity_id=invoice_id,
          detail={"type": dtype, "value": str(value), "amount": str(amount), "reason": reason, "source": source})
    db.commit()


def _apply_initial_discount(db: Session, principal: Principal, invoice_id: UUID, discount, order_linked: bool = False) -> None:
    if discount is not None:
        _set_discount(db, principal, invoice_id, discount.type, discount.value, discount.reason, "INVOICE")
        return
    if principal.role not in ("ADMIN", "OFFICE_STAFF") or order_linked:   # an order-linked invoice takes its discount from the order's preparation only (decision 1); MANUAL drafts keep the shop policy
        return
    pol = db.execute(text("select c.discount_type, c.discount_value from invoices i join customers c on c.id = i.customer_id where i.id = :i"), {"i": invoice_id}).first()
    if pol and pol[0]:
        _set_discount(db, principal, invoice_id, pol[0], pol[1], "Shop discount policy", "CUSTOMER_POLICY")


def create_draft(db: Session, principal: Principal, req, key: str | None) -> tuple[dict, bool]:
    if req.order_id is not None and order_prep.flow_on(db):   # Phase D: with the order workflow on, an order is invoiced only by Issue invoice (atomic); MANUAL invoices have no order and are untouched
        raise conflict("ORDER_DRAFTS_RETIRED", "Order invoices are no longer created as drafts. Use Issue invoice on the order.")
    existing = None
    if req.order_id:
        existing = db.execute(text("select id from invoices where order_id = :o and status <> 'CANCELLED'"), {"o": req.order_id}).scalar()
    if existing is None and key:
        existing = db.execute(text("select id from invoices where created_by = :u and idempotency_key = :k"), {"u": principal.user_id, "k": key}).scalar()
    if not req.order_id and req.lines:
        check_manual_stock(db, req.lines)
    _guard_staff_only(principal, req.lines, req.discount)
    lines = json.dumps(_build_lines(db, req.lines, principal.user_id)) if req.lines else None
    inv_id = _run(db, principal, "select invoice_create_draft(:c, :o, :k, cast(:l as jsonb), :v, :n)",
                  {"c": req.customer_id, "o": req.order_id, "k": key, "l": lines, "v": req.vehicle_number, "n": req.notes}, action="invoice.draft_created",
                  detail={"order_id": str(req.order_id) if req.order_id else None})
    if existing is None:   # a brand-new draft: the invoice's own discount, else the shop's standing policy copied onto it
        _apply_initial_discount(db, principal, inv_id, req.discount, order_linked=bool(req.order_id))
    return get_invoice(db, principal, inv_id), existing is not None


def save_draft(db: Session, principal: Principal, invoice_id: UUID, req) -> dict:
    if req.lines or ("discount" in req.model_fields_set and req.discount is not None):   # R5: quantities and discounts of an order-generated draft are changed only through Order Preparation
        order_prep.refuse_if_order_controlled(db, invoice_id)
    if req.lines and db.execute(text("select source_type from invoices where id = :i"), {"i": invoice_id}).scalar() == "MANUAL":
        check_manual_stock(db, req.lines)
    _guard_staff_only(principal, req.lines, req.discount)
    existing = {(str(r[0]), int(r[1])): (r[2], r[3]) for r in db.execute(text("""select i.product_id, i.quantity_pieces, i.authorised_by, i.authorised_at from invoice_items i
              join invoices v on v.current_version_id = i.invoice_version_id where v.id = :i and i.line_type = 'COMPLEMENTARY'"""), {"i": invoice_id})}
    lines = json.dumps(_build_lines(db, req.lines, principal.user_id, existing)) if req.lines else None
    fields = req.model_fields_set
    cur = db.execute(text("select vehicle_number, notes from invoices where id = :i"), {"i": invoice_id}).first()
    if cur is None:
        raise not_found("Invoice")
    vehicle = req.vehicle_number if "vehicle_number" in fields else cur[0]
    notes = req.notes if "notes" in fields else cur[1]
    _run(db, principal, "select invoice_save_draft(:i, cast(:l as jsonb), :v, :n, :e)", {"i": invoice_id, "l": lines, "v": vehicle, "n": notes, "e": req.expected_updated_at},
         action="invoice.draft_saved", invoice_id=invoice_id, detail={"lines": len(req.lines) if req.lines else None})
    if "discount" in fields and req.discount is not None:
        _set_discount(db, principal, invoice_id, req.discount.type, req.discount.value, req.discount.reason, "INVOICE")
    return get_invoice(db, principal, invoice_id)


def issue_invoice(db: Session, principal: Principal, storage: SupabaseStorage | None, invoice_id: UUID) -> dict:
    # A draft that belongs to an order which has since been cancelled or rejected must never become a real invoice (found in the Phase D audit).
    dead = db.execute(text("select o.status from invoices i join orders o on o.id = i.order_id where i.id = :i and o.status in ('CANCELLED', 'REJECTED')"), {"i": invoice_id}).scalar()
    if dead:
        raise conflict("ORDER_NOT_BILLABLE", f"The order for this invoice is {dead.lower()}, so the invoice cannot be issued. Cancel the draft instead.")
    _run(db, principal, "select invoice_issue_draft(:i)", {"i": invoice_id}, action="invoice.issued", invoice_id=invoice_id)
    events.invoice_issued(db, principal.user_id, invoice_id)
    events.stock_check(db)
    return get_invoice(db, principal, invoice_id)


def cancel_invoice(db: Session, principal: Principal, storage: SupabaseStorage | None, invoice_id: UUID, reason: str | None) -> dict:
    _run(db, principal, "select invoice_cancel(:i, :r)", {"i": invoice_id, "r": (reason or "").strip() or None}, action="invoice.cancelled", invoice_id=invoice_id, detail={"reason": reason})
    return get_invoice(db, principal, invoice_id)


def reissue_invoice(db: Session, principal: Principal, invoice_id: UUID, key: str | None) -> dict:
    new_id = _run(db, principal, "select invoice_reissue_draft(:i, :k)", {"i": invoice_id, "k": key}, action="invoice.reissue_drafted", invoice_id=invoice_id)
    return get_invoice(db, principal, new_id)


def record_payment(db: Session, principal: Principal, invoice_id: UUID, req, key: str | None = None) -> dict:
    _run(db, principal, "select payment_record(:i, :a, :m, :r, :k, false)", {"i": invoice_id, "a": req.amount, "m": req.method, "r": req.reference, "k": key},
         action="invoice.payment_recorded", invoice_id=invoice_id, detail={"amount": str(req.amount), "method": req.method})
    return get_invoice(db, principal, invoice_id)


# ---- PDF -------------------------------------------------------------------------------------------------------------------------------------------------------

def _fetch_logo(db: Session, storage: SupabaseStorage | None, file_id) -> bytes | None:
    if not file_id or storage is None:
        return None
    try:
        row = db.execute(text("select bucket_name, object_path from file_assets where id = :f and upload_status = 'UPLOADED'"), {"f": file_id}).first()
        if row is None:
            return None
        r = storage.get_signed(storage.signed_download_url(row[0], row[1]))
        return r.content if r.status_code == 200 and len(r.content) < 2_000_000 else None
    except Exception:   # noqa: BLE001  a missing logo never blocks an invoice
        return None


def _pdf_line(ln: dict) -> dict:
    """One printed row: Sno | Product Description | Qty | Piece MRP | Piece Rate | Case Rate | Amount. Lines written before migration 0027 have no stored piece MRP / rate:
    the MRP prints as '-' and the piece rate is derived from the case rate (display only; their stored amounts are untouched)."""
    ppc = int(ln["pieces_per_case"] or 1)
    rate = Decimal(str(ln["rate_per_case"] if ln["rate_per_case"] is not None else ln["unit_price"]))
    pr = ln.get("piece_rate")
    return {"line_no": ln["line_no"], "description": describe_product(ln["product_name"], ln["pieces_per_case"], ln["line_type"] == "COMPLEMENTARY"), "hsn": ln["hsn_code"],
            "pieces": int(ln["quantity_pieces"]), "ppc": ppc, "rate": rate, "piece_mrp": None if ln.get("piece_mrp") is None else Decimal(str(ln["piece_mrp"])),
            "piece_rate": Decimal(str(pr)) if pr is not None else piece_rate(rate, ppc), "amount": Decimal(str(ln["line_total"])), "line_type": ln["line_type"]}


def pdf_context(db: Session, storage: SupabaseStorage | None, inv: dict) -> dict:
    """Everything printed (agency block incl. bank details and logo, buyer, lines, tax, totals, payments) is exactly what get_invoice resolved for the on-screen sheet: a DRAFT reads the current
    saved Agency Profile, an ISSUED invoice reads its frozen snapshot. There is no second source, so the sheet, Preview, Print and Download can never differ."""
    agency = inv["agency"]
    lines = [_pdf_line(ln) for ln in inv["lines"]]
    return {"status": inv["status"], "invoice_number": inv["invoice_number"], "invoice_date": inv["issued_at"] or datetime.now(timezone.utc), "agency": agency, "buyer": inv["buyer"],
            "vehicle_number": inv["vehicle_number"], "tax_enabled": inv["tax_enabled"], "lines": lines, "logo": _fetch_logo(db, storage, agency.get("logo_file_id")),
            "totals": {"subtotal": inv["subtotal"], "cgst": inv["cgst_total"], "sgst": inv["sgst_total"], "igst": inv["igst_total"], "round_off": inv["round_off"], "gross": inv["grand_total"],
                       "balance_payable": inv["balance_payable"], "credit_available": inv["credit_available"], "amount_payable": inv["amount_payable"],
                       "discount_total": inv.get("discount_total"), "discount_type": inv.get("discount_type"), "discount_value": inv.get("discount_value"),
                       "received": inv.get("received_on_invoice") or 0, "paid_by": modes_of(db, [inv["id"]]).get(inv["id"]), "return_credit": inv.get("return_credit") or 0}}


def _filename(inv: dict) -> str:
    return f"{inv['invoice_number'] or 'Draft-invoice'}.pdf"


def ensure_pdf(db: Session, storage: SupabaseStorage | None, principal: Principal, invoice_id: UUID) -> tuple[bytes, str, bool]:
    """Returns (pdf bytes, file name, False). The PDF is rendered from the saved invoice every time it is opened or downloaded and is never stored anywhere:
    an issued invoice reads its frozen snapshot, so a regenerated copy is identical to the one issued."""
    inv = get_invoice(db, principal, invoice_id, redact=False)
    return render_invoice_pdf(pdf_context(db, storage, inv)), _filename(inv), False


# ---- sharing ---------------------------------------------------------------------------------------------------------------------------------------------------

def _hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def create_share(db: Session, principal: Principal, storage: SupabaseStorage | None, invoice_id: UUID, hours: int, base_url: str) -> dict:
    inv = get_invoice(db, principal, invoice_id)
    if inv["status"] == "DRAFT":
        raise conflict("NOT_ISSUED", "Only an issued invoice can be shared")
    token = secrets.token_urlsafe(32)
    try:
        expires = db.execute(text("select invoice_share_create(:i, :h, :n)"), {"i": invoice_id, "h": _hash(token), "n": hours}).scalar()
        audit(db, actor_id=principal.user_id, action="invoice.shared", entity_type="invoice", entity_id=invoice_id, detail={"hours": hours})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise _translate(e) from e
    url = f"{base_url.rstrip('/')}/api/v1/public/invoices/{token}/pdf"
    phone = "".join(ch for ch in (inv["buyer"].get("phone") or "") if ch.isdigit())
    wa_phone = ("91" + phone) if len(phone) == 10 else phone
    shop = inv["buyer"].get("shop_name") or ""
    msg = f"Invoice {inv['invoice_number']} for {shop} - total {money(inv['amount_payable'] if inv['amount_payable'] is not None else inv['grand_total'])}. View / download: {url}"
    return {"url": url, "expires_at": expires, "whatsapp_url": f"https://wa.me/{wa_phone}?text={quote(msg, safe='')}" if wa_phone else f"https://wa.me/?text={quote(msg, safe='')}", "message": msg}


def revoke_shares(db: Session, principal: Principal, invoice_id: UUID) -> int:
    n = _run(db, principal, "select invoice_share_revoke(:i)", {"i": invoice_id}, action="invoice.share_revoked", invoice_id=invoice_id)
    return int(n or 0)


def public_pdf(db: Session, storage: SupabaseStorage | None, token: str) -> tuple[bytes, str]:
    """No sign-in: the unguessable token is the credential. Unknown, expired, revoked or cancelled all look identical (404). The PDF is rendered from the saved data."""
    if not (20 <= len(token) <= 200):
        raise not_found("Invoice")
    doc = db.execute(text("select invoice_share_document(:h)"), {"h": _hash(token)}).scalar()
    db.commit()                                                      # the access count is kept even if the rendering below fails
    if not doc or not doc.get("snapshot"):
        raise not_found("Invoice")
    snap = doc["snapshot"]
    lines = [_pdf_line(ln) for ln in doc["lines"]]
    dec = lambda k: None if doc.get(k) is None else Decimal(str(doc[k]))   # noqa: E731
    agency = _frozen_agency(snap)                # a shared link is only ever an ISSUED invoice: its own frozen agency block, same rule as the signed-in PDF and the sheet
    logo = None
    if storage is not None and doc.get("logo"):
        try:
            r = storage.get_signed(storage.signed_download_url(doc["logo"]["bucket"], doc["logo"]["path"]))
            logo = r.content if r.status_code == 200 and len(r.content) < 2_000_000 else None
        except Exception:   # noqa: BLE001  a missing logo never blocks an invoice
            logo = None
    ctx = {"status": doc["status"], "invoice_number": doc["invoice_number"], "invoice_date": datetime.fromisoformat(doc["issued_at"]), "agency": agency, "buyer": snap["buyer"],
           "vehicle_number": doc["vehicle_number"], "tax_enabled": bool(snap.get("tax_enabled")), "lines": lines, "logo": logo,
           "totals": {"subtotal": dec("subtotal"), "cgst": dec("cgst_total"), "sgst": dec("sgst_total"), "igst": dec("igst_total"), "round_off": dec("round_off"), "gross": dec("grand_total"),
                      "balance_payable": dec("balance_payable"), "credit_available": dec("credit_available"), "amount_payable": dec("amount_payable"),
                      "discount_total": dec("discount_total"), "discount_type": doc.get("discount_type"), "discount_value": dec("discount_value"), "received": dec("received") or 0,
                      "return_credit": db.execute(text("select invoice_return_credit_by_number(:n)"), {"n": doc["invoice_number"]}).scalar_one()}}
    return render_invoice_pdf(ctx), f"{doc['invoice_number']}.pdf"
