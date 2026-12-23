from fastapi import APIRouter, Depends
from sqlalchemy import text
from sqlalchemy.orm import Session

from app.api.deps import get_principal
from app.core.db import get_db
from app.schemas.common import CamelModel
from app.security.principal import Principal

router = APIRouter(prefix="/capabilities", tags=["capabilities"])


class CapabilitiesOut(CamelModel):
    """Which optional database features this server can use. Clients hide what is false instead of sending fields the server cannot store."""
    route_scope: bool      # salesmen can be assigned ALL routes (migration 0008)
    shop_location: bool    # customers can carry a map location (migration 0008)
    agency_address_detail: bool  # the agency profile can store village/locality and district (migration 0011)
    customer_request_details: bool   # customer requests can carry alternate phone / district / state, be edited while pending and returned for correction (proposed migration 0059)
    delivery_collection: bool    # deliveries exist and 'Delivered Successfully' can record money in one step (migrations 0042-0056): false until the database has them


_SQL = """
select
  (exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'salesman_route_assignments' and column_name = 'assignment_mode')
     and to_regprocedure('public.app_salesman_has_route(uuid)') is not null) as route_scope,
  (select count(*) = 2 from information_schema.columns where table_schema = 'public' and table_name = 'customers' and column_name in ('latitude', 'longitude')) as shop_location,
  (select count(*) = 2 from information_schema.columns where table_schema = 'public' and table_name = 'agency_profile' and column_name in ('locality', 'district')) as agency_address_detail,
  (select count(*) = 5 from information_schema.columns where table_schema = 'public' and table_name = 'customer_requests' and column_name in ('alt_phone', 'state', 'district', 'updated_at', 'updated_by')) as customer_request_details,
  (to_regclass('public.deliveries') is not null and to_regprocedure('public.delivery_complete_with_collection(uuid,text,numeric,text,text)') is not null) as delivery_collection
"""


@router.get("", response_model=CapabilitiesOut)
def capabilities(principal: Principal = Depends(get_principal), db: Session = Depends(get_db)):
    row = db.execute(text(_SQL)).mappings().one()
    return {"route_scope": bool(row["route_scope"]), "shop_location": bool(row["shop_location"]), "agency_address_detail": bool(row["agency_address_detail"]), "customer_request_details": bool(row["customer_request_details"]), "delivery_collection": bool(row["delivery_collection"])}
