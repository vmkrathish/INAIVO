"""Machine-to-machine endpoints. Not for people and not called by the web or mobile apps.

POST /internal/reminders/run is what the schedule calls (see .github/workflows/reminders.yml). It is protected by a shared secret sent in the
X-Scheduler-Token header, compared in constant time. With no SCHEDULER_SECRET configured the endpoint does not exist (404), so nothing is exposed by default.
The work is idempotent: repeating, retrying or running two calls at once cannot create a duplicate reminder or notification.
"""
import hashlib
import hmac

from fastapi import APIRouter, Depends, Header, Request
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.db import get_db
from app.core.errors import AppError, not_found
from app.core.ratelimit import client_ip, limiter
from app.schemas.common import to_camel_dict
from app.services import deliveries as svc

router = APIRouter(prefix="/internal", tags=["internal"], include_in_schema=False)


def _digest(v: str) -> bytes:
    return hashlib.sha256(v.encode("utf-8")).digest()


def scheduler_only(request: Request, x_scheduler_token: str | None = Header(default=None, max_length=200)) -> None:
    secret = get_settings().scheduler_secret
    if secret is None:
        raise not_found("Endpoint")
    limiter.check(f"scheduler:{client_ip(request)}", 30, 60)      # slows guessing; a real schedule calls once every 30 minutes
    if not x_scheduler_token or not hmac.compare_digest(_digest(x_scheduler_token), _digest(secret.get_secret_value())):
        raise AppError(401, "UNAUTHORIZED", "Invalid scheduler credentials")


@router.post("/reminders/run", dependencies=[Depends(scheduler_only)])
def scheduled_reminders(db: Session = Depends(get_db)):
    return to_camel_dict(svc.run_scheduled(db))
