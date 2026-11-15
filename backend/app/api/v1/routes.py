from uuid import UUID

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.routes import RouteCustomerOut, RouteOut
from app.security.principal import Principal
from app.services import routes as svc

router = APIRouter(prefix="/routes", tags=["routes"])


@router.get("", response_model=list[RouteOut])
def list_routes(principal: Principal = Depends(require("route:read")), db: Session = Depends(get_db)):
    return svc.list_routes(db, principal)


@router.get("/{route_id}/customers", response_model=list[RouteCustomerOut])
def route_customers(route_id: UUID, principal: Principal = Depends(require("route:read")), db: Session = Depends(get_db)):
    return svc.route_customers(db, principal, route_id)
