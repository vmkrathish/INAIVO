"""Inventory: one ledger (stock_movements) and one balance table (stock_balances) shared by every panel.

Rules enforced here and again in the database:
  * stock only ever changes through the ledger; approvals post it inside SECURITY DEFINER functions (migration 0012), never from this code;
  * quantities are whole pieces; cases + loose pieces are converted with the product's own case size;
  * a balance can never go negative (the ledger trigger refuses with `insufficient_stock`);
  * an inward / load / adjustment is decided exactly once.
"""
import logging
from datetime import date, datetime, timedelta, timezone
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core import quantity as qty
from app.core.errors import AppError, bad_request, conflict, forbidden, not_found
from app.security.principal import Principal
from app.core.low_stock import low_stock_default_cases

# ---- helpers ---------------------------------------------------------------------------------------------------------------------------------------------


def _sqlstate(e: DBAPIError) -> str | None:
    orig = getattr(e, "orig", None)
    return getattr(orig, "sqlstate", None) or getattr(getattr(orig, "diag", None), "sqlstate", None)


def _message(e: DBAPIError) -> str:
    orig = getattr(e, "orig", None)
    diag = getattr(orig, "diag", None)
    return (getattr(diag, "message_primary", None) or str(orig).splitlines()[0]) if orig is not None else "Database error"


def translate(e: DBAPIError) -> AppError:
    """Database refusals become clean API errors; nothing internal leaks."""
    state, msg = _sqlstate(e), _message(e)
    if state == "42501":
        return forbidden(msg if msg.startswith(("only ", "this customer", "that vehicle", "you cannot")) else "You do not have permission to do this")
    if state == "55000":
        return conflict("ALREADY_DECIDED" if "already been decided" in msg else "NOT_ALLOWED", msg)
    if state == "P0002":
        return not_found("Record")
    if state == "22023":
        return bad_request("REASON_REQUIRED" if "reason" in msg.lower() else "INVALID_REQUEST", msg)
    if state == "23514" and "insufficient" in msg.lower():
        return conflict("INSUFFICIENT_STOCK", "There is not enough stock for this. Refresh and check the available quantity.")
    if state in ("23514", "23505", "23503"):
        return conflict("CONFLICT", "This change conflicts with existing data. Refresh and try again.")
    logging.getLogger("inaivo.db").error("unmapped database error %s: %s", state, msg)   # the client only ever sees the generic message below
    return AppError(500, "INTERNAL", "Something went wrong")


