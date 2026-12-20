import re
from uuid import UUID

from sqlalchemy import func, select, text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.models import Customers, Users, WalletAccounts
from app.security.passwords import DEFAULT_TEMPORARY_PASSWORD, hash_password
from app.security.permissions import Role
from app.security.principal import Principal

_LIST_SQL = """
select u.id, u.full_name, u.phone, u.email, u.role::text as role, u.status::text as status, u.last_login_at, u.created_at, u.must_change_password, u.password_changed_at, u.avatar_file_id,
       c.shop_name, coalesce(cr.route_name, case when u.role::text = 'SALESMAN' then 'All routes' end) as route_name
from users u
left join customers c on c.user_id = u.id
left join routes cr on cr.id = c.route_id
"""
_FILTER = """
where (cast(:role as text) is null or u.role::text = :role) and (cast(:status as text) is null or u.status::text = :status)
  and (cast(:q as text) is null or u.full_name ilike :q or u.phone ilike :q or coalesce(u.email, '') ilike :q or coalesce(c.shop_name, '') ilike :q)
"""


def _like(search: str | None) -> str | None:
    if not search or not search.strip():
        return None
    return "%" + re.sub(r"([\\%_])", r"\\\1", search.strip()) + "%"


def _require(principal: Principal, perm: str) -> None:
    if not principal.has(perm):
        raise forbidden("You cannot do this to this kind of account")


def _exists(db: Session, table: str, id_: UUID) -> bool:
    return db.execute(text(f"select 1 from {table} where id = :i"), {"i": id_}).first() is not None


def _set_route(db: Session, kind: str, subject: UUID, route_id: UUID | None) -> None:
    """Customers and salesmen keep a dated assignment history; there is one current route at a time, and the old row is closed, never overwritten."""
    table, col = ("customer_route_assignments", "customer_id") if kind == "customer" else ("salesman_route_assignments", "salesman_id")
    if route_id is not None and not _exists(db, "routes", route_id):
        raise bad_request("ROUTE_NOT_FOUND", "That route does not exist")
    current = db.execute(text(f"select id, route_id, effective_from from {table} where {col} = :s and (effective_to is null or effective_to >= current_date)"), {"s": subject}).all()
    if route_id is not None and any(r.route_id == route_id for r in current):
        return
    for r in current:  # assigned today and replaced today: nothing worth keeping; otherwise close the old row the day before
        db.execute(text(f"delete from {table} where id = :i and effective_from >= current_date"), {"i": r.id})
        db.execute(text(f"update {table} set effective_to = current_date - 1 where id = :i and effective_from < current_date"), {"i": r.id})
    if route_id is not None:
        db.execute(text(f"insert into {table} ({col}, route_id, effective_from) values (:s, :r, current_date)"), {"s": subject, "r": route_id})


def _set_vehicle(db: Session, salesman: UUID, vehicle_id: UUID | None) -> None:
    if vehicle_id is not None and not _exists(db, "vehicles", vehicle_id):
        raise bad_request("VEHICLE_NOT_FOUND", "That vehicle does not exist")
    current = db.execute(text("select id, vehicle_id from vehicle_assignments where salesman_id = :s and assigned_from <= now() and (assigned_to is null or assigned_to > now())"), {"s": salesman}).all()
    if vehicle_id is not None and any(r.vehicle_id == vehicle_id for r in current):
        return
    if vehicle_id is not None:
        holder = db.execute(text("select u.full_name from vehicle_assignments a join users u on u.id = a.salesman_id where a.vehicle_id = :v and a.salesman_id <> :s "
                                 "and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now())"), {"v": vehicle_id, "s": salesman}).first()
        if holder:
            raise conflict("VEHICLE_IN_USE", f"That vehicle is currently assigned to {holder[0]}")
    for r in current:
        db.execute(text("update vehicle_assignments set assigned_to = now() where id = :i and assigned_from < now()"), {"i": r.id})
        db.execute(text("delete from vehicle_assignments where id = :i and assigned_from >= now()"), {"i": r.id})
    if vehicle_id is not None:
        db.execute(text("insert into vehicle_assignments (vehicle_id, salesman_id, assigned_from) values (:v, :s, now())"), {"v": vehicle_id, "s": salesman})


def _state_supported(db: Session) -> bool:
    """True once migration 0015 (customers.state) is applied; until then the state is simply not stored."""
    return bool(db.execute(text("select count(*) = 1 from information_schema.columns where table_schema = 'public' and table_name = 'customers' and column_name = 'state'")).scalar())


