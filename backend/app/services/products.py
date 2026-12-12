import json
from decimal import ROUND_HALF_UP, Decimal
from uuid import UUID

from sqlalchemy import select, text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.domain.packaging import Packaging, PackagingError, validate_packaging
from app.models import FileAssets, Products
from app.security.principal import Principal
from app.services.notifications import admin_ids, notify

UNITS = (("CASE", "Case"), ("HALF_CASE", "Half case"), ("QUARTER_CASE", "Quarter case"), ("PIECE", "Piece"))
FIELDS = ("name", "description", "barcode", "category_id", "brand_id", "manufacturer_id", "image_file_id", "hsn_code")


# ---------------------------------------------------------------- who may change which field
# Every editable field of a product, in one place. Administrators change any of them at once. Office staff on an APPROVED product change STAFF_IMMEDIATE
# at once and everything else becomes a pending request: the approved value stays in force until an administrator decides. Manufacturer is
# not chosen by anyone: it follows the brand. Category is the product's own: the brand's category is only the default suggested for a new product, and a change
# of category is an approval-required field for office staff. Outside this tuple: packaging (pieces per case, half, quarter),
# piece MRP and the retailer price (the price workflow, below) and status (administrator only) always need an administrator when office staff ask.
STAFF_IMMEDIATE = frozenset({"name", "hsn_code", "image_file_id"})
STAFF_NEEDS_APPROVAL = frozenset({"description", "barcode", "brand_id", "category_id", "manufacturer_id"})
if set(FIELDS) != STAFF_IMMEDIATE | STAFF_NEEDS_APPROVAL:
    raise RuntimeError("every editable product field must be classified as immediate or approval-required for office staff")
LABELS = {"name": "Name", "description": "Description", "barcode": "Barcode", "brand_id": "Brand", "category_id": "Category", "manufacturer_id": "Manufacturer",
          "image_file_id": "Product image", "hsn_code": "HSN code", "packaging": "Packaging (pieces per case)", "status": "Status"}
PENDING_MESSAGE = "Your product changes have been submitted for Admin approval. The existing approved product information will remain active until the changes are approved."


def _jsonable(v):
    return str(v) if isinstance(v, UUID) else v


def _packaging_now(db: Session, product_id: UUID) -> dict:
    rows = {r[0]: r[1] for r in db.execute(text("select unit_code, piece_quantity from product_packaging_options where product_id = :p and active"), {"p": product_id})}
    return {"pieces_per_case": rows.get("CASE"), "half_case_pieces": rows.get("HALF_CASE"), "quarter_case_pieces": rows.get("QUARTER_CASE")}


def _names(keys) -> str:
    return ", ".join(LABELS.get(k, k) for k in sorted(keys))


def _submit_request(db: Session, principal: Principal, p: Products, fields: dict, base: dict) -> UUID:
    """Stores what was asked for, plus the approved values the person was looking at (`_base`) so a later approval can tell whether they moved on. The product is not touched."""
    payload = {k: _jsonable(v) for k, v in fields.items()}
    for rid, data in db.execute(text("select id, proposed_data from product_change_requests where product_id = :p and requested_by = :u and status = 'PENDING'"), {"p": p.id, "u": principal.user_id}):
        if {k: v for k, v in (data or {}).items() if not k.startswith("_")} == payload:
            return rid   # the same request is already waiting: no duplicate
    payload["_base"] = base
    rid = db.execute(text("insert into product_change_requests (product_id, request_type, proposed_data, requested_by) values (:p, 'PRODUCT_UPDATE', cast(:d as jsonb), :u) returning id"),
                     {"p": p.id, "d": json.dumps(payload), "u": principal.user_id}).scalar_one()
    who = db.execute(text("select full_name from users where id = :u"), {"u": principal.user_id}).scalar() or "Office staff"
    notify(db, admin_ids(db), title="Product change waiting for approval", body=f"{who} asked to change {_names(fields)} on {p.name} ({p.product_code}).", kind="PRODUCT_CHANGE_REQUESTED",
           ref_type="product", ref_id=p.id, dedupe=f"cr:{rid}:requested")
    notify(db, [principal.user_id], title="Change submitted for approval", body=PENDING_MESSAGE, kind="PRODUCT_CHANGE_SUBMITTED", ref_type="product", ref_id=p.id, dedupe=f"cr:{rid}:submitted")
    return rid


