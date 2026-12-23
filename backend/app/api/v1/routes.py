from uuid import UUID

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.routes import AssignSalesmanIn, RouteCustomerOut, RouteDetailOut, RouteIn, RouteOut, RoutePatch, StopsIn
from app.security.principal import Principal
from app.services import routes as svc

router = APIRouter(prefix="/routes", tags=["routes"])
_MANAGE = require("route:manage")


@router.get("", response_model=list[RouteOut])
def list_routes(principal: Principal = Depends(require("route:read")), db: Session = Depends(get_db)):
    return svc.list_routes(db, principal)


@router.post("", response_model=RouteDetailOut, status_code=201)
def create_route(body: RouteIn, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return svc.create_route(db, principal, body)


@router.get("/{route_id}", response_model=RouteDetailOut)
def get_route(route_id: UUID, principal: Principal = Depends(require("route:read")), db: Session = Depends(get_db)):
    return svc.get_route(db, principal, route_id)


@router.patch("/{route_id}", response_model=RouteDetailOut)
def update_route(route_id: UUID, body: RoutePatch, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return svc.update_route(db, principal, route_id, body)


@router.put("/{route_id}/stops", response_model=RouteDetailOut)
def set_stops(route_id: UUID, body: StopsIn, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return svc.set_stops(db, principal, route_id, body)


@router.put("/{route_id}/salesman", response_model=RouteDetailOut)
def assign_salesman(route_id: UUID, body: AssignSalesmanIn, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return svc.assign_salesman(db, principal, route_id, body.salesman_id)


@router.delete("/{route_id}/salesman/{salesman_id}", response_model=RouteDetailOut)
def remove_salesman(route_id: UUID, salesman_id: UUID, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return svc.assign_salesman(db, principal, route_id, salesman_id, remove=True)


@router.get("/{route_id}/customers", response_model=list[RouteCustomerOut])
def route_customers(route_id: UUID, principal: Principal = Depends(require("route:read")), db: Session = Depends(get_db)):
    return svc.route_customers(db, principal, route_id)
