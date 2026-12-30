from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Query
from pydantic import Field
from sqlalchemy.orm import Session

from app.api.deps import require, get_principal
from app.core.db import get_db
from app.schemas.common import CamelModel, to_camel_dict
from app.schemas.inventory import AdjustmentCreate, Decision, InwardCreate, LoadCreate, SupplierCreate, VehicleAssign, VehicleSalesmen, VehicleCreate, VehicleUpdate
from app.security.principal import Principal
from app.services import inventory as svc
from app.services import reports

router = APIRouter(prefix="/inventory", tags=["inventory"])

_READ = require("inventory:read")
_WRITE = require("inventory:write")
_APPROVE = require("inventory:approve")
_VEHICLES = require("vehicle:manage")
_STATUS = "^(IN_STOCK|LOW|OUT_OF_STOCK)$"


def out(value):
    """Camel-cased JSON for payloads assembled as dicts. Money stays a string."""
    return to_camel_dict(value)


# ---- stock -------------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/locations")
def locations(_: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.locations(db))


@router.get("/stock")
def godown_stock(search: str | None = Query(default=None, max_length=100), status: str | None = Query(default=None, pattern=_STATUS),
                 location_id: UUID | None = Query(default=None, alias="locationId"), category_id: UUID | None = Query(default=None, alias="categoryId"),
                 limit: int = Query(default=200, ge=1, le=500), offset: int = Query(default=0, ge=0), _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.stock_rows(db, location_id=location_id, search=search, status=status, category_id=category_id, limit=limit, offset=offset))


@router.get("/stock/{product_id}")
def product_stock(product_id: UUID, _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    """One product everywhere: godown rows and every vehicle that holds it."""
    godown = svc.stock_rows(db, location_type="GODOWN", product_id=product_id)["items"]
    vehicles = svc.stock_rows(db, location_type="VEHICLE", product_id=product_id, held_only=True)["items"]
    return out({"godown": godown, "vehicles": vehicles})


class LowStockIn(CamelModel):
    """Either `pieces`, or `cases` + `loose` (converted by the server with the product's own case size). All empty = clear the threshold."""
    pieces: int | None = Field(default=None, ge=0, le=10_000_000)
    cases: int | None = Field(default=None, ge=0, le=1_000_000)
    loose: int | None = Field(default=None, ge=0, le=10_000_000)


@router.put("/products/{product_id}/low-stock", status_code=204)
def low_stock(product_id: UUID, body: LowStockIn, principal: Principal = Depends(_WRITE), db: Session = Depends(get_db)):
    svc.set_low_stock(db, principal, product_id, body.pieces, body.cases, body.loose)


# ---- inward ------------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/suppliers")
def suppliers(_: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_suppliers(db))


@router.post("/suppliers", status_code=201)
def add_supplier(body: SupplierCreate, principal: Principal = Depends(_WRITE), db: Session = Depends(get_db)):
    return out(svc.create_supplier(db, principal, body.name, body.phone, body.gstin))


@router.get("/inwards")
def list_inwards(status: str | None = Query(default=None, pattern="^(PENDING|APPROVED|REJECTED)$"), search: str | None = Query(default=None, max_length=80),
                 limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0), _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_inwards(db, status=status, search=search, limit=limit, offset=offset))


@router.post("/inwards", status_code=201)
def create_inward(body: InwardCreate, principal: Principal = Depends(_WRITE), db: Session = Depends(get_db)):
    return out(svc.create_inward(db, principal, body))


@router.get("/inwards/{inward_id}")
def get_inward(inward_id: UUID, _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.get_inward(db, inward_id))


@router.post("/inwards/{inward_id}/decision")
def decide_inward(inward_id: UUID, body: Decision, principal: Principal = Depends(_APPROVE), db: Session = Depends(get_db)):
    return out(svc.decide_inward(db, principal, inward_id, body.approve, body.note))


# ---- vehicles and loading ----------------------------------------------------------------------------------------------------------------------------------
@router.get("/vehicles")
def list_vehicles(_: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_vehicles(db))


@router.post("/vehicles", status_code=201)
def create_vehicle(body: VehicleCreate, principal: Principal = Depends(_VEHICLES), db: Session = Depends(get_db)):
    return out(svc.create_vehicle(db, principal, body))


@router.patch("/vehicles/{vehicle_id}")
def update_vehicle(vehicle_id: UUID, body: VehicleUpdate, principal: Principal = Depends(_VEHICLES), db: Session = Depends(get_db)):
    return out(svc.update_vehicle(db, principal, vehicle_id, body))


@router.put("/vehicles/{vehicle_id}/salesman")
def assign_vehicle(vehicle_id: UUID, body: VehicleAssign, principal: Principal = Depends(_VEHICLES), db: Session = Depends(get_db)):
    return out(svc.assign_vehicle(db, principal, vehicle_id, body.salesman_id))


@router.delete("/vehicles/{vehicle_id}/salesman")
def unassign_vehicle(vehicle_id: UUID, principal: Principal = Depends(_VEHICLES), db: Session = Depends(get_db)):
    return out(svc.unassign_vehicle(db, principal, vehicle_id))


@router.put("/vehicles/{vehicle_id}/salesmen")
def set_vehicle_salesmen(vehicle_id: UUID, body: VehicleSalesmen, principal: Principal = Depends(_VEHICLES), db: Session = Depends(get_db)):
    return out(svc.set_salesmen(db, principal, vehicle_id, body.salesman_ids))


@router.delete("/vehicles/{vehicle_id}/salesmen/{salesman_id}")
def remove_vehicle_salesman(vehicle_id: UUID, salesman_id: UUID, principal: Principal = Depends(_VEHICLES), db: Session = Depends(get_db)):
    return out(svc.remove_salesman(db, principal, vehicle_id, salesman_id))