def _set_state(db: Session, customer_id, state: str | None) -> None:
    if _state_supported(db):
        db.execute(text("update customers set state = :s where id = :i"), {"s": (state or "").strip() or None, "i": customer_id})
    elif (state or "").strip():
        raise bad_request("STATE_NOT_AVAILABLE", "The customer state cannot be saved yet: the database update that adds it has not been applied")


def create_user(db: Session, principal: Principal, req) -> Users:
    _require(principal, "user:create:customer" if req.role == "CUSTOMER" else "user:create:staff")
    user = Users(full_name=req.full_name.strip(), phone=req.phone, email=req.email.lower() if req.email else None, password_hash=hash_password(req.password or DEFAULT_TEMPORARY_PASSWORD),
                 role=req.role, created_by=principal.user_id, must_change_password=True)  # a password somebody else chose is always temporary
    db.add(user)
    try:
        db.flush()
        if req.role == Role.CUSTOMER:
            c = Customers(user_id=user.id, shop_name=req.shop_name, owner_name=req.owner_name, address=req.address, city=req.city, postal_code=req.postal_code,
                          phone=req.phone, gstin=req.gstin, credit_limit=req.credit_limit, route_id=req.route_id, created_by=principal.user_id,
                          latitude=req.latitude, longitude=req.longitude, location_updated_at=func.now() if req.latitude is not None else None)
            db.add(c)
            db.flush()
            if getattr(req, "state", None):
                _set_state(db, c.id, req.state)
            db.add(WalletAccounts(customer_id=c.id))
            if req.route_id:
                _set_route(db, "customer", c.id, req.route_id)
        elif req.role == Role.SALESMAN:
            if req.vehicle_id:
                _set_vehicle(db, user.id, req.vehicle_id)
    except IntegrityError:
        db.rollback()
        raise conflict("ACCOUNT_EXISTS", "That phone number or email is already registered") from None
    audit(db, actor_id=principal.user_id, action="user.created", entity_type="user", entity_id=user.id, detail={"role": req.role})
    db.commit()
    return user


def list_users(db: Session, *, role: str | None, status: str | None, search: str | None, limit: int, offset: int) -> dict:
    params = {"role": role, "status": status, "q": _like(search)}
    rows = db.execute(text(_LIST_SQL + _FILTER + " order by u.full_name, u.created_at limit :limit offset :offset"), {**params, "limit": limit, "offset": offset}).mappings().all()
    total = db.execute(text("select count(*) from users u left join customers c on c.user_id = u.id" + _FILTER), params).scalar_one()
    # The role tabs count the same status the list shows (Active by default), so a tab never promises people the list will not show.
    counts = {r[0]: r[1] for r in db.execute(text("select role::text, count(*) from users where (cast(:status as text) is null or status::text = :status) group by 1"), {"status": status})}
    return {"items": [{k: v for k, v in dict(r).items() if k != "password_changed_at"} for r in rows], "total": total, "limit": limit, "offset": offset, "counts_by_role": {k: counts.get(k, 0) for k in ("ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER")}}


def get_user_detail(db: Session, user_id: UUID) -> dict:
    row = db.execute(text(_LIST_SQL + " where u.id = :i"), {"i": user_id}).mappings().first()
    if row is None:
        raise not_found("User")
    out = dict(row)
    out["customer"] = out["salesman"] = None
    if out["role"] == "CUSTOMER":
        c = db.execute(text("select c.*, r.route_name from customers c left join routes r on r.id = c.route_id where c.user_id = :i"), {"i": user_id}).mappings().first()
        if c:
            out["customer"] = {"shop_name": c["shop_name"], "owner_name": c["owner_name"], "gstin": c["gstin"], "address": c["address"], "city": c["city"], "postal_code": c["postal_code"], "state": c.get("state"),
                               "phone": c["phone"], "route_id": c["route_id"], "route_name": c["route_name"], "credit_limit": c["credit_limit"], "status": c["status"],
                               "latitude": float(c["latitude"]) if c["latitude"] is not None else None, "longitude": float(c["longitude"]) if c["longitude"] is not None else None}
    elif out["role"] == "SALESMAN":
        v = db.execute(text("select a.vehicle_id, v.registration_number, v.vehicle_name from vehicle_assignments a join vehicles v on v.id = a.vehicle_id where a.salesman_id = :i "
                            "and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now()) limit 1"), {"i": user_id}).first()
        # every salesman works every active route: there is no per-salesman route any more (only the count is shown)
        out["salesman"] = {"route_mode": "ALL", "active_route_count": db.execute(text("select count(*) from routes where active")).scalar_one(),
                           "route_id": None, "route_name": None, "vehicle_id": v[0] if v else None,
                           "vehicle_registration": v[1] if v else None, "vehicle_name": v[2] if v else None}
    return out


