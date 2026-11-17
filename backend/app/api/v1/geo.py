from fastapi import APIRouter, Depends, Query

from app.api.deps import require
from app.security.principal import Principal
from app.services import geo as svc

router = APIRouter(prefix="/geo", tags=["geo"])


@router.get("/reverse")
def reverse_geocode(lat: float = Query(..., ge=-90, le=90), lng: float = Query(..., ge=-180, le=180), principal: Principal = Depends(require())):
    """The address OpenStreetMap holds for a map position. Only returned parts are filled; nothing is invented. Cached and rate-limited server-side."""
    return svc.reverse(lat, lng)


@router.get("/search")
def search_address(q: str = Query(..., min_length=3, max_length=200), principal: Principal = Depends(require())):
    return {"results": svc.search(q)}
