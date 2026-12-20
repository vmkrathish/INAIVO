"""Operational settings (app_settings, validated again by the 0045 trigger).

The registry below is the single list of settings the apps may show or change; roles, permissions and the Agency Profile are NOT settings (code / their own screen).
A setting steers future behaviour only: saving one never rewrites a delivery, invoice, payment or stock record. Reads: admin and office staff. Writes: admin only
(RLS app_is_admin() as well as the settings:write permission). Every change is audited with the old value, the new value, the actor and an optional reason.
"""
import re
from zoneinfo import ZoneInfo, available_timezones

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import bad_request
from app.core.low_stock import LOW_STOCK_DEFAULT, LOW_STOCK_KEY, LOW_STOCK_MAX, LOW_STOCK_MIN, low_stock_default_cases
from app.security.principal import Principal
from app.services.inventory import translate

_TIME = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9]$")

# key -> (group, label, help, kind, default, min, max, applied)   applied=False: stored and validated, but not enforced anywhere yet
REGISTRY: dict[str, dict] = {}
# Values the project documents do not decide (open question #12 in the Master Memory Capsule): they work, but the screens must show them as PROPOSED until the owner confirms them.
PROPOSED = {"reminders.quiet_start", "reminders.quiet_end", "reminders.working_days"}


def _reg(key, group, label, help_, kind, default, lo=None, hi=None, applied=True):
    REGISTRY[key] = dict(key=key, group=group, label=label, help=help_, kind=kind, default=default, min=lo, max=hi, applied=applied)


_reg("delivery.max_attempts", "Deliveries", "Delivery attempts allowed", "After this many failed attempts a delivery goes to the office for review. Applies to deliveries created from now on.", "int", 3, 1, 10)
_reg("delivery.review_extra_attempts", "Deliveries", "Extra attempts after office review", "How many more attempts the office grants when it allows another attempt.", "int", 1, 1, 5)
_reg("delivery.stock_posting", "Deliveries", "Post stock for manual invoices on delivery", "Off by default. When on, goods delivered on a MANUAL invoice (one with no order) leave the dispatch vehicle's stock once. Invoices that came from an order are never posted again: the order already took the stock.", "bool", False)
_reg("orders.preparation_flow", "Orders", "Order preparation and overall bill discount", "Off by default. When on: staff and salesmen can place an order for a customer, the office prepares an accepted order (quantities, then ONE overall bill discount) and generates the invoice from it, and a submitted order can be rejected with a reason. Existing orders and invoices are never rewritten; manual invoices and direct route sales are not affected.", "bool", False)
_reg("reminders.interval_hours", "Reminders", "Hours between reminders", "After the first reminder is acknowledged, the next one follows after this many hours.", "int", 3, 1, 24)
_reg("reminders.max_repeats", "Reminders", "Most reminders per delivery", "Reminders stop after this many.", "int", 20, 1, 200)
_reg("reminders.quiet_start", "Reminders", "Quiet hours start", "No reminder is created from this time (HH:MM, agency time zone). PROPOSED default, awaiting the owner's decision: the requirements leave quiet hours open.", "time", "21:00")
_reg("reminders.quiet_end", "Reminders", "Quiet hours end", "Reminders can be created again from this time.", "time", "08:00")
_reg("reminders.working_days", "Reminders", "Working days", "Reminders are created only on these days (1 = Monday ... 7 = Sunday). PROPOSED default, awaiting the owner's decision: the requirements leave weekends and holidays open.", "days", [1, 2, 3, 4, 5, 6])
_reg("notifications.delivery_failed", "Notifications", "Notify the office of failed attempts", "In-app notification to admin and office staff. The delivery history is always kept.", "bool", True)
_reg("notifications.delivery_review", "Notifications", "Notify the office when a delivery needs review", "In-app notification when all attempts are used.", "bool", True)
_reg("notifications.delivery_reminder", "Notifications", "Send delivery reminders", "Turn off to stop the in-app reminder notifications (the reminder check still records its state).", "bool", True)
_reg("orders.preparation_flow", "Orders", "Order preparation and overall bill discount", "Off by default. When on: staff and salesmen can place an order for a customer, the office prepares an accepted order (quantities, then ONE overall bill discount) and generates the invoice from it, and a submitted order can be rejected with a reason. Existing orders and invoices are never rewritten; manual invoices and direct route sales are not affected.", "bool", False)
_reg(LOW_STOCK_KEY, "Inventory", "Low-stock warning threshold (cases)", "The DEFAULT warning level for every product: a product is flagged as low when its godown stock is at or below this many cases (from 5 to 20). A product can have its own level in Godown Stock, which overrides this default for that product only.", "int", LOW_STOCK_DEFAULT, LOW_STOCK_MIN, LOW_STOCK_MAX)
_reg("payments.upi_reference_required", "Payments (paused)", "UPI collections need a reference", "Saved now; applied when Payments resumes. Today a valid reference is always required.", "bool", True, applied=False)
_reg("payments.office_verification_required", "Payments (paused)", "Office verifies every collection", "Saved now; applied when Payments resumes. Today every collection is verified by the office.", "bool", True, applied=False)
_reg("payments.settlement_shortage_threshold", "Payments (paused)", "Settlement shortage allowed (₹)", "Saved now; applied when Payments resumes. Default 0: any shortage is flagged.", "num", 0, 0, 100000, applied=False)