def change_conflicts(db: Session, product: Products, data: dict) -> list[str]:
    """Requested fields whose approved value is no longer what the requester saw (an administrator or another approval changed it since)."""
    base = data.get("_base") or {}
    out = []
    for k in data:
        if k.startswith("_") or k not in base:
            continue
        cur = _packaging_now(db, product.id) if k == "packaging" else _jsonable(getattr(product, k, None))
        if cur != base[k]:
            out.append(k)
    return out


def _check_packaging(ppc: int, half: int | None, quarter: int | None) -> None:
    try:
        validate_packaging(Packaging(ppc, half, quarter))
    except PackagingError as e:
        raise bad_request("INVALID_PACKAGING", str(e)) from None


def _check_prices(piece_mrp: Decimal, retailer_case: Decimal | None, ppc: int) -> None:
    """The retailer's case price can never exceed the case MRP (piece MRP x pieces per case). Nothing is assumed about tax: both are plain amounts.
    A missing retailer price is allowed on a pending price ("Pending retailer price") but never on an approved one."""
    if retailer_case is not None and retailer_case > piece_mrp * ppc:
        raise bad_request("PRICE_ABOVE_MRP", f"The retailer price per case cannot be higher than the case MRP ({piece_mrp * ppc})")


def _check_category(db: Session, category_id) -> None:
    """A category chosen for a product must exist and be active. (A product that keeps the category it already has is never checked: deactivating a category leaves its products as they are.)"""
    row = db.execute(text("select name, active from categories where id = :c"), {"c": category_id}).first()
    if row is None:
        raise bad_request("REFERENCE_NOT_FOUND", "That category does not exist")
    if not row[1]:
        raise bad_request("CATEGORY_INACTIVE", f"The category '{row[0]}' is inactive and cannot be given to a product. Choose an active category, or ask an Admin to activate it under Masters > Categories.")


def _brand_classification(db: Session, brand_id, *, new_assignment: bool = True, need_category: bool = True) -> tuple[UUID | None, UUID]:
    """(default category_id, manufacturer_id) a brand defines. The manufacturer always follows the brand. The brand's category is only the DEFAULT for a product:
    the product keeps its own category_id, chosen independently.

    new_assignment: the product is being given this brand now (created, or switched to it). Then the brand, and the manufacturer (and, when need_category, the default
    category) it carries, must all be active. A product that keeps the brand it already has is never blocked: deactivating a master record leaves existing products as they are.
    need_category: False when the caller supplies the category itself, so the brand's default category (missing or inactive) is irrelevant."""
    if brand_id is None:
        raise bad_request("BRAND_REQUIRED", "Select a Brand. The Manufacturer is set automatically from the Brand, and the Category is suggested from it.")
    row = db.execute(text("select b.name, b.category_id, b.manufacturer_id, b.active, c.name, c.active, m.name, m.active "
                          "from brands b left join categories c on c.id = b.category_id left join manufacturers m on m.id = b.manufacturer_id where b.id = :b"), {"b": brand_id}).first()
    if row is None:
        raise bad_request("REFERENCE_NOT_FOUND", "That brand does not exist")
    missing = [label for label, v in (("Category", row[1] if need_category else True), ("Manufacturer", row[2])) if v is None]
    if missing:
        raise bad_request("BRAND_MAPPING_INCOMPLETE", f"The brand '{row[0]}' has no {' or '.join(missing)} configured. Ask an Admin to set it under Masters > Brands, then try again.")
    if new_assignment:
        if not row[3]:
            raise bad_request("BRAND_INACTIVE", f"The brand '{row[0]}' is inactive and cannot be given to a product. Choose an active brand, or ask an Admin to activate it under Masters > Brands.")
        if need_category and not row[5]:
            raise bad_request("CATEGORY_INACTIVE", f"The brand '{row[0]}' belongs to the inactive category '{row[4]}', so it cannot be given to a product now. Ask an Admin to activate the category or move the brand to another category.")
        if not row[7]:
            raise bad_request("MANUFACTURER_INACTIVE", f"The brand '{row[0]}' belongs to the inactive manufacturer '{row[6]}', so it cannot be given to a product now. Ask an Admin to activate the manufacturer or move the brand to another manufacturer.")
    return row[1], row[2]


