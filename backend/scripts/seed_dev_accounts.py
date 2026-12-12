"""Create four DEVELOPMENT-ONLY sign-in accounts (admin, office, salesman, customer) in the LOCAL database.

* Refuses to run unless the database is on localhost and ENV is not production.
* Passwords are generated here, independent of any real account, and written only to .dev/dev_accounts.txt (mode 600, git-ignored). They are never printed.
* Accounts are clearly marked (names start with "DEV ", phones are 90000900xx) and are not copies of any production account.
* Idempotent: existing dev accounts are kept; use --rotate to issue new passwords.

    cd backend && python3 scripts/seed_dev_accounts.py [--rotate]
"""
import os
import secrets
import stat
import sys
from pathlib import Path
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from sqlalchemy import select  # noqa: E402
from sqlalchemy.orm import Session  # noqa: E402

from app.core.config import get_settings  # noqa: E402
from sqlalchemy import create_engine  # noqa: E402
from app.models import Customers, Users, WalletAccounts  # noqa: E402
from app.security.passwords import hash_password  # noqa: E402

ACCOUNTS = [("ADMIN", "9000090001", "DEV Admin"), ("OFFICE_STAFF", "9000090002", "DEV Office"),
            ("SALESMAN", "9000090003", "DEV Salesman"), ("CUSTOMER", "9000090004", "DEV Customer")]


def main() -> None:
    s = get_settings()
    hosts = [(urlparse((u or "").replace("postgresql+psycopg://", "postgresql://")).hostname or "").lower() for u in (s.database_url, s.migration_database_url)]
    if s.env == "production" or any(h not in ("localhost", "127.0.0.1", "::1") for h in hosts):
        sys.exit("refused: this script only runs against a local database with ENV != production")
    rotate = "--rotate" in sys.argv
    out = Path(__file__).resolve().parents[2] / ".dev" / "dev_accounts.txt"
    out.parent.mkdir(exist_ok=True)
    existing = {}
    if out.exists():
        for line in out.read_text().splitlines():
            if "|" in line:
                role, phone, pw = line.split("|")[:3]
                existing[phone] = pw
    lines, made = [], 0
    if not s.migration_database_url:
        sys.exit("MIGRATION_DATABASE_URL (local owner connection) is required")
    with Session(create_engine(s.migration_database_url)) as db:
        for role, phone, name in ACCOUNTS:
            u = db.scalar(select(Users).where(Users.phone == phone))
            pw = existing.get(phone) if (u is not None and not rotate and phone in existing) else secrets.token_urlsafe(12)
            if u is None:
                u = Users(full_name=name, phone=phone, email=None, password_hash=hash_password(pw), role=role, must_change_password=False)
                db.add(u)
                db.flush()
                if role == "CUSTOMER":
                    c = Customers(user_id=u.id, shop_name="DEV Test Shop", owner_name=name, address="Development only", city="Local", postal_code="000000", phone=phone)
                    db.add(c)
                    db.flush()
                    db.add(WalletAccounts(customer_id=c.id))
                made += 1
            elif pw != existing.get(phone):
                u.password_hash = hash_password(pw)
                u.failed_login_count, u.locked_until, u.must_change_password = 0, None, False
            u.status = "ACTIVE"
            lines.append(f"{role}|{phone}|{pw}")
        db.commit()
    out.write_text("\n".join(lines) + "\n")
    os.chmod(out, stat.S_IRUSR | stat.S_IWUSR)
    print(f"dev accounts ready: {len(ACCOUNTS)} (newly created: {made}); credentials stored in .dev/dev_accounts.txt (mode 600)")


if __name__ == "__main__":
    main()
