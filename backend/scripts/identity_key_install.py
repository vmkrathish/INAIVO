"""Install (or revoke) a signing key in the database. Run by a person with the OWNER connection; never by the application.

    IDENTITY_SIGNING_KEY=<64 hex>  MIGRATION_DATABASE_URL=<owner url>  python scripts/identity_key_install.py install 1
    MIGRATION_DATABASE_URL=<owner url>                                  python scripts/identity_key_install.py revoke 1
    python scripts/identity_key_install.py generate                      (prints a new random key once; put it in the host's secret store, nowhere else)

The key travels as a bound parameter (not inside the statement text) and is never echoed. Install a NEW kid to rotate; kids are never replaced."""
import os
import secrets
import sys

import psycopg


def main(argv: list[str]) -> int:
    if len(argv) < 2 or argv[1] not in ("install", "revoke", "generate"):
        print(__doc__)
        return 2
    if argv[1] == "generate":
        print(secrets.token_hex(32))
        return 0
    url = os.environ.get("MIGRATION_DATABASE_URL", "").replace("postgresql+psycopg://", "postgresql://")
    if not url or len(argv) < 3 or not argv[2].isdigit():
        print("MIGRATION_DATABASE_URL (the owner connection) and a numeric key id are required")
        return 2
    kid = int(argv[2])
    with psycopg.connect(url) as c:
        if argv[1] == "install":
            key = os.environ.get("IDENTITY_SIGNING_KEY", "")
            c.execute("select identity_key_install(%s, %s)", (kid, key))
            print(f"key id {kid} installed")
        else:
            c.execute("select identity_key_revoke(%s)", (kid,))
            print(f"key id {kid} revoked")
        c.commit()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
