"""core_schema

Revision ID: 0001
Revises: None
"""
from pathlib import Path

from alembic import op

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None
SQL = Path(__file__).resolve().parents[1] / "sql"


def _run(name: str) -> None:
    # Raw DBAPI cursor with no parameters: psycopg then accepts multi-statement scripts and leaves '%' alone.
    op.get_bind().connection.cursor().execute((SQL / name).read_text(encoding="utf-8"))


def upgrade() -> None:
    _run("0001_core_schema.up.sql")


def downgrade() -> None:
    _run("0001_core_schema.down.sql")
