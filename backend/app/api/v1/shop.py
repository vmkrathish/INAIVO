from uuid import UUID

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.core.ratelimit import rate_limit
from app.schemas.shop import DiscountPolicyIn, DiscountPolicyOut, MyShopOut, MyShopUpdate
from app.security.principal import Principal
from app.services import shop as svc

router = APIRouter(prefix="/customers", tags=["customers"])


@router.get("/me", response_model=MyShopOut)
def my_shop(principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    """The signed-in customer's own shop details."""
    return svc.get_my_shop(db, principal)


@router.patch("/me", response_model=MyShopOut, dependencies=[Depends(rate_limit("my-shop", 30))])
def update_my_shop(body: MyShopUpdate, principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    """The signed-in customer corrects their own shop details; the account is the signed-in one and cannot be chosen by the caller."""
    return svc.update_my_shop(db, principal, body)


@router.get("/{user_id}/discount-policy", response_model=DiscountPolicyOut)
def get_policy(user_id: UUID, principal: Principal = Depends(require("user:update:customer")), db: Session = Depends(get_db)):
    return svc.get_policy(db, user_id)


@router.put("/{user_id}/discount-policy", response_model=DiscountPolicyOut)
def set_policy(user_id: UUID, body: DiscountPolicyIn, principal: Principal = Depends(require("user:update:customer")), db: Session = Depends(get_db)):
    """A shop's standing discount (admin / office staff). It is copied onto new invoice drafts; it never overrides a discount set on an invoice."""
    return svc.set_policy(db, principal, user_id, body)
