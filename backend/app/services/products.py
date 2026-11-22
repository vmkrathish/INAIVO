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

UNITS = (("CASE", "Case"), ("HALF_CASE", "Half case"), ("QUARTER_CASE", "Quarter case"), ("PIECE", "Piece"))
FIELDS = ("name", "description", "barcode", "category_id", "brand_id", "manufacturer_id", "image_file_id", "hsn_code")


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


def _check_refs(db: Session, category_id, brand_id, manufacturer_id) -> None:
    for table, value, label in (("categories", category_id, "category"), ("brands", brand_id, "brand"), ("manufacturers", manufacturer_id, "manufacturer")):
        if value is not None and db.execute(text(f"select 1 from {table} where id = :i"), {"i": value}).first() is None:
            raise bad_request("REFERENCE_NOT_FOUND", f"That {label} does not exist")


def _brand_manufacturer(db: Session, brand_id) -> UUID | None:
    """The manufacturer a brand defines (None when the brand has none, or there is no brand)."""
    if brand_id is None:
        return None
    return db.execute(text("select manufacturer_id from brands where id = :b"), {"b": brand_id}).scalar()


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
    _check_refs(db, req.category_id, req.brand_id, req.manufacturer_id)
    # one rule everywhere: a manufacturer chosen by hand is kept; otherwise the brand's manufacturer is used
    manufacturer_id = req.manufacturer_id or _brand_manufacturer(db, req.brand_id)
    if req.approve_now:
        _need_approver(principal)
        _need_retailer_price(req.retailer_case_price)
    p = Products(product_code=req.product_code.strip(), name=req.name.strip(), description=req.description, barcode=req.barcode, category_id=req.category_id,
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
    changes = {k: d[k] for k in ("name", "description", "category_id", "image_file_id") if d.get(k) is not None}
    for k in ("brand_id", "manufacturer_id", "barcode"):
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


def update_product(db: Session, principal: Principal, product_id: UUID, req) -> bool:
    """Returns True when the change was applied now, False when it was submitted for approval (office staff changing an approved product)."""
    p = db.get(Products, product_id)
    if p is None:
        raise not_found("Product")
    changes = _collect_changes(req)
    new_brand = changes.get("brand_id")
    if new_brand is not None and new_brand != p.brand_id and "manufacturer_id" not in changes:
        # choosing another brand moves the manufacturer with it, unless the current manufacturer was picked by hand (it differs from the old brand's)
        if p.manufacturer_id is None or p.manufacturer_id == _brand_manufacturer(db, p.brand_id):
            inherited = _brand_manufacturer(db, new_brand)
            if inherited is not None:
                changes["manufacturer_id"] = inherited
    _check_refs(db, changes.get("category_id"), changes.get("brand_id"), changes.get("manufacturer_id"))
    new_status = req.status
    admin = principal.has("product:approve")
    if new_status and not admin:
        raise forbidden("Only an administrator can activate or deactivate a product")
    try:
        if admin:
            if new_status and new_status != p.status.value:
                if p.status.value not in ("APPROVED", "INACTIVE"):
                    raise conflict("NOT_ACTIVATABLE", "Only an approved product can be activated or deactivated")
                p.status = new_status
            _apply(db, p, changes, principal.user_id)
            applied = True
        elif p.status.value in ("PENDING", "REJECTED"):
            was_rejected = p.status.value == "REJECTED"
            _apply(db, p, changes, principal.user_id)
            db.flush()
            if was_rejected:
                db.execute(text("select resubmit_product(:p)"), {"p": p.id})  # editing a rejected product resubmits it (status itself is guarded)
                db.refresh(p)
            applied = True
        else:
            if not changes:
                raise bad_request("NOTHING_TO_CHANGE", "No changes were sent")
            payload = {k: (str(v) if isinstance(v, UUID) else v) for k, v in changes.items()}
            db.execute(text("insert into product_change_requests (product_id, request_type, proposed_data, requested_by) values (:p, 'PRODUCT_UPDATE', cast(:d as jsonb), :u)"),
                       {"p": p.id, "d": json.dumps(payload), "u": principal.user_id})
            applied = False
        db.flush()
    except IntegrityError as e:
        db.rollback()
        raise _unique_error(e) from None
    audit(db, actor_id=principal.user_id, action="product.updated" if applied else "product.change_requested", entity_type="product", entity_id=p.id, detail={"fields": sorted(changes)})
    db.commit()
    return applied


def set_packaging(db: Session, principal: Principal, product_id: UUID, req) -> None:
    _need_approver(principal)  # how a product is ordered affects stock and bills: administrator only
    if db.get(Products, product_id) is None:
        raise not_found("Product")
    _check_packaging(req.pieces_per_case, req.half_case_pieces, req.quarter_case_pieces)
    _write_packaging(db, product_id, req.pieces_per_case, req.half_case_pieces, req.quarter_case_pieces)
    try:
        db.execute(text("set constraints all immediate"))
    except DBAPIError:
        db.rollback()
        raise bad_request("INVALID_PACKAGING", "That packaging combination is not allowed") from None
    audit(db, actor_id=principal.user_id, action="product.packaging_changed", entity_type="product", entity_id=product_id)
    db.commit()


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
    row = db.execute(text("select product_id, approval_status::text, full_case_price from product_prices where id = :i"), {"i": price_id}).first()
    if row is None:
        raise not_found("Price")
    if row[1] != "PENDING":
        raise conflict("NOT_PENDING", "This price has already been decided")
    if approve:
        _need_retailer_price(row[2])
    db.execute(text("select approve_price(:i, :u, :a, :r)"), {"i": price_id, "u": principal.user_id, "a": approve, "r": reason})
    audit(db, actor_id=principal.user_id, action="price.approved" if approve else "price.rejected", entity_type="product", entity_id=row[0])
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


def decide_change_request(db: Session, principal: Principal, cr_id: UUID, approve: bool, note: str | None = None) -> None:
    _need_approver(principal)
    row = db.execute(text("select product_id, proposed_data, status::text from product_change_requests where id = :i for update"), {"i": cr_id}).first()
    if row is None:
        raise not_found("Change request")
    if row[2] != "PENDING":
        raise conflict("NOT_PENDING", "This change has already been decided")
    if approve:
        p = db.get(Products, row[0])
        changes = {k: (UUID(v) if k.endswith("_id") and isinstance(v, str) else v) for k, v in (row[1] or {}).items() if k in FIELDS}
        try:
            _apply(db, p, changes, principal.user_id)
            db.flush()
        except IntegrityError as e:
            db.rollback()
            raise _unique_error(e) from None
    db.execute(text("update product_change_requests set status = :s, reviewed_by = :u, reviewed_at = now(), review_note = :n where id = :i"),
               {"s": "APPROVED" if approve else "REJECTED", "u": principal.user_id, "n": note, "i": cr_id})
    audit(db, actor_id=principal.user_id, action="product.change_approved" if approve else "product.change_rejected", entity_type="product", entity_id=row[0])
    db.commit()


def set_image(db: Session, principal: Principal, product_id: UUID, file_id: UUID, storage=None) -> bool:
    """Same approval rule as any other edit: an administrator applies it now; office staff on an approved product submit it for approval."""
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
    applied = update_product(db, principal, product_id, _R())
    if applied and storage is not None and old_id and old_id != file_id:   # the previous picture goes only after the new one is saved
        from app.services.files import discard_file
        discard_file(db, storage, old_id)
    return applied