def _unique_error(e: IntegrityError) -> Exception:
    text_ = str(e.orig)
    if "barcode" in text_:
        return conflict("BARCODE_EXISTS", "Another product already uses that barcode")
    if "product_code" in text_:
        return conflict("PRODUCT_CODE_EXISTS", "Another product already uses that product code")
    return bad_request("INVALID_PRODUCT", "The product could not be saved")


def _write_packaging(db: Session, product_id: UUID, ppc: int, half: int | None, quarter: int | None) -> None:
    sizes = {"CASE": ppc, "HALF_CASE": half, "QUARTER_CASE": quarter, "PIECE": 1}
    for unit, label in UNITS:
        if sizes[unit] is None:
            db.execute(text("update product_packaging_options set active = false where product_id = :p and unit_code = :u"), {"p": product_id, "u": unit})
        else:
            db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity, active) values (:p, :u, :n, :q, true) "
                            "on conflict (product_id, unit_code) do update set piece_quantity = excluded.piece_quantity, active = true"), {"p": product_id, "u": unit, "n": label, "q": sizes[unit]})


def _insert_price(db: Session, principal: Principal, product_id: UUID, ppc: int, piece_mrp: Decimal, retailer_case: Decimal | None) -> UUID:
    # an internal reference rate; billed amounts are computed once per line from the case price. No retailer price yet -> no reference rate either.
    reference = None if retailer_case is None else (retailer_case / ppc).quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)
    return db.execute(text("insert into product_prices (product_id, full_case_price, piece_price, piece_mrp, pieces_per_case, effective_from, created_by) "
                           "values (:p, :c, :r, :m, :n, now(), :u) returning id"),
                      {"p": product_id, "c": retailer_case, "r": reference, "m": piece_mrp, "n": ppc, "u": principal.user_id}).scalar_one()


def _need_retailer_price(retailer_case: Decimal | None) -> None:
    if retailer_case is None:
        raise bad_request("RETAILER_PRICE_REQUIRED", "A price cannot be approved before the retailer price is entered")


def _need_approver(principal: Principal) -> None:
    if not principal.has("product:approve"):
        raise forbidden("Only an administrator can approve")


def create_product(db: Session, principal: Principal, req) -> UUID:
    _check_packaging(req.pieces_per_case, req.half_case_pieces, req.quarter_case_pieces)
    _check_prices(req.piece_mrp, req.retailer_case_price, req.pieces_per_case)
    default_category, manufacturer_id = _brand_classification(db, req.brand_id, need_category=req.category_id is None)   # the manufacturer follows the brand; any manufacturer sent is ignored
    if req.category_id is not None:
        _check_category(db, req.category_id)   # the product's own category, chosen by the user
    category_id = req.category_id if req.category_id is not None else default_category   # none chosen: the brand's default category
    if req.approve_now:
        _need_approver(principal)
        _need_retailer_price(req.retailer_case_price)
    p = Products(product_code=req.product_code.strip(), name=req.name.strip(), description=req.description, barcode=req.barcode, category_id=category_id,
                 brand_id=req.brand_id, manufacturer_id=manufacturer_id, hsn_code=req.hsn_code, created_by=principal.user_id)
    db.add(p)
    try:
        db.flush()
    except IntegrityError as e:
        db.rollback()
        raise _unique_error(e) from None
    _write_packaging(db, p.id, req.pieces_per_case, req.half_case_pieces, req.quarter_case_pieces)
    price_id = _insert_price(db, principal, p.id, req.pieces_per_case, req.piece_mrp, req.retailer_case_price)
    if req.approve_now:
        db.execute(text("select approve_product(:p, :u, true)"), {"p": p.id, "u": principal.user_id})
        db.execute(text("select approve_price(:i, :u, true)"), {"i": price_id, "u": principal.user_id})
    audit(db, actor_id=principal.user_id, action="product.created", entity_type="product", entity_id=p.id, detail={"approved": req.approve_now})
    db.commit()
    return p.id


def _apply(db: Session, product: Products, changes: dict, user_id: UUID) -> None:
    for k, v in changes.items():
        if k == "image_file_id" and v is not None:
            asset = db.get(FileAssets, v)
            if asset is None or asset.bucket_name != "product-images" or asset.upload_status != "UPLOADED":
                raise bad_request("INVALID_IMAGE", "Upload the image first and use the file you uploaded")
            asset.entity_type, asset.entity_id = "product", product.id
        setattr(product, k, v)
    product.updated_by = user_id


