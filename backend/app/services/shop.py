"""A customer's own shop profile, and a shop's standing discount policy.

The signed-in customer can only ever reach their own customer row (found from the session, never from the request). Staff correct customers through /users/{id}.
"""
import json
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request, forbidden, not_found
from app.security.principal import Principal
from app.services import auth as auth_svc


def _my_row(db: Session, principal: Principal):
    if principal.role != "CUSTOMER":
        raise forbidden("Only a customer account has a shop profile")
    row = db.execute(text("""select c.id, c.customer_code, c.shop_name, c.owner_name, c.phone, c.address, c.city, c.postal_code, c.state, c.gstin, c.latitude, c.longitude,
                                    u.full_name as contact_person, u.email, r.route_name
                               from customers c join users u on u.id = c.user_id left join routes r on r.id = c.route_id where c.user_id = :u"""), {"u": principal.user_id}).mappings().first()
    if row is None:
        raise not_found("Shop profile")
    return row


def _out(r) -> dict:
    return {"customer_id": r["id"], "customer_code": r["customer_code"], "shop_name": r["shop_name"], "owner_name": r["owner_name"], "contact_person": r["contact_person"],
            "phone": r["phone"], "email": r["email"], "address": r["address"], "city": r["city"], "postal_code": r["postal_code"], "state": r["state"], "gstin": r["gstin"],
            "latitude": float(r["latitude"]) if r["latitude"] is not None else None, "longitude": float(r["longitude"]) if r["longitude"] is not None else None, "route_name": r["route_name"]}


def get_my_shop(db: Session, principal: Principal) -> dict:
    return _out(_my_row(db, principal))


def update_my_shop(db: Session, principal: Principal, req) -> dict:
    cur = _my_row(db, principal)
    data = req.model_dump(exclude_unset=True)
    changed: list[str] = []
    # sign-in details first: they have their own password check and uniqueness rules
    new_phone = data.get("phone") or cur["phone"]
    new_email = None if req.clear_email else (str(data["email"]).lower() if data.get("email") else cur["email"])
    new_name = data.get("contact_person") or cur["contact_person"]
    if (new_phone, new_email, new_name) != (cur["phone"], cur["email"], cur["contact_person"]):
        auth_svc.update_my_profile(db, principal, new_name, new_phone, new_email, req.current_password)
        changed += [k for k, a, b in (("contactPerson", new_name, cur["contact_person"]), ("phone", new_phone, cur["phone"]), ("email", new_email, cur["email"])) if a != b]
    sets: dict = {}
    for k in ("shop_name", "owner_name", "address", "city", "postal_code", "state"):
        if data.get(k) is not None and data[k] != cur[k]:
            sets[k] = data[k]
    if data.get("phone") and data["phone"] != cur["phone"]:
        sets["phone"] = data["phone"]
    if req.clear_gstin:
        if cur["gstin"] is not None:
            sets["gstin"] = None
    elif data.get("gstin") is not None and data["gstin"] != cur["gstin"]:
        sets["gstin"] = data["gstin"]
    if req.clear_location:
        if cur["latitude"] is not None:
            sets.update(latitude=None, longitude=None)
    elif data.get("latitude") is not None:
        sets.update(latitude=str(data["latitude"]), longitude=str(data["longitude"]))   # the map pin only: the typed address is never touched
    if sets:
        db.execute(text("select customer_update_own_shop(cast(:c as jsonb))"), {"c": json.dumps(sets)})
        changed += [k for k in sets if k != "longitude"]
    if changed:
        audit(db, actor_id=principal.user_id, action="customer.profile_self_updated", entity_type="customers", entity_id=cur["id"], detail={"fields": sorted(set(changed))})
    db.commit()
    return _out(_my_row(db, principal))


# ---- standing discount policy --------------------------------------------------------------------------------------------------------------------------------

def get_policy(db: Session, customer_user_id: UUID) -> dict:
    row = db.execute(text("select discount_type, discount_value from customers where user_id = :u"), {"u": customer_user_id}).first()
    if row is None:
        raise not_found("Customer")
    return {"type": row[0] or "NONE", "value": row[1]}


def set_policy(db: Session, principal: Principal, customer_user_id: UUID, req) -> dict:
    if principal.role not in ("ADMIN", "OFFICE_STAFF"):
        raise forbidden("Only the administrator or office staff can set a shop's discount")
    cid = db.execute(text("select id from customers where user_id = :u"), {"u": customer_user_id}).scalar()
    if cid is None:
        raise not_found("Customer")
    t = None if req.type == "NONE" else req.type
    before = get_policy(db, customer_user_id)
    db.execute(text("update customers set discount_type = :t, discount_value = :v, updated_by = :by, updated_at = now() where id = :c"),
               {"t": t, "v": None if t is None else req.value, "by": principal.user_id, "c": cid})
    audit(db, actor_id=principal.user_id, action="customer.discount_policy_set", entity_type="customers", entity_id=cid,
          detail={"before": {"type": before["type"], "value": str(before["value"]) if before["value"] is not None else None}, "type": req.type, "value": str(req.value)})
    db.commit()
    return get_policy(db, customer_user_id)


def require_discount_rights(principal: Principal) -> None:
    if principal.role not in ("ADMIN", "OFFICE_STAFF"):
        raise bad_request("DISCOUNT_NOT_ALLOWED", "Only the administrator or office staff can give a discount or authorise complementary goods")