def split(total: int, per_case: int | None) -> tuple[int, int]:
    """pieces -> (cases, loose). Products without a case size are all loose."""
    if not per_case or per_case <= 0:
        return 0, int(total)
    return int(total // per_case), int(total % per_case)


def _case_size(db: Session, product_id: UUID) -> int | None:
    return db.execute(text("select piece_quantity from product_packaging_options where product_id = :p and unit_code = 'CASE' and active"), {"p": product_id}).scalar()


def pieces_for(db: Session, product_id: UUID, cases: int, loose: int) -> tuple[int, int | None]:
    """The single conversion used everywhere: pieces = cases x pieces-per-case + loose."""
    row = db.execute(text("select status::text from products where id = :p"), {"p": product_id}).first()
    if row is None:
        raise bad_request("PRODUCT_NOT_FOUND", "One of the products does not exist")
    if row[0] != "APPROVED":
        raise bad_request("PRODUCT_NOT_APPROVED", "Only approved products can hold stock")
    per_case = _case_size(db, product_id)
    try:
        total = qty.total_pieces(cases, loose, per_case)
        qty.check_available(total, total)   # only the "greater than zero" rule here; stock is checked by the caller against the real balance
    except qty.QuantityError as e:
        raise bad_request(e.code, e.message) from e
    return total, per_case


def _single_godown(db: Session, godown_id: UUID | None) -> UUID:
    if godown_id:
        row = db.execute(text("select active from stock_locations where id = :i and location_type = 'GODOWN'"), {"i": godown_id}).first()
        if row is None:
            raise bad_request("GODOWN_NOT_FOUND", "That godown does not exist")
        if not row[0]:
            raise bad_request("GODOWN_INACTIVE", "That godown is not active")
        return godown_id
    rows = db.execute(text("select id from stock_locations where location_type = 'GODOWN' and active order by created_at")).all()
    if not rows:
        raise bad_request("NO_GODOWN", "No active godown is set up yet")
    if len(rows) > 1:
        raise bad_request("GODOWN_REQUIRED", "Choose which godown to use")
    return rows[0][0]


_IST = timezone(timedelta(hours=5, minutes=30))


def _next(db: Session, seq: str, prefix: str) -> str:
    n = db.execute(text(f"select nextval('{seq}')")).scalar_one()
    return f"{prefix}-{datetime.now(_IST):%Y%m%d}-{n:05d}"   # full date, India time


def _name(db: Session, user_id) -> str | None:
    return db.execute(text("select full_name from users where id = :i"), {"i": user_id}).scalar() if user_id else None


# ---- stock views -----------------------------------------------------------------------------------------------------------------------------------------

_STOCK_SQL = """
select * from (
  select p.id as product_id, p.product_code, p.name as product_name, br.name as brand, p.image_file_id, p.category_id, cat.name as category, l.id as location_id, l.name as location, l.location_type::text as location_type,
         coalesce(sb.quantity_pieces, 0) as total_pieces, cs.piece_quantity as pieces_per_case,
         case when l.location_type::text = 'GODOWN' then coalesce(p.low_stock_pieces, cast(:gl as int) * cs.piece_quantity, 0) else coalesce(p.low_stock_pieces, cs.piece_quantity, 0) end as low_at,
         (p.low_stock_pieces is not null) as low_custom,
         (select max(m.created_at) from stock_movements m where m.product_id = p.id and m.stock_location_id = l.id) as last_movement_at,
         coalesce((select sum(i.quantity_pieces) from stock_inward_items i join stock_inwards w on w.id = i.stock_inward_id
                    where w.status = 'PENDING' and w.destination_location_id = l.id and i.product_id = p.id), 0) as pending_inward_pieces,
         coalesce((select sum(i.quantity_pieces) from vehicle_load_items i join vehicle_loads v on v.id = i.vehicle_load_id
                    where v.status = 'PENDING' and v.direction = 'LOAD' and v.godown_location_id = l.id and i.product_id = p.id), 0) as pending_out_pieces,
         coalesce((select sum(r.reserved_pieces - r.consumed_pieces - r.released_pieces) from stock_reservations r
                    where r.product_id = p.id and r.stock_location_id = l.id and r.status = 'ACTIVE'), 0) as reserved_pieces,
         coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.stock_location_id = l.id
                    and m.movement_type in ('DAMAGE_WRITE_OFF')), 0) as damaged_pieces,
         coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.stock_location_id = l.id
                    and m.movement_type = 'VEHICLE_LOAD_IN'), 0) as loaded_pieces,
         coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.stock_location_id = l.id
                    and m.movement_type like 'SALE%'), 0) as sold_pieces,
         coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.stock_location_id = l.id
                    and m.movement_type like 'RETURN%'), 0) as returned_pieces,
         coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.stock_location_id = l.id
                    and m.created_at >= date_trunc('day', now())), 0) as today_delta_pieces
  from stock_locations l
  join products p on p.status = 'APPROVED'
  left join brands br on br.id = p.brand_id
  left join categories cat on cat.id = p.category_id
  left join stock_balances sb on sb.product_id = p.id and sb.stock_location_id = l.id
  left join product_packaging_options cs on cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active
  where l.location_type = cast(:lt as location_type) and l.active
    and (cast(:loc as uuid) is null or l.id = cast(:loc as uuid))
    and (cast(:prod as uuid) is null or p.id = cast(:prod as uuid))
    and (cast(:q as text) is null or p.name ilike cast(:q as text) or p.product_code ilike cast(:q as text) or br.name ilike cast(:q as text) or cat.name ilike cast(:q as text))
) s
where (:held = false or total_pieces <> 0 or last_movement_at is not null)
"""


def _shape(r: dict) -> dict:
    total, pc = int(r["total_pieces"]), r["pieces_per_case"]
    cases, loose = split(total, pc)
    status = "OUT_OF_STOCK" if total <= 0 else ("LOW" if total <= int(r["low_at"] or 0) else "IN_STOCK")   # at or below the product's effective level (its own, else the default x its case size)
    out = {"product_id": r["product_id"], "product_code": r["product_code"], "product_name": r["product_name"], "brand": r["brand"], "image_file_id": r.get("image_file_id"), "location_id": r["location_id"],
           "location": r["location"], "category_id": r["category_id"], "category": r["category"], "pieces_per_case": pc, "cases": cases, "loose_pieces": loose, "total_pieces": total, "status": status,
           "low_stock_at": int(r["low_at"] or 0), "low_stock_custom": bool(r["low_custom"]), "last_movement_at": r["last_movement_at"], "pending_inward_pieces": int(r["pending_inward_pieces"]),
           "pending_out_pieces": int(r["pending_out_pieces"]), "reserved_pieces": int(r["reserved_pieces"]), "damaged_pieces": int(r["damaged_pieces"]),
           "available_pieces": max(total - int(r["reserved_pieces"]), 0)}
    out.update({"loaded_pieces": int(r["loaded_pieces"]), "sold_pieces": int(r["sold_pieces"]), "returned_pieces": int(r["returned_pieces"]),
                "opening_pieces": total - int(r["today_delta_pieces"]), "remaining_pieces": total})
    return out


def stock_rows(db: Session, *, location_type: str = "GODOWN", location_id: UUID | None = None, product_id: UUID | None = None, search: str | None = None,
               status: str | None = None, category_id: UUID | None = None, held_only: bool = False, limit: int = 200, offset: int = 0) -> dict:
    rows = [_shape(dict(r)) for r in db.execute(text(_STOCK_SQL + " order by product_name, location"),
                                                 {"lt": location_type, "loc": location_id, "prod": product_id, "gl": low_stock_default_cases(db), "q": f"%{search.strip()}%" if search and search.strip() else None, "held": held_only}).mappings()]
    summary = {"products": len(rows), "out_of_stock": sum(r["status"] == "OUT_OF_STOCK" for r in rows), "low": sum(r["status"] == "LOW" for r in rows),
               "total_pieces": sum(r["total_pieces"] for r in rows), "low_stock_default_cases": low_stock_default_cases(db)}
    per_product: dict = {}                           # a product held in several locations is split ONCE, on its combined pieces, exactly as the dashboard does
    for r in rows:
        held, pc = per_product.get(r["product_id"], (0, r["pieces_per_case"]))
        per_product[r["product_id"]] = (held + r["total_pieces"], pc)
    summary["total_cases"], summary["total_loose_pieces"] = qty.mixed_pack_split(per_product.values())
    cats: dict = {}
    for r in rows:                                   # category-wise view: counted over everything the search matched, before the category / status filters
        c = cats.setdefault(r["category_id"], {"id": r["category_id"], "name": r["category"] or "Uncategorised", "products": 0, "total_pieces": 0, "low": 0, "out_of_stock": 0})
        c["products"] += 1
        c["total_pieces"] += r["total_pieces"]
        c["low"] += r["status"] == "LOW"
        c["out_of_stock"] += r["status"] == "OUT_OF_STOCK"
    categories = sorted(cats.values(), key=lambda c: c["name"].lower())
    if category_id:
        rows = [r for r in rows if r["category_id"] == category_id]
    if status:
        rows = [r for r in rows if r["status"] == status]
    return {"items": rows[offset:offset + limit], "total": len(rows), "summary": summary, "categories": categories}


def locations(db: Session) -> list[dict]:
    return [dict(r) for r in db.execute(text("select l.id, l.name, l.location_type::text as location_type, l.active, l.vehicle_id from stock_locations l order by l.location_type, l.name")).mappings()]


def set_low_stock(db: Session, principal: Principal, product_id: UUID, pieces: int | None, cases: int | None = None, loose: int | None = None) -> None:
    """The threshold is stored as ONE effective piece count. It can be given as pieces, or as cases + loose pieces (converted with the product's own case size here)."""
    if db.execute(text("select 1 from products where id = :p"), {"p": product_id}).first() is None:
        raise not_found("Product")
    if cases is not None or loose is not None:
        try:
            pieces = qty.threshold_pieces(cases or 0, loose or 0, _case_size(db, product_id))
        except qty.QuantityError as e:
            raise bad_request(e.code, e.message) from e
    db.execute(text("update products set low_stock_pieces = :v where id = :p"), {"v": pieces, "p": product_id})
    audit(db, actor_id=principal.user_id, action="inventory.low_stock_set", entity_type="product", entity_id=product_id, detail={"low_stock_pieces": pieces})
    db.commit()


# ---- inward ----------------------------------------------------------------------------------------------------------------------------------------------

def _inward_head(db: Session, inward_id: UUID) -> dict:
    r = db.execute(text("""select w.id, w.inward_number, w.status::text as status, w.inward_date, w.notes, w.supplier_invoice_number, w.document_file_id, w.supplier_id,
                                  case when s.name like '[DEMO]%' then null else s.name end as supplier, w.destination_location_id as godown_id, l.name as godown, w.submitted_by, su.full_name as submitted_by_name,
                                  w.approved_by, au.full_name as approved_by_name, w.approved_at,
                                  (select a.reason from stock_approvals a where a.stock_inward_id = w.id) as decision_note
                           from stock_inwards w join stock_locations l on l.id = w.destination_location_id left join suppliers s on s.id = w.supplier_id
                           join users su on su.id = w.submitted_by left join users au on au.id = w.approved_by where w.id = :i"""), {"i": inward_id}).mappings().first()
    if r is None:
        raise not_found("Stock inward")
    return dict(r)


def _inward_items(db: Session, inward_id: UUID) -> list[dict]:
    out = []
    for r in db.execute(text("""select i.product_id, p.product_code, p.name as product_name, i.quantity_pieces, i.unit_cost, i.pieces_per_case_snapshot
                                from stock_inward_items i join products p on p.id = i.product_id where i.stock_inward_id = :i order by p.name"""), {"i": inward_id}).mappings():
        cases, loose = split(int(r["quantity_pieces"]), r["pieces_per_case_snapshot"])
        out.append({"product_id": r["product_id"], "product_code": r["product_code"], "product_name": r["product_name"], "pieces_per_case": r["pieces_per_case_snapshot"],
                    "cases": cases, "loose_pieces": loose, "total_pieces": int(r["quantity_pieces"]), "unit_cost": r["unit_cost"]})
    return out


def get_inward(db: Session, inward_id: UUID) -> dict:
    return {**_inward_head(db, inward_id), "items": _inward_items(db, inward_id)}


def list_inwards(db: Session, *, status: str | None, search: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("w.status = cast(:st as inward_status)")
        p["st"] = status
    if search and search.strip():
        where.append("(w.inward_number ilike :q or w.supplier_invoice_number ilike :q or (s.name not like '[DEMO]%' and s.name ilike :q))")
        p["q"] = f"%{search.strip()}%"
    sql = f"""from stock_inwards w left join suppliers s on s.id = w.supplier_id join users su on su.id = w.submitted_by where {' and '.join(where)}"""
    total = db.execute(text(f"select count(*) {sql}"), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"""select w.id, w.inward_number, w.status::text as status, w.inward_date, w.supplier_invoice_number, case when s.name like '[DEMO]%' then null else s.name end as supplier,
                                                         su.full_name as submitted_by_name, w.submitted_by, w.approved_at,
                                                         (select count(*) from stock_inward_items i where i.stock_inward_id = w.id) as item_count,
                                                         (select coalesce(sum(i.quantity_pieces), 0)::bigint from stock_inward_items i where i.stock_inward_id = w.id) as total_pieces,
                                                         (select coalesce(sum(x.quantity_pieces / cs.piece_quantity), 0)::bigint from stock_inward_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.stock_inward_id = w.id) as cases,
                                                         (select coalesce(sum(case when cs.piece_quantity is null then x.quantity_pieces else x.quantity_pieces % cs.piece_quantity end), 0)::bigint from stock_inward_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.stock_inward_id = w.id) as loose_pieces
                                                  {sql} order by w.inward_date desc, w.inward_number desc limit :lim offset :off"""), p).mappings()]
    return {"items": rows, "total": total}