def _collect_changes(req) -> dict:
    d = req.model_dump(exclude_unset=True)
    changes = {k: d[k] for k in ("name", "description", "image_file_id", "category_id") if d.get(k) is not None}   # category is the product's own; manufacturer is never sent: the brand decides it
    for k in ("brand_id", "barcode"):
        if getattr(req, "clear_" + (k.split("_")[0] if k != "barcode" else "barcode")):
            changes[k] = None
        elif d.get(k) is not None:
            changes[k] = d[k]
    if getattr(req, "clear_hsn", False):
        changes["hsn_code"] = None
    elif d.get("hsn_code") is not None:
        changes["hsn_code"] = d["hsn_code"]
    if "description" in d and d["description"] is None:
        changes["description"] = None
    if isinstance(changes.get("barcode"), str) and not changes["barcode"].strip():
        changes["barcode"] = None
    return changes


def update_product(db: Session, principal: Principal, product_id: UUID, req) -> dict:
    """Saves what the caller may save now and queues the rest. Returns {"applied": [...], "pending": [...], "request_id": id | None}.
    Administrator: everything now. Office staff on an approved product: name, HSN code and image now; every other field as one pending request."""
    p = db.get(Products, product_id)
    if p is None:
        raise not_found("Product")
    changes = _collect_changes(req)
    if "brand_id" in changes:
        if changes["brand_id"] is None:
            raise bad_request("BRAND_REQUIRED", "A product must have a Brand: it decides the Category and Manufacturer")
        if changes["brand_id"] != p.brand_id:
            # a new brand brings its manufacturer; the category stays what the product has unless the caller chose another (never reassigned silently)
            changes["manufacturer_id"] = _brand_classification(db, changes["brand_id"], need_category=False)[1]
    if "category_id" in changes:
        if changes["category_id"] == p.category_id:
            del changes["category_id"]   # not a change: nothing is saved, audited or sent for approval
        else:
            _check_category(db, changes["category_id"])
    new_status = req.status
    admin = principal.has("product:approve")
    if new_status and not admin:
        raise forbidden("Only an administrator can activate or deactivate a product")
    applied: list[str] = []
    pending: list[str] = []
    request_id = None
    before: dict = {}
    after: dict = {}
    try:
        if admin or p.status.value in ("PENDING", "REJECTED"):
            was_rejected = p.status.value == "REJECTED" and not admin
            before = {k: _jsonable(getattr(p, k)) for k in changes}
            if admin and new_status and new_status != p.status.value:
                if p.status.value not in ("APPROVED", "INACTIVE"):
                    raise conflict("NOT_ACTIVATABLE", "Only an approved product can be activated or deactivated")
                before["status"] = p.status.value
                p.status = new_status
                applied.append("status")
            _apply(db, p, changes, principal.user_id)
            db.flush()
            if was_rejected:
                db.execute(text("select resubmit_product(:p)"), {"p": p.id})  # editing a rejected product resubmits it (status itself is guarded)
                db.refresh(p)
            applied += sorted(changes)
            after = {k: _jsonable(getattr(p, k)) if k != "status" else str(getattr(p.status, "value", p.status)) for k in before}
        else:
            if not changes:
                raise bad_request("NOTHING_TO_CHANGE", "No changes were sent")
            now = {k: v for k, v in changes.items() if k in STAFF_IMMEDIATE}
            later = {k: v for k, v in changes.items() if k not in STAFF_IMMEDIATE and k != "manufacturer_id"}   # the manufacturer follows the brand when it is approved; a category change is requested
            base = {k: _jsonable(getattr(p, k)) for k in later}
            before = {k: _jsonable(getattr(p, k)) for k in now}
            if now:
                _apply(db, p, now, principal.user_id)   # the two kinds are handled independently: these are in effect now
                db.flush()
                applied = sorted(now)
                after = {k: _jsonable(getattr(p, k)) for k in now}
            if later:
                request_id = _submit_request(db, principal, p, later, base)
                pending = sorted(later)
        db.flush()
    except IntegrityError as e:
        db.rollback()
        raise _unique_error(e) from None
    if applied:
        audit(db, actor_id=principal.user_id, action="product.updated", entity_type="product", entity_id=p.id, detail={"fields": sorted(applied), "before": before, "after": after})
    if pending:
        audit(db, actor_id=principal.user_id, action="product.change_requested", entity_type="product", entity_id=p.id, detail={"fields": pending, "request_id": str(request_id)})
    db.commit()
    return {"applied": applied, "pending": pending, "request_id": request_id, "message": PENDING_MESSAGE if pending else None}


