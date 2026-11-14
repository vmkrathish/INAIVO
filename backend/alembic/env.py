"""Alembic runs as the table-owner role (MIGRATION_DATABASE_URL) only. It never falls back to DATABASE_URL, and it refuses the
restricted runtime role, which must never hold migration privileges."""
import os

from alembic import context
from dotenv import dotenv_values
from sqlalchemy import create_engine, pool

from app.core.config import db_role, normalise_db_url
from app.models import Base

config = context.config
target_metadata = Base.metadata


def _url() -> str:
    url = os.environ.get("MIGRATION_DATABASE_URL") or dotenv_values(".env").get("MIGRATION_DATABASE_URL")
    if not url:
        raise SystemExit("MIGRATION_DATABASE_URL is not set (see backend/.env.example). Migrations never use DATABASE_URL.")
    url = normalise_db_url(url)
    if db_role(url) == "inaivo_app":
        raise SystemExit("MIGRATION_DATABASE_URL must be the owner role (postgres on Supabase), never the runtime role inaivo_app.")
    return url


def run_migrations_online() -> None:
    engine = create_engine(_url(), poolclass=pool.NullPool)
    with engine.connect() as conn:
        context.configure(connection=conn, target_metadata=target_metadata, compare_type=True)
        with context.begin_transaction():
            context.run_migrations()


run_migrations_online()
