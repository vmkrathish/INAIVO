"""function_privileges

Revision ID: 0005
Revises: 0004
"""
from pathlib import Path

from alembic import op

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None
SQL = Path(__file__).resolve().parents[1] / "sql"


def _run(name: str) -> None:
    op.get_bind().connection.cursor().execute((SQL / name).read_text(encoding="utf-8"))


def upgrade() -> None:
    _run("0005_function_privileges.up.sql")


def downgrade() -> None:
    _run("0005_function_privileges.down.sql")