def set_packaging(db: Session, principal: Principal, product_id: UUID, req) -> dict:
    """Pieces per case, half case and quarter case decide how a product is ordered and billed. An administrator sets them now; office staff on an approved
    product submit them for approval and the approved packaging stays in force until then."""
    p = db.get(Products, product_id)
    if p is None:
        raise not_found("Product")
    _check_packaging(req.pieces_per_case, req.half_case_pieces, req.quarter_case_pieces)
    wanted = {"pieces_per_case": req.pieces_per_case, "half_case_pieces": req.half_case_pieces, "quarter_case_pieces": req.quarter_case_pieces}
    current = _packaging_now(db, product_id)
    if not principal.has("product:approve") and p.status.value not in ("PENDING", "REJECTED"):
        if wanted == current:
            raise bad_request("NOTHING_TO_CHANGE", "The packaging is already like that")
        rid = _submit_request(db, principal, p, {"packaging": wanted}, {"packaging": current})
        audit(db, actor_id=principal.user_id, action="product.change_requested", entity_type="product", entity_id=product_id, detail={"fields": ["packaging"], "request_id": str(rid)})
        db.commit()
        return {"applied": [], "pending": ["packaging"], "request_id": rid, "message": PENDING_MESSAGE}
    _write_packaging(db, product_id, req.pieces_per_case, req.half_case_pieces, req.quarter_case_pieces)
    try:
        db.execute(text("set constraints all immediate"))
    except DBAPIError:
        db.rollback()
        raise bad_request("INVALID_PACKAGING", "That packaging combination is not allowed") from None
    audit(db, actor_id=principal.user_id, action="product.packaging_changed", entity_type="product", entity_id=product_id, detail={"before": current, "after": wanted})
    db.commit()
    return {"applied": ["packaging"], "pending": [], "request_id": None, "message": None}


def propose_price(db: Session, principal: Principal, product_id: UUID, req) -> UUID:
    p = db.get(Products, product_id)
    if p is None:
        raise not_found("Product")
    ppc = db.execute(text("select piece_quantity from product_packaging_options where product_id = :p and unit_code = 'CASE' and active"), {"p": product_id}).scalar()
    if not ppc:
        raise bad_request("NO_CASE_SIZE", "Set the pieces per case before pricing this product")
    _check_prices(req.piece_mrp, req.retailer_case_price, ppc)
    if db.execute(text("select 1 from product_prices where product_id = :p and approval_status = 'PENDING' limit 1"), {"p": product_id}).first():
        raise conflict("PRICE_PENDING", "A price change for this product is already waiting for approval")
    if req.approve_now:
        _need_approver(principal)
        _need_retailer_price(req.retailer_case_price)
    price_id = _insert_price(db, principal, product_id, ppc, req.piece_mrp, req.retailer_case_price)
    if req.approve_now:
        db.execute(text("select approve_price(:i, :u, true)"), {"i": price_id, "u": principal.user_id})
    audit(db, actor_id=principal.user_id, action="price.proposed", entity_type="product", entity_id=product_id, detail={"approved": req.approve_now})
    if not req.approve_now:
        who = db.execute(text("select full_name from users where id = :u"), {"u": principal.user_id}).scalar() or "Office staff"
        notify(db, admin_ids(db), title="Price change waiting for approval", body=f"{who} proposed a new price for {p.name} ({p.product_code}). The current approved price stays in force until you decide.",
               kind="PRICE_CHANGE_REQUESTED", ref_type="product", ref_id=product_id, dedupe=f"price:{price_id}:requested")
        notify(db, [principal.user_id], title="Price change submitted for approval", body=PENDING_MESSAGE, kind="PRICE_CHANGE_SUBMITTED", ref_type="product", ref_id=product_id, dedupe=f"price:{price_id}:submitted")
    db.commit()
    return price_id