def _other_active_admin(db: Session, user_id: UUID) -> bool:
    return db.execute(text("select 1 from users where role = 'ADMIN' and status = 'ACTIVE' and id <> :i limit 1"), {"i": user_id}).first() is not None


def update_user(db: Session, principal: Principal, user_id: UUID, req) -> None:
    user = db.get(Users, user_id)
    if user is None:
        raise not_found("User")
    role = user.role.value
    if not (principal.has("user:update") or (role == "CUSTOMER" and principal.has("user:update:customer"))):
        raise forbidden("You cannot change this kind of account")
    data = req.model_dump(exclude_unset=True)
    if role != "CUSTOMER" and (req.clear_location or data.get("latitude") is not None):
        raise bad_request("NOT_A_CUSTOMER", "Only a customer has a shop location")
    if role != "CUSTOMER" and (data.get("route_id") is not None or req.clear_route):
        raise bad_request("ROUTE_NOT_ASSIGNABLE", "A route belongs to a customer; every salesman works all active routes")
    if "status" in data and data["status"] != user.status.value:
        if user.id == principal.user_id:
            raise bad_request("SELF_DEACTIVATION", "You cannot deactivate your own account")
        if role == "ADMIN" and user.status.value == "ACTIVE" and data["status"] != "ACTIVE" and not _other_active_admin(db, user.id):
            raise conflict("LAST_ADMIN", "This is the last active administrator. Create or activate another administrator first.")
        user.status = data["status"]
    for field, attr in (("full_name", "full_name"), ("phone", "phone")):
        if data.get(field):
            setattr(user, attr, data[field].strip())
    if req.clear_email:
        user.email = None
    elif data.get("email"):
        user.email = str(data["email"]).lower()
    user.updated_by = principal.user_id
    try:
        db.flush()
        if role == "CUSTOMER":
            c = db.scalar(select(Customers).where(Customers.user_id == user.id))
            if c:
                for k in ("shop_name", "owner_name", "address", "city", "postal_code", "gstin", "credit_limit"):
                    if k in data and data[k] is not None:
                        setattr(c, k, data[k])
                if data.get("phone"):
                    c.phone = data["phone"]
                if "status" in data and data["status"]:
                    c.status = data["status"]   # the customer record carries the same status as the sign-in, so salesmen (who cannot read sign-in rows) see it too
                if data.get("state"):
                    _set_state(db, c.id, data["state"])
                if req.clear_location:
                    c.latitude = c.longitude = c.location_updated_at = None
                elif data.get("latitude") is not None:
                    c.latitude, c.longitude, c.location_updated_at = data["latitude"], data["longitude"], func.now()
                if req.clear_route or "route_id" in data:
                    c.route_id = None if req.clear_route else data["route_id"]
                    _set_route(db, "customer", c.id, c.route_id)
                c.updated_by = principal.user_id
        elif role == "SALESMAN":
            if req.clear_vehicle or "vehicle_id" in data:
                _set_vehicle(db, user.id, None if req.clear_vehicle else data["vehicle_id"])
        db.flush()
    except IntegrityError:
        db.rollback()
        raise conflict("ACCOUNT_EXISTS", "That phone number or email is already registered") from None
    except DBAPIError as e:
        db.rollback()
        if "at least one active administrator" in str(e):
            raise conflict("LAST_ADMIN", "This is the last active administrator.") from None
        raise
    if "status" in data and data["status"] != "ACTIVE":
        db.execute(text("select revoke_user_sessions(:u)"), {"u": user.id})  # a deactivated person is signed out everywhere, at once
    audit(db, actor_id=principal.user_id, action="user.updated", entity_type="user", entity_id=user.id, detail={"fields": sorted(k for k in data if k != "password")})
    db.commit()


def reset_password(db: Session, principal: Principal, user_id: UUID, new_password: str | None = None) -> None:
    """Sets a temporary password (the standard one unless a different one is given) and forces a change at the next sign-in. The password is only hashed, never
    stored, returned, logged or audited. Defence in depth: the permission is checked here as well as at the endpoint, and nobody resets their own account this way."""
    _require(principal, "user:reset-password")
    if user_id == principal.user_id:
        raise bad_request("SELF_RESET", "Use Change password to change your own password")
    user = db.get(Users, user_id)
    if user is None:
        raise not_found("User")
    user.password_hash = hash_password(new_password or DEFAULT_TEMPORARY_PASSWORD)
    user.must_change_password = True
    user.password_changed_at = None
    user.failed_login_count, user.locked_until = 0, None
    db.flush()
    db.execute(text("select revoke_user_sessions(:u)"), {"u": user.id})
    audit(db, actor_id=principal.user_id, action="user.password_reset", entity_type="user", entity_id=user.id)
    db.commit()