def create_inward(db: Session, principal: Principal, req) -> dict:
    godown = _single_godown(db, req.godown_id)
    if req.supplier_id and db.execute(text("select 1 from suppliers where id = :i and active and name not like '[DEMO]%'"), {"i": req.supplier_id}).first() is None:
        raise bad_request("SUPPLIER_NOT_FOUND", "That supplier does not exist or is inactive")
    if req.document_file_id and db.execute(text("select 1 from file_assets where id = :i"), {"i": req.document_file_id}).first() is None:
        raise bad_request("FILE_NOT_FOUND", "The attached document was not found")
    if req.supplier_id and req.supplier_invoice_number and db.execute(
            text("select 1 from stock_inwards where supplier_id = :s and lower(supplier_invoice_number) = lower(:n) and status <> 'REJECTED'"),
            {"s": req.supplier_id, "n": req.supplier_invoice_number}).first():
        raise conflict("DUPLICATE_SUPPLIER_INVOICE", "An inward with this supplier invoice number already exists")
    lines = []
    for it in req.items:
        total, per_case = pieces_for(db, it.product_id, it.cases, it.loose)
        lines.append((it, total, per_case))
    try:
        inward_id = db.execute(text("""insert into stock_inwards (inward_number, supplier_id, destination_location_id, submitted_by, notes, supplier_invoice_number, document_file_id, inward_date)
                                       values (:n, :s, :g, :u, :notes, :inv, :doc, coalesce(:d, now())) returning id"""),
                               {"n": _next(db, "seq_inward", "GRN"), "s": req.supplier_id, "g": godown, "u": principal.user_id, "notes": req.notes,
                                "inv": req.supplier_invoice_number, "doc": req.document_file_id, "d": req.inward_date}).scalar_one()
        for it, total, per_case in lines:
            db.execute(text("insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces, unit_cost, pieces_per_case_snapshot) values (:i, :p, :q, :c, :pc)"),
                       {"i": inward_id, "p": it.product_id, "q": total, "c": it.unit_cost, "pc": per_case})
        audit(db, actor_id=principal.user_id, action="inventory.inward_submitted", entity_type="stock_inward", entity_id=inward_id,
              detail={"items": len(lines), "pieces": sum(t for _, t, _ in lines)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("CONFLICT", "This inward could not be saved. Check the details and try again.") from e
    return get_inward(db, inward_id)


def _decide(db: Session, principal: Principal, fn: str, entity: str, entity_id: UUID, approve: bool, note: str | None, reader, extra: dict | None = None):
    try:
        db.execute(text(f"select {fn}(:i, :a, :n)"), {"i": entity_id, "a": approve, "n": (note or "").strip() or None})
        audit(db, actor_id=principal.user_id, action=f"inventory.{entity}_{'approved' if approve else 'rejected'}", entity_type=entity, entity_id=entity_id, detail={"note": note, **(extra or {})})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    events.stock_check(db)
    return reader(db, entity_id)


def decide_inward(db: Session, principal: Principal, inward_id: UUID, approve: bool, note: str | None) -> dict:
    head = db.execute(text("select submitted_by from stock_inwards where id = :i"), {"i": inward_id}).first()
    if head is None:
        raise not_found("Stock inward")
    own = head[0] == principal.user_id
    # An administrator may approve an inward they submitted themselves (a small agency often has one administrator). Any other role is refused,
    # whoever submitted it; inventory_decide_inward also insists on an administrator, and its status check means stock is posted once only.
    if principal.role != "ADMIN":
        raise forbidden("Only an administrator can decide a stock inward")
    return _decide(db, principal, "inventory_decide_inward", "stock_inward", inward_id, approve, note, get_inward,
                   extra={"submittedBy": str(head[0]), "selfDecided": own})


# ---- vehicles and loading --------------------------------------------------------------------------------------------------------------------------------

_VEHICLE_SQL = """
select v.id, v.registration_number, v.vehicle_name, v.active, l.id as location_id,
       s.salesman_id, s.salesman_name, coalesce(s.salesmen, '[]'::json) as salesmen,
       coalesce((select sum(b.quantity_pieces) from stock_balances b where b.stock_location_id = l.id), 0) as total_pieces,
       (select coalesce(sum(x.quantity_pieces / cs.piece_quantity), 0)::bigint from stock_balances x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.stock_location_id = l.id) as cases,
       (select coalesce(sum(case when cs.piece_quantity is null then x.quantity_pieces else x.quantity_pieces % cs.piece_quantity end), 0)::bigint from stock_balances x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.stock_location_id = l.id) as loose_pieces,
       coalesce((select count(*) from stock_balances b where b.stock_location_id = l.id and b.quantity_pieces > 0), 0) as product_count
from vehicles v left join stock_locations l on l.vehicle_id = v.id
left join lateral (
  select (array_agg(a.salesman_id order by a.assigned_from, u.full_name))[1] as salesman_id, string_agg(u.full_name, ', ' order by a.assigned_from, u.full_name) as salesman_name,
         json_agg(json_build_object('id', u.id, 'name', u.full_name) order by a.assigned_from, u.full_name) as salesmen
  from vehicle_assignments a join users u on u.id = a.salesman_id
  where a.vehicle_id = v.id and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now())) s on true
"""
_ASSIGNED_TO_ME = """ exists (select 1 from vehicle_assignments m where m.vehicle_id = v.id and m.salesman_id = :s and m.assigned_from <= now() and (m.assigned_to is null or m.assigned_to > now()))"""


def list_vehicles(db: Session) -> list[dict]:
    return [dict(r) | {"total_pieces": int(r["total_pieces"]), "product_count": int(r["product_count"])} for r in db.execute(text(_VEHICLE_SQL + " order by v.vehicle_name")).mappings()]


def get_vehicle(db: Session, vehicle_id: UUID) -> dict:
    r = db.execute(text(_VEHICLE_SQL + " where v.id = :i"), {"i": vehicle_id}).mappings().first()
    if r is None:
        raise not_found("Vehicle")
    return dict(r) | {"total_pieces": int(r["total_pieces"]), "product_count": int(r["product_count"])}


def create_vehicle(db: Session, principal: Principal, req) -> dict:
    try:
        vid = db.execute(text("insert into vehicles (registration_number, vehicle_name) values (:r, :n) returning id"), {"r": req.registration_number, "n": req.vehicle_name}).scalar_one()
        db.execute(text("insert into stock_locations (name, location_type, vehicle_id) values (:n, 'VEHICLE', :v)"), {"n": f"Vehicle {req.registration_number}", "v": vid})
        audit(db, actor_id=principal.user_id, action="inventory.vehicle_created", entity_type="vehicle", entity_id=vid, detail={"registration": req.registration_number})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("VEHICLE_EXISTS", "A vehicle with that registration number already exists") from e
    return get_vehicle(db, vid)


def update_vehicle(db: Session, principal: Principal, vehicle_id: UUID, req) -> dict:
    get_vehicle(db, vehicle_id)
    if req.active is False:
        held = db.execute(text("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id = :v"), {"v": vehicle_id}).scalar_one()
        if held > 0:
            raise conflict("VEHICLE_HOLDS_STOCK", "Unload this vehicle before making it inactive")
    if req.vehicle_name is not None:
        db.execute(text("update vehicles set vehicle_name = :n where id = :i"), {"n": req.vehicle_name, "i": vehicle_id})
    if req.active is not None:
        db.execute(text("update vehicles set active = :a where id = :i"), {"a": req.active, "i": vehicle_id})
        db.execute(text("update stock_locations set active = :a where vehicle_id = :i"), {"a": req.active, "i": vehicle_id})
    audit(db, actor_id=principal.user_id, action="inventory.vehicle_updated", entity_type="vehicle", entity_id=vehicle_id, detail=req.model_dump(mode="json", exclude_none=True))
    db.commit()
    return get_vehicle(db, vehicle_id)


def set_salesmen(db: Session, principal: Principal, vehicle_id: UUID, salesman_ids: list[UUID]) -> dict:
    """Make the current salesmen of a vehicle exactly `salesman_ids`. Only the differences are written: people who stay keep their assignment period."""
    v = get_vehicle(db, vehicle_id)
    db.execute(text("select 1 from vehicles where id = :v for update"), {"v": vehicle_id})   # two admins editing the same vehicle take turns
    wanted = set(salesman_ids)
    current = {r[0] for r in db.execute(text("select salesman_id from vehicle_assignments where vehicle_id = :v and assigned_from <= now() and (assigned_to is null or assigned_to > now())"), {"v": vehicle_id})}
    add, drop = wanted - current, current - wanted
    if add and not v["active"]:
        raise bad_request("VEHICLE_INACTIVE", "This vehicle is not active")
    for sid in add:
        u = db.execute(text("select role::text, status::text from users where id = :i"), {"i": sid}).first()
        if u is None or u[0] != "SALESMAN" or u[1] != "ACTIVE":
            raise bad_request("NOT_A_SALESMAN", "Choose an active salesman")
    try:
        for sid in drop:
            _end_assignment(db, vehicle_id, sid)
            audit(db, actor_id=principal.user_id, action="inventory.vehicle_unassigned", entity_type="vehicle", entity_id=vehicle_id, detail={"salesman_id": str(sid)})
        for sid in add:
            db.execute(text("insert into vehicle_assignments (vehicle_id, salesman_id, assigned_from) values (:v, :s, now())"), {"v": vehicle_id, "s": sid})
            audit(db, actor_id=principal.user_id, action="inventory.vehicle_assigned", entity_type="vehicle", entity_id=vehicle_id, detail={"salesman_id": str(sid)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("ASSIGNMENT_CONFLICT", "The assignment overlaps an existing one") from e
    return get_vehicle(db, vehicle_id)


def _end_assignment(db: Session, vehicle_id: UUID, salesman_id: UUID) -> None:
    db.execute(text("update vehicle_assignments set assigned_to = now() where vehicle_id = :v and salesman_id = :s and assigned_to is null"), {"v": vehicle_id, "s": salesman_id})


def assign_vehicle(db: Session, principal: Principal, vehicle_id: UUID, salesman_id: UUID) -> dict:
    """Older apps' "change salesman": this one person replaces whoever is assigned."""
    return set_salesmen(db, principal, vehicle_id, [salesman_id])


def unassign_vehicle(db: Session, principal: Principal, vehicle_id: UUID) -> dict:
    return set_salesmen(db, principal, vehicle_id, [])


def remove_salesman(db: Session, principal: Principal, vehicle_id: UUID, salesman_id: UUID) -> dict:
    v = get_vehicle(db, vehicle_id)
    return set_salesmen(db, principal, vehicle_id, [UUID(str(x["id"])) for x in v["salesmen"] if str(x["id"]) != str(salesman_id)])


def my_vehicles(db: Session, principal: Principal) -> list[dict]:
    sql = _VEHICLE_SQL + " where v.active and" + _ASSIGNED_TO_ME + " order by v.vehicle_name, v.registration_number"
    return [{k: r[k] for k in ("id", "vehicle_name", "registration_number", "location_id")} | {"total_pieces": int(r["total_pieces"])}
            for r in db.execute(text(sql), {"s": principal.user_id}).mappings()]


def vehicle_history(db: Session, vehicle_id: UUID, date_from: date | None, date_to: date | None) -> dict:
    tz = db.execute(text("select coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata')")).scalar()
    end = date_to or db.execute(text("select (now() at time zone :tz)::date"), {"tz": tz}).scalar()
    try:
        return db.execute(text("select vehicle_history(:v, :f, :t)"), {"v": vehicle_id, "f": date_from or end - timedelta(days=30), "t": end}).scalar_one()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e


def vehicle_stock(db: Session, vehicle_id: UUID, **kw) -> dict:
    v = get_vehicle(db, vehicle_id)
    if v["location_id"] is None:
        return {"items": [], "total": 0, "summary": {"products": 0, "out_of_stock": 0, "low": 0, "total_pieces": 0}}
    return stock_rows(db, location_type="VEHICLE", location_id=v["location_id"], held_only=True, **kw)


def _balance(db: Session, product_id: UUID, location_id: UUID) -> int:
    return int(db.execute(text("select coalesce(sum(quantity_pieces), 0) from stock_balances where product_id = :p and stock_location_id = :l"), {"p": product_id, "l": location_id}).scalar_one())


def _reserved(db: Session, product_id: UUID, location_id: UUID) -> int:
    """Pieces promised to confirmed orders at this location (same rule as the database's inv_reserved). Available = physical - reserved."""
    return int(db.execute(text("""select coalesce(sum(reserved_pieces - consumed_pieces - released_pieces), 0) from stock_reservations
                                  where product_id = :p and stock_location_id = :l and status = 'ACTIVE'"""), {"p": product_id, "l": location_id}).scalar_one())


def _load_head(db: Session, load_id: UUID) -> dict:
    r = db.execute(text("""select v.id, v.load_number, v.direction, v.status, v.load_date, v.notes, v.vehicle_id, ve.vehicle_name, ve.registration_number, v.salesman_id, sm.full_name as salesman_name,
                                  v.godown_location_id as godown_id, g.name as godown, v.created_by, cu.full_name as created_by_name, v.approved_by, au.full_name as approved_by_name,
                                  v.approved_at, v.rejection_reason
                           from vehicle_loads v join vehicles ve on ve.id = v.vehicle_id join users sm on sm.id = v.salesman_id join users cu on cu.id = v.created_by
                           left join users au on au.id = v.approved_by left join stock_locations g on g.id = v.godown_location_id where v.id = :i"""), {"i": load_id}).mappings().first()
    if r is None:
        raise not_found("Vehicle load")
    return dict(r)


def get_load(db: Session, load_id: UUID) -> dict:
    items = []
    for r in db.execute(text("""select i.product_id, p.product_code, p.name as product_name, i.quantity_pieces, cs.piece_quantity as per_case
                                from vehicle_load_items i join products p on p.id = i.product_id
                                left join product_packaging_options cs on cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active
                                where i.vehicle_load_id = :i order by p.name"""), {"i": load_id}).mappings():
        cases, loose = split(int(r["quantity_pieces"]), r["per_case"])
        items.append({"product_id": r["product_id"], "product_code": r["product_code"], "product_name": r["product_name"], "pieces_per_case": r["per_case"],
                      "cases": cases, "loose_pieces": loose, "total_pieces": int(r["quantity_pieces"])})
    return {**_load_head(db, load_id), "items": items}


def list_loads(db: Session, *, status: str | None, vehicle_id: UUID | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("v.status = :st")
        p["st"] = status
    if vehicle_id:
        where.append("v.vehicle_id = :ve")
        p["ve"] = vehicle_id
    sql = f"from vehicle_loads v join vehicles ve on ve.id = v.vehicle_id join users sm on sm.id = v.salesman_id join users cu on cu.id = v.created_by where {' and '.join(where)}"
    total = db.execute(text(f"select count(*) {sql}"), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"""select v.id, v.load_number, v.direction, v.status, v.load_date, ve.vehicle_name, ve.registration_number, sm.full_name as salesman_name,
                                                        cu.full_name as created_by_name, v.created_by, v.approved_at,
                                                        (select count(*) from vehicle_load_items i where i.vehicle_load_id = v.id) as item_count,
                                                        (select coalesce(sum(i.quantity_pieces), 0)::bigint from vehicle_load_items i where i.vehicle_load_id = v.id) as total_pieces,
                                                        (select coalesce(sum(x.quantity_pieces / cs.piece_quantity), 0)::bigint from vehicle_load_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.vehicle_load_id = v.id) as cases,
                                                        (select coalesce(sum(case when cs.piece_quantity is null then x.quantity_pieces else x.quantity_pieces % cs.piece_quantity end), 0)::bigint from vehicle_load_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.vehicle_load_id = v.id) as loose_pieces
                                                 {sql} order by v.load_date desc, v.load_number desc limit :lim offset :off"""), p).mappings()]
    return {"items": rows, "total": total}


def create_load(db: Session, principal: Principal, req) -> dict:
    v = get_vehicle(db, req.vehicle_id)
    if not v["active"] or v["location_id"] is None:
        raise bad_request("VEHICLE_INACTIVE", "This vehicle is not active")
    if v["salesman_id"] is None:
        raise bad_request("VEHICLE_UNASSIGNED", "Assign a salesman to this vehicle first")
    godown = _single_godown(db, req.godown_id)
    lines = []
    for it in req.items:
        total, _ = pieces_for(db, it.product_id, it.cases, it.loose)
        source = godown if req.direction == "LOAD" else v["location_id"]
        # serialise requests that compete for the same product at the same place: the check below and the insert then see each other's pending quantities
        db.execute(text("select pg_advisory_xact_lock(hashtextextended(:k, 0))"), {"k": f"stock:{it.product_id}:{source}"})
        pending = db.execute(text("""select coalesce(sum(i.quantity_pieces), 0) from vehicle_load_items i join vehicle_loads l on l.id = i.vehicle_load_id
                                     where l.status = 'PENDING' and i.product_id = :p and ((l.direction = 'LOAD' and l.godown_location_id = :s) or (l.direction = 'UNLOAD' and l.vehicle_id = :ve))"""),
                             {"p": it.product_id, "s": source, "ve": req.vehicle_id}).scalar_one()
        have = _balance(db, it.product_id, source)
        # stock promised to confirmed orders is reserved: it can be neither loaded nor written off, so it is not available here either
        reserved = _reserved(db, it.product_id, source) if req.direction == "LOAD" else 0
        free = have - reserved - int(pending)
        if free < total:
            name = db.execute(text("select name from products where id = :p"), {"p": it.product_id}).scalar()
            raise conflict("INSUFFICIENT_STOCK", f"Not enough stock of {name}: only {qty.describe(max(free, 0), _case_size(db, it.product_id))} available "
                                                 f"({qty.describe(total, _case_size(db, it.product_id))} requested). Reserved and already-requested stock is not available.")
        lines.append((it.product_id, total))
    load_id = db.execute(text("""insert into vehicle_loads (load_number, vehicle_id, salesman_id, direction, status, created_by, godown_location_id, notes)
                                 values (:n, :v, :s, :d, 'PENDING', :u, :g, :notes) returning id"""),
                         {"n": _next(db, "seq_vehicle_load", "VL"), "v": req.vehicle_id, "s": v["salesman_id"], "d": req.direction, "u": principal.user_id, "g": godown,
                          "notes": (req.notes or "").strip() or None}).scalar_one()
    for pid, total in lines:
        db.execute(text("insert into vehicle_load_items (vehicle_load_id, product_id, quantity_pieces) values (:l, :p, :q)"), {"l": load_id, "p": pid, "q": total})
    audit(db, actor_id=principal.user_id, action="inventory.load_requested", entity_type="vehicle_load", entity_id=load_id, detail={"direction": req.direction, "pieces": sum(t for _, t in lines)})
    db.commit()
    if principal.role == "ADMIN":  # an administrator's own request is approved at once: they are the approver
        return decide_load(db, principal, load_id, True, None)
    return get_load(db, load_id)


def decide_load(db: Session, principal: Principal, load_id: UUID, approve: bool, note: str | None) -> dict:
    return _decide(db, principal, "inventory_decide_load", "vehicle_load", load_id, approve, note, get_load)


# ---- adjustments, damage and shortage --------------------------------------------------------------------------------------------------------------------

_ADJ_SQL = """select a.id, a.adjustment_number, a.kind, a.quantity_pieces, a.reason, a.status, a.requested_at, a.reviewed_at, a.review_note, a.stock_location_id as location_id,
                     l.name as location, a.product_id, p.product_code, p.name as product_name, ru.full_name as requested_by_name, a.requested_by, vu.full_name as reviewed_by_name,
                     cs.piece_quantity as pieces_per_case
              from stock_adjustments a join stock_locations l on l.id = a.stock_location_id join products p on p.id = a.product_id join users ru on ru.id = a.requested_by
              left join users vu on vu.id = a.reviewed_by left join product_packaging_options cs on cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active"""


def _adj_shape(r) -> dict:
    d = dict(r)
    d["cases"], d["loose_pieces"] = split(int(d["quantity_pieces"]), d.pop("pieces_per_case"))
    return d


def get_adjustment(db: Session, adj_id: UUID) -> dict:
    r = db.execute(text(_ADJ_SQL + " where a.id = :i"), {"i": adj_id}).mappings().first()
    if r is None:
        raise not_found("Stock adjustment")
    return _adj_shape(r)


def list_adjustments(db: Session, *, status: str | None, limit: int, offset: int) -> dict:
    where = "where a.status = :st" if status else ""
    p = {"st": status, "lim": limit, "off": offset}
    total = db.execute(text(f"select count(*) from stock_adjustments a {where}"), p).scalar_one()
    rows = [_adj_shape(r) for r in db.execute(text(f"{_ADJ_SQL} {where} order by a.requested_at desc limit :lim offset :off"), p).mappings()]
    return {"items": rows, "total": total}


def create_adjustment(db: Session, principal: Principal, req) -> dict:
    loc = db.execute(text("select active from stock_locations where id = :i"), {"i": req.location_id}).first()
    if loc is None or not loc[0]:
        raise bad_request("LOCATION_NOT_FOUND", "That stock location does not exist or is inactive")
    total, _ = pieces_for(db, req.product_id, req.cases, req.loose)
    if req.kind != "CORRECTION_ADD":
        free = _balance(db, req.product_id, req.location_id) - _reserved(db, req.product_id, req.location_id)
        if free < total:
            raise conflict("INSUFFICIENT_STOCK", f"There is less stock than you are trying to remove: only {qty.describe(max(free, 0), _case_size(db, req.product_id))} can be removed "
                                                 f"(reserved stock cannot be written off)")
    adj_id = db.execute(text("""insert into stock_adjustments (adjustment_number, stock_location_id, product_id, kind, quantity_pieces, reason, requested_by)
                                values (:n, :l, :p, :k, :q, :r, :u) returning id"""),
                        {"n": _next(db, "seq_adjustment", "ADJ"), "l": req.location_id, "p": req.product_id, "k": req.kind, "q": total, "r": req.reason, "u": principal.user_id}).scalar_one()
    audit(db, actor_id=principal.user_id, action="inventory.adjustment_requested", entity_type="stock_adjustment", entity_id=adj_id, detail={"kind": req.kind, "pieces": total})
    db.commit()
    return get_adjustment(db, adj_id)


def decide_adjustment(db: Session, principal: Principal, adj_id: UUID, approve: bool, note: str | None) -> dict:
    return _decide(db, principal, "inventory_decide_adjustment", "stock_adjustment", adj_id, approve, note, get_adjustment)


# ---- ledger ----------------------------------------------------------------------------------------------------------------------------------------------

def movements(db: Session, *, product_id: UUID | None, location_id: UUID | None, movement_type: str | None, date_from: date | None, date_to: date | None,
              limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    for col, key, val in (("m.product_id", "pr", product_id), ("m.stock_location_id", "lo", location_id), ("m.movement_type", "mt", movement_type)):
        if val:
            where.append(f"{col} = :{key}")
            p[key] = val
    if date_from:
        where.append("m.created_at >= :df")
        p["df"] = datetime.combine(date_from, datetime.min.time(), tzinfo=timezone.utc)
    if date_to:
        where.append("m.created_at < :dt")
        p["dt"] = datetime.combine(date_to + timedelta(days=1), datetime.min.time(), tzinfo=timezone.utc)
    sql = f"from stock_movements m join products p on p.id = m.product_id join stock_locations l on l.id = m.stock_location_id join users u on u.id = m.created_by where {' and '.join(where)}"
    total = db.execute(text(f"select count(*) {sql}"), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"""select m.id, m.created_at, m.movement_type, m.quantity_delta_pieces, m.reference_type, m.reference_id, m.notes, p.id as product_id, p.name as product_name,
                                                        p.product_code, l.id as location_id, l.name as location, l.location_type::text as location_type, u.full_name as created_by_name
                                                 {sql} order by m.created_at desc, m.id desc limit :lim offset :off"""), p).mappings()]
    with_case_size(db, rows)
    return {"items": rows, "total": total}


def reconcile(db: Session) -> dict:
    """Ledger vs balances: every balance must equal the sum of its movements. Any row returned is a defect to investigate."""
    rows = [dict(r) for r in db.execute(text("""
        select coalesce(b.product_id, m.product_id) as product_id, coalesce(b.stock_location_id, m.stock_location_id) as location_id,
               coalesce(b.quantity_pieces, 0) as balance_pieces, coalesce(m.total, 0) as ledger_pieces
        from stock_balances b full join (select product_id, stock_location_id, sum(quantity_delta_pieces) as total from stock_movements group by 1, 2) m
          on m.product_id = b.product_id and m.stock_location_id = b.stock_location_id
        where coalesce(b.quantity_pieces, 0) <> coalesce(m.total, 0) or coalesce(b.quantity_pieces, 0) < 0""")).mappings()]
    checked = db.execute(text("select count(*) from stock_balances")).scalar_one()
    return {"checked": checked, "mismatches": rows, "ok": not rows}


# ---- reports ---------------------------------------------------------------------------------------------------------------------------------------------

def _range(date_from: date | None, date_to: date | None) -> dict:
    end = (date_to or date.today()) + timedelta(days=1)
    start = date_from or (end - timedelta(days=31))
    return {"df": datetime.combine(start, datetime.min.time(), tzinfo=timezone.utc), "dt": datetime.combine(end, datetime.min.time(), tzinfo=timezone.utc)}


def report_products(db: Session, date_from: date | None, date_to: date | None) -> list[dict]:
    rows = db.execute(text("""
        select p.id as product_id, p.product_code, p.name as product_name, cs.piece_quantity as per_case,
               coalesce(sum(b.quantity_pieces) filter (where l.location_type = 'GODOWN'), 0) as godown_pieces,
               coalesce(sum(b.quantity_pieces) filter (where l.location_type = 'VEHICLE'), 0) as vehicle_pieces,
               coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.movement_type = 'INWARD_APPROVED' and m.created_at >= :df and m.created_at < :dt), 0) as inward_pieces,
               coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.movement_type = 'DAMAGE_WRITE_OFF' and m.created_at >= :df and m.created_at < :dt), 0) as damaged_pieces,
               coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = p.id and m.movement_type = 'SHORTAGE_WRITE_OFF' and m.created_at >= :df and m.created_at < :dt), 0) as shortage_pieces
        from products p left join stock_balances b on b.product_id = p.id left join stock_locations l on l.id = b.stock_location_id
        left join product_packaging_options cs on cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active
        where p.status = 'APPROVED' group by p.id, p.product_code, p.name, cs.piece_quantity order by p.name"""), _range(date_from, date_to)).mappings()
    out = []
    for r in rows:
        total = int(r["godown_pieces"]) + int(r["vehicle_pieces"])
        c, lo = split(total, r["per_case"])
        out.append({"product_id": r["product_id"], "product_code": r["product_code"], "product_name": r["product_name"], "godown_pieces": int(r["godown_pieces"]),
                    "vehicle_pieces": int(r["vehicle_pieces"]), "total_pieces": total, "cases": c, "loose_pieces": lo, "inward_pieces": int(r["inward_pieces"]),
                    "damaged_pieces": int(r["damaged_pieces"]), "shortage_pieces": int(r["shortage_pieces"]), "case_pieces": r["per_case"]})
    return out


def report_salesmen(db: Session, date_from: date | None, date_to: date | None) -> list[dict]:
    out = [dict(r) | {k: int(r[k]) for k in ("held_pieces", "loaded_pieces", "unloaded_pieces", "sold_pieces", "returned_pieces", "damaged_pieces")} for r in db.execute(text("""
        select ve.id as vehicle_id, ve.vehicle_name, ve.registration_number, a.salesman_id, a.salesman_name, l.id as location_id,
               coalesce((select sum(b.quantity_pieces) from stock_balances b where b.stock_location_id = l.id), 0) as held_pieces,
               coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.stock_location_id = l.id and m.movement_type = 'VEHICLE_LOAD_IN' and m.created_at >= :df and m.created_at < :dt), 0) as loaded_pieces,
               coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.stock_location_id = l.id and m.movement_type = 'VEHICLE_UNLOAD_OUT' and m.created_at >= :df and m.created_at < :dt), 0) as unloaded_pieces,
               coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.stock_location_id = l.id and m.movement_type like 'SALE%' and m.created_at >= :df and m.created_at < :dt), 0) as sold_pieces,
               coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.stock_location_id = l.id and m.movement_type like 'RETURN%' and m.created_at >= :df and m.created_at < :dt), 0) as returned_pieces,
               coalesce((select -sum(m.quantity_delta_pieces) from stock_movements m where m.stock_location_id = l.id and m.movement_type = 'DAMAGE_WRITE_OFF' and m.created_at >= :df and m.created_at < :dt), 0) as damaged_pieces
        from vehicles ve join stock_locations l on l.vehicle_id = ve.id
        left join lateral (select (array_agg(va.salesman_id order by va.assigned_from, u.full_name))[1] as salesman_id, string_agg(u.full_name, ', ' order by va.assigned_from, u.full_name) as salesman_name
                             from vehicle_assignments va join users u on u.id = va.salesman_id
                            where va.vehicle_id = ve.id and va.assigned_from <= now() and (va.assigned_to is null or va.assigned_to > now())) a on true
        order by a.salesman_name nulls last, ve.vehicle_name"""), _range(date_from, date_to)).mappings()]
    per_product: dict = {}
    for r in db.execute(text("""
        select stock_location_id as location_id, product_id,
               coalesce(sum(quantity_delta_pieces) filter (where movement_type = 'VEHICLE_LOAD_IN' and created_at >= :df and created_at < :dt), 0) as loaded,
               coalesce(-sum(quantity_delta_pieces) filter (where movement_type = 'VEHICLE_UNLOAD_OUT' and created_at >= :df and created_at < :dt), 0) as unloaded,
               coalesce(-sum(quantity_delta_pieces) filter (where movement_type like 'SALE%' and created_at >= :df and created_at < :dt), 0) as sold,
               coalesce(sum(quantity_delta_pieces) filter (where movement_type like 'RETURN%' and created_at >= :df and created_at < :dt), 0) as returned,
               coalesce(-sum(quantity_delta_pieces) filter (where movement_type = 'DAMAGE_WRITE_OFF' and created_at >= :df and created_at < :dt), 0) as damaged
        from stock_movements group by stock_location_id, product_id"""), _range(date_from, date_to)).mappings():
        per_product.setdefault(r["location_id"], {})[r["product_id"]] = dict(r)
    held: dict = {}
    for r in db.execute(text("select stock_location_id, product_id, quantity_pieces from stock_balances")).all():
        held.setdefault(r[0], {})[r[1]] = int(r[2])
    with_case_size(db, sizes := [{"product_id": i} for i in {p for d in (*per_product.values(), *held.values()) for p in d}])
    per = {r["product_id"]: r["case_pieces"] for r in sizes}
    for row in out:
        loc = row["location_id"]
        for key in ("held", "loaded", "unloaded", "sold", "returned", "damaged"):
            pairs = [(q, per.get(p)) for p, q in held.get(loc, {}).items()] if key == "held" else [(m[key], per.get(p)) for p, m in per_product.get(loc, {}).items()]
            row[f"{key}_cases"], row[f"{key}_loose"] = qty.mixed_pack_split(pairs)
    return out


# ---- salesman: My Stock ----------------------------------------------------------------------------------------------------------------------------------

def my_stock(db: Session, principal: Principal, *, search: str | None, status: str | None, vehicle_id: UUID | None = None) -> dict:
    mine = my_vehicles(db, principal)
    v = next((x for x in mine if vehicle_id is None or x["id"] == vehicle_id), None)
    if vehicle_id is not None and v is None:
        raise forbidden("That vehicle is not assigned to you")
    if v is None:
        return {"vehicles": [], "vehicle": None, "items": [], "summary": {"products": 0, "out_of_stock": 0, "low": 0, "total_pieces": 0}, "recent": []}
    stock = stock_rows(db, location_type="VEHICLE", location_id=v["location_id"], held_only=True, search=search, status=status, limit=500)
    recent = [dict(r) for r in db.execute(text("""select m.created_at, m.movement_type, m.quantity_delta_pieces, p.name as product_name, m.product_id from stock_movements m join products p on p.id = m.product_id
                                                  where m.stock_location_id = :l order by m.created_at desc, m.id desc limit 30"""), {"l": v["location_id"]}).mappings()]
    with_case_size(db, recent)
    return {"vehicles": mine, "vehicle": {"id": v["id"], "vehicle_name": v["vehicle_name"], "registration_number": v["registration_number"], "location_id": v["location_id"]},
            "items": stock["items"], "summary": stock["summary"], "recent": recent, "flow": vehicle_flow(db, v["location_id"], principal.user_id)}


_FLOW_SQL = """
select p.id as product_id, p.product_code, p.name as product_name,
       (select o.piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active limit 1) as pieces_per_case,
       coalesce(sum(m.quantity_delta_pieces) filter (where m.movement_type = 'VEHICLE_LOAD_IN'), 0)::bigint as loaded,
       coalesce(-sum(m.quantity_delta_pieces) filter (where m.movement_type = 'VEHICLE_UNLOAD_OUT'), 0)::bigint as unloaded,
       coalesce(-sum(m.quantity_delta_pieces) filter (where m.movement_type in ('SALE_OUT', 'SALE_ORDER_OUT')), 0)::bigint as sold,
       coalesce(sum(m.quantity_delta_pieces) filter (where m.movement_type = 'RETURN_IN'), 0)::bigint as returned,
       coalesce(-sum(m.quantity_delta_pieces) filter (where m.movement_type = 'DAMAGE_WRITE_OFF'), 0)::bigint as damaged,
       coalesce(sum(m.quantity_delta_pieces) filter (where m.movement_type in ('CORRECTION_ADD', 'CORRECTION_REMOVE', 'SHORTAGE_WRITE_OFF')), 0)::bigint as adjusted,
       coalesce(sum(m.quantity_delta_pieces), 0)::bigint as current_pieces
from stock_movements m join products p on p.id = m.product_id
where m.stock_location_id = :l group by p.id, p.product_code, p.name order by p.name
"""


def vehicle_flow(db: Session, location_id: UUID, salesman_id: UUID) -> list[dict]:
    """Per product on ONE vehicle: loaded, unloaded, sold, returned, damaged, adjusted, what it holds now and what is free to sell. Built from the ledger, so it always reconciles with the balance."""
    out = []
    for r in db.execute(text(_FLOW_SQL), {"l": location_id}).mappings():
        d = dict(r)
        d["available_pieces"] = max(int(d["current_pieces"]), 0)
        out.append(d)
    return out


def my_movements(db: Session, principal: Principal, *, product_id: UUID | None, limit: int, offset: int, vehicle_id: UUID | None = None) -> dict:
    """Movement history of the salesman's OWN vehicle only (never another vehicle, never the godown)."""
    v = next((x for x in my_vehicles(db, principal) if vehicle_id is None or x["id"] == vehicle_id), None)
    if vehicle_id is not None and v is None:
        raise forbidden("That vehicle is not assigned to you")
    if v is None:
        return {"items": [], "total": 0}
    p = {"l": v["location_id"], "pr": product_id, "lim": limit, "off": offset}
    where = "m.stock_location_id = :l and (cast(:pr as uuid) is null or m.product_id = :pr)"
    total = db.execute(text(f"select count(*) from stock_movements m where {where}"), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"""select m.id, m.created_at, m.movement_type, m.quantity_delta_pieces, m.reference_type, p.name as product_name, p.product_code, p.id as product_id
                                                 from stock_movements m join products p on p.id = m.product_id where {where} order by m.created_at desc, m.id desc limit :lim offset :off"""), p).mappings()]
    with_case_size(db, rows)
    return {"items": rows, "total": total}