@router.get("/my-vehicles")
def my_vehicles(principal: Principal = Depends(require("stock:mine")), db: Session = Depends(get_db)):
    return out(svc.my_vehicles(db, principal))


@router.get("/vehicles/{vehicle_id}/history")
def vehicle_history(vehicle_id: UUID, date_from: date | None = Query(default=None, alias="from"), date_to: date | None = Query(default=None, alias="to"),
                    _: Principal = Depends(get_principal), db: Session = Depends(get_db)):
    """Who may read is decided inside the database function: staff, or a salesman assigned to this vehicle now."""
    return svc.vehicle_history(db, vehicle_id, date_from, date_to)


@router.get("/vehicles/{vehicle_id}/stock")
def vehicle_stock(vehicle_id: UUID, search: str | None = Query(default=None, max_length=100), status: str | None = Query(default=None, pattern=_STATUS),
                  _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.vehicle_stock(db, vehicle_id, search=search, status=status, limit=500))


@router.get("/loads")
def list_loads(status: str | None = Query(default=None, pattern="^(PENDING|APPROVED|REJECTED)$"), vehicle_id: UUID | None = Query(default=None, alias="vehicleId"),
               limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0), _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_loads(db, status=status, vehicle_id=vehicle_id, limit=limit, offset=offset))


@router.post("/loads", status_code=201)
def create_load(body: LoadCreate, principal: Principal = Depends(_WRITE), db: Session = Depends(get_db)):
    return out(svc.create_load(db, principal, body))


@router.get("/loads/{load_id}")
def get_load(load_id: UUID, _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.get_load(db, load_id))


@router.post("/loads/{load_id}/decision")
def decide_load(load_id: UUID, body: Decision, principal: Principal = Depends(_APPROVE), db: Session = Depends(get_db)):
    return out(svc.decide_load(db, principal, load_id, body.approve, body.note))


# ---- adjustments, damage and shortage ----------------------------------------------------------------------------------------------------------------------
@router.get("/adjustments")
def list_adjustments(status: str | None = Query(default=None, pattern="^(PENDING|APPROVED|REJECTED)$"), limit: int = Query(default=50, ge=1, le=200),
                     offset: int = Query(default=0, ge=0), _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_adjustments(db, status=status, limit=limit, offset=offset))


@router.post("/adjustments", status_code=201)
def create_adjustment(body: AdjustmentCreate, principal: Principal = Depends(_WRITE), db: Session = Depends(get_db)):
    return out(svc.create_adjustment(db, principal, body))


@router.post("/adjustments/{adj_id}/decision")
def decide_adjustment(adj_id: UUID, body: Decision, principal: Principal = Depends(_APPROVE), db: Session = Depends(get_db)):
    return out(svc.decide_adjustment(db, principal, adj_id, body.approve, body.note))


# ---- ledger and reports ------------------------------------------------------------------------------------------------------------------------------------
@router.get("/movements")
def movements(product_id: UUID | None = Query(default=None, alias="productId"), location_id: UUID | None = Query(default=None, alias="locationId"),
              movement_type: str | None = Query(default=None, alias="type", pattern="^[A-Z_]{1,40}$"), date_from: date | None = Query(default=None, alias="from"),
              date_to: date | None = Query(default=None, alias="to"), limit: int = Query(default=100, ge=1, le=500), offset: int = Query(default=0, ge=0),
              _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.movements(db, product_id=product_id, location_id=location_id, movement_type=movement_type, date_from=date_from, date_to=date_to, limit=limit, offset=offset))


@router.get("/reconciliation")
def reconciliation(_: Principal = Depends(_APPROVE), db: Session = Depends(get_db)):
    return out(svc.reconcile(db))


@router.get("/reports/products")
def report_products(date_from: date | None = Query(default=None, alias="from"), date_to: date | None = Query(default=None, alias="to"),
                    _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.report_products(db, date_from, date_to))


@router.get("/reports/salesmen")
def report_salesmen(date_from: date | None = Query(default=None, alias="from"), date_to: date | None = Query(default=None, alias="to"),
                    _: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.report_salesmen(db, date_from, date_to))


# ---- salesman and customer ---------------------------------------------------------------------------------------------------------------------------------
@router.get("/my-stock")
def my_stock(vehicle_id: UUID | None = Query(default=None, alias="vehicleId"), search: str | None = Query(default=None, max_length=100), status: str | None = Query(default=None, pattern=_STATUS),
             principal: Principal = Depends(require("stock:mine")), db: Session = Depends(get_db)):
    return out(svc.my_stock(db, principal, search=search, status=status, vehicle_id=vehicle_id))


@router.get("/my-stock/movements")
def my_movements(product_id: UUID | None = Query(default=None, alias="productId"), vehicle_id: UUID | None = Query(default=None, alias="vehicleId"), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                 principal: Principal = Depends(require("stock:mine")), db: Session = Depends(get_db)):
    return out(svc.my_movements(db, principal, product_id=product_id, limit=limit, offset=offset, vehicle_id=vehicle_id))


@router.get("/availability")
def availability(product_ids: list[UUID] | None = Query(default=None, alias="productIds", max_length=500), _: Principal = Depends(require("catalogue:read")),
                 db: Session = Depends(get_db)):
    """Available / Out of stock per product. No quantity, cost or location is ever returned here."""
    return out(svc.availability(db, product_ids))


@router.get("/reports/sales")
def sales_report(date_from: date = Query(alias="from"), date_to: date = Query(alias="to"), principal: Principal = Depends(require("payment:verify")), db: Session = Depends(get_db)):
    """Office and administrator only: it carries sales values."""
    return out(reports.sales_report(db, date_from, date_to))
