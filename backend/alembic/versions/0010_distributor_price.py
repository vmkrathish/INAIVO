"""distributor_price: distributor case price, nullable retailer price

Revision ID: 0010
Revises: 0006
"""
from pathlib import Path

from alembic import op

revision = "0010"
down_revision = "0006"
branch_labels = None
depends_on = None
SQL = Path(__file__).resolve().parents[1] / "sql"


def _run(name: str) -> None:
    op.get_bind().connection.cursor().execute((SQL / name).read_text(encoding="utf-8"))


def upgrade() -> None:
    _run("0010_distributor_price.up.sql")


def downgrade() -> None:
    _run("0010_distributor_price.down.sql")