# ---- customer: availability only -------------------------------------------------------------------------------------------------------------------------

def sellable_pieces(db: Session, product_ids: list[UUID]) -> dict[UUID, int]:
    """Pieces a customer may still order per product (godown stock not already promised). Used only to validate; the quantity never leaves the server."""
    if not product_ids:
        return {}
    return {r[0]: int(r[1]) for r in db.execute(text("select product_id, sellable_pieces from inventory_sellable(cast(:ids as uuid[]))"), {"ids": product_ids}).all()}


def availability(db: Session, product_ids: list[UUID] | None) -> list[dict]:
    """Status only. Quantities, costs and locations never leave the server on this path."""
    if product_ids is None:
        product_ids = [r[0] for r in db.execute(text("select id from products where status = 'APPROVED'")).all()]
    if not product_ids:
        return []
    got = {r[0]: int(r[1]) for r in db.execute(text("select product_id, sellable_pieces from inventory_sellable(cast(:ids as uuid[]))"), {"ids": product_ids}).all()}
    return [{"product_id": pid, "status": "AVAILABLE" if got.get(pid, 0) > 0 else "OUT_OF_STOCK"} for pid in product_ids]



# ---- suppliers ----------------------------------------------------------------------------------------------------------------------------------------------
def list_suppliers(db: Session) -> list[dict]:
    """Active suppliers for the inward form. The fictional "[DEMO]" suppliers are never offered."""
    return [dict(r) for r in db.execute(text("select id, name, phone, gstin from suppliers where active and name not like '[DEMO]%' order by name")).mappings()]


