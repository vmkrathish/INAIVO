from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.queries import QueryCreate, QueryReply
from app.security.principal import Principal
from app.services import queries as svc

router = APIRouter(prefix="/queries", tags=["queries"])


@router.get("")
def list_queries(state: Literal["NEW", "ANSWERED", "CLOSED"] | None = None, principal: Principal = Depends(require("query:read")), db: Session = Depends(get_db)):
    return svc.list_queries(db, state)


@router.get("/{query_id}")
def get_query(query_id: UUID, principal: Principal = Depends(require("query:read")), db: Session = Depends(get_db)):
    return svc.get_query(db, query_id)


@router.post("", status_code=201)
def create(body: QueryCreate, principal: Principal = Depends(require("query:raise")), db: Session = Depends(get_db)):
    return svc.create(db, principal, body)


@router.post("/{query_id}/messages", status_code=201)
def reply(query_id: UUID, body: QueryReply, principal: Principal = Depends(require("query:read")), db: Session = Depends(get_db)):
    return svc.reply(db, principal, query_id, body)


@router.post("/{query_id}/close")
def close(query_id: UUID, principal: Principal = Depends(require("query:manage")), db: Session = Depends(get_db)):
    return svc.close(db, principal, query_id)