def _clean(key: str, v):
    r = REGISTRY.get(key)
    if r is None:
        raise bad_request("UNKNOWN_SETTING", f"{key} is not a setting that can be changed here")
    k, lab = r["kind"], r["label"]
    if k == "bool":
        if not isinstance(v, bool):
            raise bad_request("INVALID_SETTING", f"{lab}: choose on or off")
        return v
    if k in ("int", "num"):
        if isinstance(v, bool) or not isinstance(v, (int, float)) or (k == "int" and v != int(v)):
            raise bad_request("INVALID_SETTING", f"{lab}: enter a {'whole number' if k == 'int' else 'number'}")
        v = int(v) if k == "int" else (int(v) if float(v) == int(v) else round(float(v), 2))
        if v < r["min"] or v > r["max"]:
            raise bad_request("INVALID_SETTING", f"{lab}: must be between {r['min']} and {r['max']}")
        return v
    if k == "time":
        if not isinstance(v, str) or not _TIME.match(v):
            raise bad_request("INVALID_SETTING", f"{lab}: enter a time as HH:MM")
        return v
    if k == "days":
        if not isinstance(v, list) or not v or any(isinstance(d, bool) or not isinstance(d, int) or d < 1 or d > 7 for d in v):
            raise bad_request("INVALID_SETTING", f"{lab}: pick at least one day")
        return sorted(set(v))
    if k == "tz":
        if not isinstance(v, str) or v not in available_timezones():
            raise bad_request("INVALID_SETTING", f"{lab}: not a valid time zone")
        ZoneInfo(v)
        return v
    raise bad_request("INVALID_SETTING", key)


def _stored(db: Session) -> dict:
    return {r[0]: r[1] for r in db.execute(text("select setting_key, setting_value from app_settings where setting_key = any(:k)"), {"k": list(REGISTRY)})}


def list_settings(db: Session) -> dict:
    stored = _stored(db)
    items = []
    for key, r in REGISTRY.items():
        v = stored.get(key)
        if key == LOW_STOCK_KEY and v is not None and low_stock_default_cases(db) != v:   # a stored value outside 5-20 is not what the app uses: show the effective default
            v = None
        items.append({**r, "proposed": key in PROPOSED, "value": r["default"] if v is None else v, "isDefault": v is None})
    tz = db.execute(text("select coalesce(nullif((select timezone from agency_profile limit 1), ''), 'Asia/Kolkata')")).scalar()
    items.append(dict(key="agency.timezone", group="Reminders", label="Time zone", help="Used for quiet hours, working days and 'the next day'. It is the agency time zone: change it in Agency Profile.",
                      kind="readonly", default="Asia/Kolkata", min=None, max=None, applied=True, proposed=False, value=tz, isDefault=True))
    groups: list[str] = []
    for r in [*REGISTRY.values(), items[-1]]:
        if r["group"] not in groups:
            groups.append(r["group"])
    return {"groups": groups, "items": items}


def update_settings(db: Session, principal: Principal, values: dict, reason: str | None) -> dict:
    cleaned = {k: _clean(k, v) for k, v in values.items()}
    if "reminders.quiet_start" in cleaned or "reminders.quiet_end" in cleaned:
        pass   # equal start and end simply means no quiet hours: allowed
    old = _stored(db)
    try:
        for k, v in cleaned.items():
            if old.get(k, REGISTRY[k]["default"]) == v and k in old:
                continue
            db.execute(text("insert into app_settings (setting_key, setting_value, updated_by) values (:k, cast(:v as jsonb), :u) "
                            "on conflict (setting_key) do update set setting_value = excluded.setting_value, updated_by = excluded.updated_by"),
                       {"k": k, "v": __import__("json").dumps(v), "u": principal.user_id})
            audit(db, actor_id=principal.user_id, action="settings.update", entity_type="app_setting", entity_id=None,
                  detail={"key": k, "old": old.get(k, REGISTRY[k]["default"]), "new": v, "reason": (reason or "").strip() or None})
        db.commit()
    except DBAPIError as e:
        raise translate(e)
    return list_settings(db)