def save_pricing(db: Session, principal: Principal, product_id: UUID, req) -> dict:
    """Administrator: edit every price field of a product in one atomic step.

    Pieces per case, piece MRP and retailer selling price are validated together (case MRP is always piece MRP x pieces per case and is
    never entered). History is kept: an approved price is never edited. A price still waiting for approval is updated in place; otherwise a new price row is
    written (and, when approve_now is set, approved, which closes the previous approved row at the same instant)."""
    _need_approver(principal)
    p = db.get(Products, product_id)
    if p is None:
        raise not_found("Product")
    ppc = req.pieces_per_case
    _check_packaging(ppc, req.half_case_pieces, req.quarter_case_pieces)
    _check_prices(req.piece_mrp, req.retailer_case_price, ppc)
    if req.approve_now:
        _need_retailer_price(req.retailer_case_price)
    old_pack = {r[0]: r[1] for r in db.execute(text("select unit_code, piece_quantity from product_packaging_options where product_id = :p and active"), {"p": product_id})}
    pack_changed = (old_pack.get("CASE"), old_pack.get("HALF_CASE"), old_pack.get("QUARTER_CASE")) != (ppc, req.half_case_pieces, req.quarter_case_pieces)
    cur = db.execute(text("select id, piece_mrp, pieces_per_case, full_case_price from product_prices where product_id = :p and approval_status = 'APPROVED' "
                          "and effective_from <= now() and (effective_to is null or effective_to > now()) order by effective_from desc limit 1"), {"p": product_id}).first()
    pend = db.execute(text("select id, piece_mrp, pieces_per_case, full_case_price from product_prices where product_id = :p and approval_status = 'PENDING' "
                           "order by created_at desc limit 1 for update"), {"p": product_id}).first()
    # An approved case price means "this much for a case of N pieces": changing N while the old approved price stays in force would mis-price every bill.
    if cur is not None and cur.pieces_per_case is not None and cur.pieces_per_case != ppc and not req.approve_now:
        raise bad_request("APPROVE_WITH_CASE_SIZE", "Changing the pieces per case changes what the approved case price means. Save it together with the new prices and approve them immediately.")
    new = (req.piece_mrp, ppc, req.retailer_case_price)
    base = pend or cur
    same_price = base is not None and (base.piece_mrp, base.pieces_per_case, base.full_case_price) == new
    if same_price and not pack_changed and not (req.approve_now and pend is not None):
        raise bad_request("NOTHING_TO_CHANGE", "No pricing changes were made")
    if pack_changed:
        _write_packaging(db, product_id, ppc, req.half_case_pieces, req.quarter_case_pieces)
        try:
            db.execute(text("set constraints all immediate"))
        except DBAPIError:
            db.rollback()
            raise bad_request("INVALID_PACKAGING", "That packaging combination is not allowed") from None
    price_id, how = None, "unchanged"
    if not same_price:
        reference = None if req.retailer_case_price is None else (req.retailer_case_price / ppc).quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)
        if pend is not None:   # not yet approved: nothing historical is overwritten
            db.execute(text("update product_prices set piece_mrp = :m, pieces_per_case = :n, full_case_price = :c, piece_price = :r where id = :i"),
                       {"m": req.piece_mrp, "n": ppc, "c": req.retailer_case_price, "r": reference, "i": pend.id})
            price_id, how = pend.id, "pending_updated"
        else:
            price_id, how = _insert_price(db, principal, product_id, ppc, req.piece_mrp, req.retailer_case_price), "pending_created"
    else:
        price_id = pend.id if pend is not None else None
    approved = False
    if req.approve_now and price_id is not None and (pend is not None or how == "pending_created"):
        db.execute(text("select approve_price(:i, :u, true)"), {"i": price_id, "u": principal.user_id})
        approved = True
    db.flush()
    audit(db, actor_id=principal.user_id, action="price.saved", entity_type="product", entity_id=product_id,
          detail={"how": how, "approved": approved, "packaging_changed": pack_changed, "from": None if base is None else {"pieceMrp": str(base.piece_mrp), "piecesPerCase": base.pieces_per_case,
                  "retailer": None if base.full_case_price is None else str(base.full_case_price)},
                  "to": {"pieceMrp": str(req.piece_mrp), "piecesPerCase": ppc, "retailer": None if req.retailer_case_price is None else str(req.retailer_case_price)}})
    db.commit()
    return {"price_id": price_id, "approved": approved, "how": how}


