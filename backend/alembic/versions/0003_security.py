"""security

Revision ID: 0003
Revises: 0002
"""
from pathlib import Path

from alembic import op

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None
SQL = Path(__file__).resolve().parents[1] / "sql"


def _run(name: str) -> None:
    # Raw DBAPI cursor with no parameters: psycopg then accepts multi-statement scripts and leaves '%' alone.
    op.get_bind().connection.cursor().execute((SQL / name).read_text(encoding="utf-8"))


def upgrade() -> None:
    _run("0003_security.up.sql")


def downgrade() -> None:
    _run("0003_security.down.sql")
