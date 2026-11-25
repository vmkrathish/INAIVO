from uuid import UUID

from fastapi import APIRouter, Depends, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.catalogue import (ApproveChangeBody, OrderUnitOut, PackagingUpdate, PriceHistoryOut, PriceProposal, PricingSave, ProductCreate, ProductOut, ProductUpdate, RejectOptional, RejectRequest, RetailerPriceIn, SetImageRequest)
from app.security.principal import Principal
from app.services import catalogue as read
from app.services import products as write
from app.storage.supabase import SupabaseStorage, get_storage

router = APIRouter(tags=["catalogue"])


@router.get("/products", response_model=list[ProductOut], response_model_exclude_unset=True)
def list_products(status: str | None = Query(default=None, pattern="^(ALL|PENDING|APPROVED|REJECTED|INACTIVE)$"), search: str | None = Query(default=None, max_length=100),
                  category_id: UUID | None = Query(default=None, alias="categoryId"), brand_id: UUID | None = Query(default=None, alias="brandId"),
                  limit: int = Query(default=200, ge=1, le=500), offset: int = Query(default=0, ge=0),
                  principal: Principal = Depends(require("catalogue:read")), db: Session = Depends(get_db)):
    return read.list_products(db, principal, status=status, search=search, category_id=category_id, brand_id=brand_id, limit=limit, offset=offset)


@router.post("/products", response_model=ProductOut, response_model_exclude_unset=True, status_code=201)
def create_product(body: ProductCreate, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    return read.get_product(db, principal, write.create_product(db, principal, body))


@router.get("/products/{product_id}", response_model=ProductOut, response_model_exclude_unset=True)
def get_product(product_id: UUID, principal: Principal = Depends(require("catalogue:read")), db: Session = Depends(get_db)):
    return read.get_product(db, principal, product_id)


@router.patch("/products/{product_id}", response_model=ProductOut, response_model_exclude_unset=True)
def update_product(product_id: UUID, body: ProductUpdate, response: Response, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    outcome = write.update_product(db, principal, product_id, body)
    if outcome["pending"]:
        response.status_code = 202  # accepted: part (or all) of this edit is waiting for an administrator; the rest, if any, is already saved
    return {**read.get_product(db, principal, product_id), "update_outcome": outcome}


@router.put("/products/{product_id}/packaging", response_model=ProductOut, response_model_exclude_unset=True)
def set_packaging(product_id: UUID, body: PackagingUpdate, response: Response, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    outcome = write.set_packaging(db, principal, product_id, body)
    if outcome["pending"]:
        response.status_code = 202
    return {**read.get_product(db, principal, product_id), "update_outcome": outcome}


@router.put("/products/{product_id}/image", response_model=ProductOut, response_model_exclude_unset=True)
def set_image(product_id: UUID, body: SetImageRequest, response: Response, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db),
              storage: SupabaseStorage = Depends(get_storage)):
    outcome = write.set_image(db, principal, product_id, body.file_id, storage)
    if outcome["pending"]:
        response.status_code = 202
    return {**read.get_product(db, principal, product_id), "update_outcome": outcome}


@router.get("/products/{product_id}/order-units", response_model=list[OrderUnitOut])
def order_units(product_id: UUID, principal: Principal = Depends(require("catalogue:read")), db: Session = Depends(get_db)):
    return read.order_units(db, product_id)


@router.get("/products/{product_id}/prices", response_model=list[PriceHistoryOut])
def price_history(product_id: UUID, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    return read.price_history(db, product_id, principal)


@router.post("/products/{product_id}/prices", response_model=list[PriceHistoryOut], status_code=201)
def propose_price(product_id: UUID, body: PriceProposal, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    write.propose_price(db, principal, product_id, body)
    return read.price_history(db, product_id, principal)


@router.put("/products/{product_id}/pricing", response_model=ProductOut, response_model_exclude_unset=True)
def save_pricing(product_id: UUID, body: PricingSave, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    """Administrator only: edit pieces per case, piece MRP and retailer price together. History is preserved; a pending price is edited in place."""
    write.save_pricing(db, principal, product_id, body)
    return read.get_product(db, principal, product_id)


@router.post("/products/{product_id}/approve", response_model=ProductOut, response_model_exclude_unset=True)
def approve_product(product_id: UUID, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    write.decide_product(db, principal, product_id, True)
    return read.get_product(db, principal, product_id)


@router.post("/products/{product_id}/reject", response_model=ProductOut, response_model_exclude_unset=True)
def reject_product(product_id: UUID, body: RejectRequest, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    write.decide_product(db, principal, product_id, False, body.reason)
    return read.get_product(db, principal, product_id)


@router.put("/prices/{price_id}/retailer-price", response_model=list[PriceHistoryOut])
def set_retailer_price(price_id: UUID, body: RetailerPriceIn, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    """Administrator only: enter the retailer selling price on a price that is waiting for approval (an imported price starts without one)."""
    return read.price_history(db, write.set_retailer_price(db, principal, price_id, body.retailer_case_price), principal)


@router.post("/prices/{price_id}/approve", status_code=204)
def approve_price(price_id: UUID, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    write.decide_price(db, principal, price_id, True)
    return Response(status_code=204)


@router.post("/prices/{price_id}/reject", status_code=204)
def reject_price(price_id: UUID, body: RejectOptional | None = None, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    write.decide_price(db, principal, price_id, False, (body.reason or None) if body else None)
    return Response(status_code=204)


@router.post("/change-requests/{cr_id}/approve", status_code=204)
def approve_change(cr_id: UUID, body: ApproveChangeBody | None = None, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    write.decide_change_request(db, principal, cr_id, True, acknowledge_conflict=bool(body and body.acknowledge_conflict))
    return Response(status_code=204)


@router.post("/change-requests/{cr_id}/reject", status_code=204)
def reject_change(cr_id: UUID, body: RejectOptional | None = None, principal: Principal = Depends(require("product:approve")), db: Session = Depends(get_db)):
    write.decide_change_request(db, principal, cr_id, False, (body.reason or None) if body else None)
    return Response(status_code=204)