def create_supplier(db: Session, principal: Principal, name: str, phone: str | None = None, gstin: str | None = None) -> dict:
    """Adds a supplier from the stock-inward form (same permission as entering an inward). Names are unique ignoring case and extra spaces."""
    clean = " ".join(name.split())
    if len(clean) < 2:
        raise bad_request("SUPPLIER_NAME_REQUIRED", "Enter the supplier name")
    if clean.upper().startswith("[DEMO]"):
        raise bad_request("SUPPLIER_NAME_RESERVED", "Choose a real supplier name")
    gst = (gstin or "").strip().upper() or None
    if gst and (len(gst) != 15 or not gst.isalnum()):
        raise bad_request("SUPPLIER_GSTIN_INVALID", "A GSTIN has 15 letters and digits")
    dup = db.execute(text("select id, name, phone, gstin from suppliers where lower(regexp_replace(trim(name), '\\s+', ' ', 'g')) = lower(:n)"), {"n": clean}).mappings().first()
    if dup is not None:
        raise conflict("SUPPLIER_EXISTS", f"{dup['name']} is already a supplier")
    row = db.execute(text("insert into suppliers (name, phone, gstin) values (:n, :p, :g) returning id, name, phone, gstin"),
                     {"n": clean, "p": (phone or "").strip() or None, "g": gst}).mappings().one()
    audit(db, actor_id=principal.user_id, action="inventory.supplier_created", entity_type="supplier", entity_id=row["id"], detail={"name": clean})
    db.commit()
    return dict(row)


def with_case_size(db: Session, rows: list[dict]) -> list[dict]:
    """Adds each row's own case size (None = no case), so screens can show cases first. Rows need product_id."""
    ids = list({r["product_id"] for r in rows})
    sizes = dict(db.execute(text("select product_id, piece_quantity from product_packaging_options where unit_code = 'CASE' and active and product_id = any(:ids)"), {"ids": ids}).all()) if ids else {}
    for r in rows:
        r["case_pieces"] = sizes.get(r["product_id"])
    return rows
