import uuid

from sqlalchemy.orm import Session

from app.core.context import client_ip_var, request_id_var
from app.core.logging import redact
from app.models import AuditLogs


def audit(db: Session, *, actor_id: uuid.UUID | None, action: str, entity_type: str, entity_id: uuid.UUID | None = None, detail: dict | None = None) -> None:
    """Application-level audit row (the database also audits table changes). Detail is redacted before storage."""
    # Core insert with a client-side id: audit rows are not readable by the session that writes them (row-level security), so no RETURNING.
    db.execute(AuditLogs.__table__.insert().values(id=uuid.uuid4(), actor_user_id=actor_id, action=action, entity_type=entity_type, entity_id=entity_id,
                                                   after_data=redact(detail or {}), request_id=request_id_var.get(), ip_address=client_ip_var.get()))