def decide_product(db: Session, principal: Principal, product_id: UUID, approve: bool, reason: str | None = None) -> None:
    _need_approver(principal)
    p = db.get(Products, product_id)
    if p is None or p.status.value != "PENDING":
        raise conflict("NOT_PENDING", "This product is not waiting for approval")
    db.execute(text("select approve_product(:p, :u, :a, :r)"), {"p": product_id, "u": principal.user_id, "a": approve, "r": reason})
    audit(db, actor_id=principal.user_id, action="product.approved" if approve else "product.rejected", entity_type="product", entity_id=product_id)
    db.commit()


def decide_price(db: Session, principal: Principal, price_id: UUID, approve: bool, reason: str | None = None) -> None:
    _need_approver(principal)
    row = db.execute(text("select product_id, approval_status::text, full_case_price, piece_mrp, pieces_per_case, created_by from product_prices where id = :i"), {"i": price_id}).first()
    if row is None:
        raise not_found("Price")
    if row[1] != "PENDING":
        raise conflict("NOT_PENDING", "This price has already been decided")
    if approve:
        _need_retailer_price(row[2])
    prev = db.execute(text("select full_case_price, piece_mrp, pieces_per_case from product_prices where product_id = :p and approval_status = 'APPROVED' and effective_from <= now() "
                           "and (effective_to is null or effective_to > now()) order by effective_from desc limit 1"), {"p": row[0]}).first()
    db.execute(text("select approve_price(:i, :u, :a, :r)"), {"i": price_id, "u": principal.user_id, "a": approve, "r": reason})
    audit(db, actor_id=principal.user_id, action="price.approved" if approve else "price.rejected", entity_type="product", entity_id=row[0],
          detail={"price_id": str(price_id), "reason": reason, "previous": None if prev is None else {"retailer": str(prev[0]), "pieceMrp": str(prev[1]), "piecesPerCase": prev[2]},
                  "requested": {"retailer": None if row[2] is None else str(row[2]), "pieceMrp": None if row[3] is None else str(row[3]), "piecesPerCase": row[4]}})
    pr = db.execute(text("select name, product_code from products where id = :p"), {"p": row[0]}).first()
    notify(db, [row[5]], title="Price change approved" if approve else "Price change rejected",
           body=(f"The new price for {pr[0]} ({pr[1]}) is now in effect." if approve else f"The new price for {pr[0]} ({pr[1]}) was rejected" + (f": {reason}" if reason else ".") + " The previous price stays in force."),
           kind="PRICE_CHANGE_APPROVED" if approve else "PRICE_CHANGE_REJECTED", ref_type="product", ref_id=row[0], dedupe=f"price:{price_id}:decided")
    db.commit()


def set_retailer_price(db: Session, principal: Principal, price_id: UUID, retailer_case: Decimal) -> UUID:
    """An administrator enters the retailer selling price on a price that is still waiting for approval. Returns the product id."""
    _need_approver(principal)
    row = db.execute(text("select product_id, approval_status::text, piece_mrp, pieces_per_case from product_prices where id = :i"), {"i": price_id}).first()
    if row is None:
        raise not_found("Price")
    if row[1] != "PENDING":
        raise conflict("NOT_PENDING", "Only a price waiting for approval can be edited")
    if row[2] is not None and row[3]:
        _check_prices(row[2], retailer_case, row[3])
    db.execute(text("select set_retailer_price(:i, :u, :c)"), {"i": price_id, "u": principal.user_id, "c": retailer_case})
    audit(db, actor_id=principal.user_id, action="price.retailer_set", entity_type="product", entity_id=row[0])
    db.commit()
    return row[0]


