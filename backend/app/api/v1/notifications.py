from uuid import UUID

from fastapi import APIRouter, Depends, Response
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.catalogue import NotificationsOut
from app.security.principal import Principal
from app.services import notifications as svc

router = APIRouter(prefix="/notifications", tags=["notifications"])


@router.get("", response_model=NotificationsOut)
def my_notifications(principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    """The caller's own notifications, unread first. Anyone signed in may read their own; nobody can read another person's."""
    return svc.list_for(db, principal)


@router.post("/read-all", status_code=204)
def read_all(principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    svc.mark_read(db, principal)
    return Response(status_code=204)


@router.post("/{notification_id}/read", status_code=204)
def read_one(notification_id: UUID, principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    svc.mark_read(db, principal, notification_id)
    return Response(status_code=204)


@router.delete("/{notification_id}", status_code=204)
def delete_one(notification_id: UUID, principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    """Only the caller's own; anyone else's id is left alone."""
    svc.delete(db, principal, notification_id)
    return Response(status_code=204)
