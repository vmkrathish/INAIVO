"""Phone push through Firebase Cloud Messaging (HTTP v1). The in-app `notifications` rows stay the single source: a background sweep sends each new row once
and records the result in `notification_deliveries`. Nothing here can fail a business request. With no service-account file the whole module stays off."""
import json
import logging
import os
import threading
import time

import httpx
import jwt
from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.db import session_factory, set_context
from app.services.notifications import prune

log = logging.getLogger("inaivo.push")
SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
BATCH = 20


class Fcm:
    def __init__(self, account: dict, client: httpx.Client | None = None):
        self.project, self.email, self.key = account["project_id"], account["client_email"], account["private_key"]
        self.token_uri = account.get("token_uri") or "https://oauth2.googleapis.com/token"
        self.client = client or httpx.Client(timeout=8)
        self._access, self._until = None, 0.0

    def _token(self) -> str:
        now = int(time.time())
        if self._access is None or now >= self._until:
            signed = jwt.encode({"iss": self.email, "scope": SCOPE, "aud": self.token_uri, "iat": now, "exp": now + 3600}, self.key, algorithm="RS256")
            r = self.client.post(self.token_uri, data={"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": signed})
            r.raise_for_status()
            self._access, self._until = r.json()["access_token"], now + 3000
        return self._access

    def send(self, device_token: str, title: str, body: str, data: dict) -> tuple[str, str | None]:
        """('SENT' | 'FAILED' | 'DEAD', short reason). DEAD: Google says this token will never work again."""
        message = {"token": device_token, "notification": {"title": title, "body": body}, "data": data, "android": {"priority": "HIGH", "notification": {"channel_id": "inaivo_alerts"}}}
        r = self.client.post(f"https://fcm.googleapis.com/v1/projects/{self.project}/messages:send", json={"message": message},
                             headers={"Authorization": f"Bearer {self._token()}"})
        if r.status_code == 200:
            return "SENT", None
        if r.status_code == 404 or "UNREGISTERED" in r.text:
            return "DEAD", "unregistered"
        return "FAILED", f"HTTP {r.status_code}"


def load() -> Fcm | None:
    path = get_settings().fcm_credentials_path
    if not path or not os.path.isfile(path):
        return None
    try:
        with open(path, encoding="utf-8") as f:
            return Fcm(json.load(f))
    except (OSError, ValueError, KeyError):
        log.error("push is off: the Firebase service-account file could not be read")   # never log its contents
        return None


def sweep(db: Session, fcm: Fcm) -> int:
    """Sends what has not been sent yet (unread rows of the last 15 minutes). Returns how many notifications were handled."""
    set_context(db, worker=True, auth=True)
    if not db.execute(text("select pg_try_advisory_xact_lock(hashtextextended('push_sweep', 0))")).scalar():   # one sweep at a time, so nothing is sent twice
        db.rollback()
        return 0
    rows = db.execute(text("""select n.id, n.recipient_user_id, n.title, n.body, n.notification_type, n.reference_type, n.reference_id
                              from notifications n join users u on u.id = n.recipient_user_id and u.status = 'ACTIVE'
                              where n.created_at > now() - interval '15 minutes' and n.read_at is null
                                and not exists (select 1 from notification_deliveries d where d.notification_id = n.id)
                              order by n.created_at limit :n"""), {"n": BATCH}).mappings().all()
    record = text("insert into notification_deliveries (notification_id, device_token_id, status, error) values (:n, :d, :s, :e)")
    for n in rows:
        devices = db.execute(text("""select d.id, d.fcm_token from device_tokens d where d.user_id = :u and exists
                                     (select 1 from refresh_tokens r where r.family_id = d.family_id and r.revoked_at is null and r.expires_at > now())"""),
                             {"u": n["recipient_user_id"]}).all()
        if not devices:
            db.execute(record, {"n": n["id"], "d": None, "s": "NO_DEVICE", "e": None})
        data = {"notificationId": str(n["id"]), "kind": n["notification_type"] or "", "referenceType": n["reference_type"] or "", "referenceId": str(n["reference_id"] or "")}
        for device_id, token in devices:
            try:
                status, reason = fcm.send(token, n["title"], n["body"] or "", data)
            except Exception as e:  # noqa: BLE001
                status, reason = "FAILED", type(e).__name__
            db.execute(record, {"n": n["id"], "d": device_id, "s": "SENT" if status == "SENT" else "FAILED", "e": reason})
            if status == "DEAD":
                db.execute(text("delete from device_tokens where id = :i"), {"i": device_id})
    db.commit()
    if rows:
        log.info("push sweep", extra={"fields": {"notifications": len(rows)}})
    return len(rows)


_wake = threading.Event()
_thread: threading.Thread | None = None


def wake() -> None:
    _wake.set()


def _run(fcm: Fcm) -> None:
    pruned_at = 0.0
    while True:
        _wake.wait(60)
        _wake.clear()
        try:
            with session_factory()() as db:
                while sweep(db, fcm) == BATCH:
                    pass
                if time.monotonic() - pruned_at > 3600 or not pruned_at:
                    set_context(db, worker=True, auth=True)
                    prune(db)
                    db.commit()
                    pruned_at = time.monotonic()
        except Exception as e:  # noqa: BLE001
            log.warning("push sweep failed", extra={"fields": {"error": type(e).__name__}})


def start() -> bool:
    global _thread
    if _thread is None:
        fcm = load()
        if fcm is None:
            log.info("push is off: no Firebase service-account file")
            return False
        log.info("push is on")
        _thread = threading.Thread(target=_run, args=(fcm,), name="push", daemon=True)
        _thread.start()
    return True