def decide_change_request(db: Session, principal: Principal, cr_id: UUID, approve: bool, note: str | None = None, acknowledge_conflict: bool = False) -> None:
    """Approve applies only the requested fields, after checking them again against the product as it is now. If the approved values moved on since the
    request was made, the administrator must acknowledge that first. Reject changes nothing on the product. Either way the requester is told."""
    _need_approver(principal)
    row = db.execute(text("select product_id, proposed_data, status::text, requested_by from product_change_requests where id = :i for update"), {"i": cr_id}).first()
    if row is None:
        raise not_found("Change request")
    if row[2] != "PENDING":
        raise conflict("NOT_PENDING", "This change has already been decided")
    p = db.scalar(select(Products).where(Products.id == row[0]).with_for_update())
    if p is None:
        raise conflict("PRODUCT_GONE", "This product no longer exists; reject the request")
    data = row[1] or {}
    before: dict = {}
    after: dict = {}
    stale = change_conflicts(db, p, data)
    if approve:
        if stale and not acknowledge_conflict:
            raise conflict("STALE_REQUEST", f"The approved {_names(stale)} changed after this request was made. Compare the current values, then approve again to apply the request anyway.")
        changes = {k: (UUID(v) if k.endswith("_id") and isinstance(v, str) else v) for k, v in data.items() if k in FIELDS}
        if changes.get("brand_id") is not None:
            changes["manufacturer_id"] = _brand_classification(db, changes["brand_id"], new_assignment=changes["brand_id"] != p.brand_id, need_category=False)[1]   # a brand request brings its manufacturer
        if changes.get("category_id") is not None and changes["category_id"] != p.category_id:
            _check_category(db, changes["category_id"])   # a requested category must still exist and be active when it is approved
        before = {k: _jsonable(getattr(p, k)) for k in changes}
        try:
            _apply(db, p, changes, principal.user_id)
            db.flush()
        except IntegrityError as e:
            db.rollback()
            raise _unique_error(e) from None
        after = {k: _jsonable(getattr(p, k)) for k in changes}
        pk = data.get("packaging")
        if pk:
            _check_packaging(pk["pieces_per_case"], pk.get("half_case_pieces"), pk.get("quarter_case_pieces"))
            before["packaging"], after["packaging"] = _packaging_now(db, p.id), pk
            _write_packaging(db, p.id, pk["pieces_per_case"], pk.get("half_case_pieces"), pk.get("quarter_case_pieces"))
            try:
                db.execute(text("set constraints all immediate"))
            except DBAPIError:
                db.rollback()
                raise bad_request("INVALID_PACKAGING", "That packaging combination is not allowed") from None
    db.execute(text("update product_change_requests set status = :s, reviewed_by = :u, reviewed_at = now(), review_note = :n where id = :i"),
               {"s": "APPROVED" if approve else "REJECTED", "u": principal.user_id, "n": note, "i": cr_id})
    asked = [k for k in data if not k.startswith("_")]
    audit(db, actor_id=principal.user_id, action="product.change_approved" if approve else "product.change_rejected", entity_type="product", entity_id=p.id,
          detail={"request_id": str(cr_id), "requested_by": str(row[3]), "fields": asked, "before": before, "after": after, "conflict_acknowledged": bool(stale and acknowledge_conflict), "reason": note})
    notify(db, [row[3]], title="Product change approved" if approve else "Product change rejected",
           body=(f"Your changes to {p.name} ({p.product_code}) ({_names(asked)}) were approved and are now in effect." if approve
                 else f"Your changes to {p.name} ({p.product_code}) ({_names(asked)}) were rejected" + (f": {note}" if note else ".") + " The existing approved information stays active."),
           kind="PRODUCT_CHANGE_APPROVED" if approve else "PRODUCT_CHANGE_REJECTED", ref_type="product", ref_id=p.id, dedupe=f"cr:{cr_id}:decided")
    db.commit()


def set_image(db: Session, principal: Principal, product_id: UUID, file_id: UUID, storage=None) -> dict:
    """The picture is one of the fields office staff may change at once (see STAFF_IMMEDIATE); the previous picture is discarded only after the new one is saved."""
    class _R:  # reuse update_product's logic for a single field
        def model_dump(self, exclude_unset=True):
            return {"image_file_id": file_id}
        status = None
        clear_brand = clear_manufacturer = clear_barcode = False
    asset = db.scalar(select(FileAssets).where(FileAssets.id == file_id))
    if asset is None or asset.bucket_name != "product-images" or asset.upload_status != "UPLOADED":
        raise bad_request("INVALID_IMAGE", "Upload the image first and use the file you uploaded")
    product = db.get(Products, product_id)
    old_id = product.image_file_id if product is not None else None
    outcome = update_product(db, principal, product_id, _R())
    if "image_file_id" in outcome["applied"] and storage is not None and old_id and old_id != file_id:
        from app.services.files import discard_file
        discard_file(db, storage, old_id)
    return outcome