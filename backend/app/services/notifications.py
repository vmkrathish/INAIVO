"""In-app notifications (table `notifications`; no external service, no cost). Rows are created inside the same transaction as the event they describe,
so a notification can never exist for something that was rolled back. People see them through the same 30-second polling the rest of the app uses."""
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.security.principal import Principal


def notify(db: Session, user_ids, *, title: str, body: str | None, kind: str, ref_type: str | None = None, ref_id: UUID | None = None, dedupe: str | None = None) -> None:
    """One notification per recipient. `dedupe` makes a repeat of the same event a no-op for the same person."""
    for uid in {u for u in user_ids if u is not None}:
        db.execute(text("insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key) "
                        "values (:u, :t, :b, :k, :rt, :ri, :d) on conflict (recipient_user_id, dedupe_key) where dedupe_key is not null do nothing"),
                   {"u": uid, "t": title[:200], "b": body, "k": kind, "rt": ref_type, "ri": ref_id, "d": dedupe})


def admin_ids(db: Session) -> list[UUID]:
    return [r[0] for r in db.execute(text("select id from users where role = 'ADMIN' and status = 'ACTIVE'"))]


def list_for(db: Session, principal: Principal, limit: int = 30) -> dict:
    rows = db.execute(text("select id, title, body, notification_type as kind, reference_type, reference_id, read_at, created_at from notifications "
                           "where recipient_user_id = :u order by (read_at is null) desc, created_at desc limit :n"), {"u": principal.user_id, "n": limit}).mappings().all()
    unread = db.execute(text("select count(*) from notifications where recipient_user_id = :u and read_at is null"), {"u": principal.user_id}).scalar_one()
    return {"unread": unread, "items": [dict(r) for r in rows]}


def mark_read(db: Session, principal: Principal, notification_id: UUID | None = None) -> None:
    """Only the owner can mark a notification (row-level security repeats this). With no id, everything of theirs is marked."""
    if notification_id is None:
        db.execute(text("update notifications set read_at = now() where recipient_user_id = :u and read_at is null"), {"u": principal.user_id})
    else:
        db.execute(text("update notifications set read_at = now() where id = :i and recipient_user_id = :u and read_at is null"), {"i": notification_id, "u": principal.user_id})
    db.commit()
