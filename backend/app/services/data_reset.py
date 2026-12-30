"""Administrator's "start again" action: business records are cleared by the database function data_reset (V5); this checks who is asking."""
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import AppError, bad_request, forbidden
from app.models import Users
from app.security.passwords import verify_password
from app.security.principal import Principal

_MAX_WRONG = 5        # wrong passwords per administrator in 15 minutes

_COUNTS = (("orders", "orders"), ("invoices", "invoices"), ("payments", "payments"), ("deliveries", "deliveries"), ("dispatches", "route_dispatches"),
           ("vehicleLoads", "vehicle_loads"), ("vehicleClosings", "vehicle_closings"), ("stockInwards", "stock_inwards"),
           ("notifications", "notifications"), ("stockHistory", "stock_movements"))


def _admin(principal: Principal) -> None:
    if principal.role != "ADMIN":
        raise forbidden("Only an administrator can reset the records")


def overview(db: Session, principal: Principal) -> dict:
    _admin(principal)
    ready = db.execute(text("select to_regprocedure('public.data_reset(text,boolean)') is not null")).scalar()
    counts = {k: db.execute(text(f"select count(*) from {t}")).scalar() for k, t in _COUNTS}
    for key, where in (("godownPieces", "l.vehicle_id is null"), ("vehiclePieces", "l.vehicle_id is not null")):
        counts[key] = int(db.execute(text(f"select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where {where}")).scalar())
    history = []
    if ready:
        history = [{"at": r.created_at, "by": r.actor_name, "reason": r.reason, "godownStock": r.godown_stock, "parts": r.parts}
                   for r in db.execute(text("select created_at, actor_name, reason, godown_stock, removed->'parts' as parts from data_reset_log order by created_at desc limit 20"))]
    partial = db.execute(text("select to_regprocedure('public.data_reset_parts(text,text[])') is not null")).scalar()
    return {"ready": bool(ready), "partial": bool(partial), "counts": counts, "history": history}


def reset(db: Session, principal: Principal, password: str, reason: str, zero_godown: bool, parts: list[str] | None = None) -> dict:
    _admin(principal)
    if len(reason.strip()) < 10:
        raise bad_request("REASON_REQUIRED", "Write the reason in at least 10 characters")
    wrong = db.execute(text("select count(*) from audit_logs where actor_user_id = :u and action = 'system.data_reset_refused' and created_at > now() - interval '15 minutes'"),
                       {"u": principal.user_id}).scalar()
    if wrong >= _MAX_WRONG:
        raise AppError(429, "TOO_MANY_ATTEMPTS", "Too many wrong passwords. Wait 15 minutes and try again.")
    user = db.get(Users, principal.user_id)
    if user is None or not verify_password(user.password_hash, password):
        audit(db, actor_id=principal.user_id, action="system.data_reset_refused", entity_type="system", entity_id=None, detail={"why": "wrong password"})
        db.commit()
        raise bad_request("WRONG_PASSWORD", "That password is not correct. Nothing was removed.")
    try:
        if parts is None:   # an app from before the choices existed: everything
            removed = db.execute(text("select data_reset(:r, :z)"), {"r": reason.strip(), "z": zero_godown}).scalar_one()
        else:
            removed = db.execute(text("select data_reset_parts(:r, cast(:p as text[]))"), {"r": reason.strip(), "p": parts}).scalar_one()
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise AppError(409, "RESET_FAILED", "The records could not be reset. Nothing was removed.") from e
    return {"removed": removed}
