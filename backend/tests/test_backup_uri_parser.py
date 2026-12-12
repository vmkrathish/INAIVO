"""scripts/lib/pg_uri.py: connection-URI validation for the production backup script. No database, no network, no real credentials (all values are fake)."""
import os
import shlex
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "lib" / "pg_uri.py"
PW = "p@ss:w/rd#1%?"  # fake, deliberately hostile
ENC = "p%40ss%3Aw%2Frd%231%25%3F"


def run(stdin, **env):
    e = {k: v for k, v in os.environ.items() if not k.startswith(("SRC_PG", "PG_URI"))}
    e.update(env)
    p = subprocess.run([sys.executable, "-I", str(SCRIPT)], input=stdin, capture_output=True, text=True, env=e)
    return p.returncode, p.stdout, p.stderr


def parse(stdin, **env):
    code, out, err = run(stdin, **env)
    assert code == 0, err
    return {k: shlex.split(v)[0] for k, v in (line.split("=", 1) for line in out.splitlines())}


def test_valid_direct_connection():
    d = parse(f"postgresql://postgres:{ENC}@db.abcdefghijklmnop.supabase.co:5432/postgres")
    assert d == {"SRC_PGHOST": "db.abcdefghijklmnop.supabase.co", "SRC_PGPORT": "5432", "SRC_PGUSER": "postgres", "SRC_PGPASSWORD": PW, "SRC_PGDATABASE": "postgres", "SRC_PGSSLMODE": "require"}


def test_valid_session_pooler():
    d = parse(f"postgres://postgres.abcdefghijklmnop:{ENC}@aws-0-ap-northeast-2.pooler.supabase.com:5432/postgres?sslmode=verify-full\n")
    assert d["SRC_PGUSER"] == "postgres.abcdefghijklmnop" and d["SRC_PGHOST"].endswith("pooler.supabase.com") and d["SRC_PGSSLMODE"] == "verify-full"


def test_encoded_password_roundtrips_and_shell_quoting_is_safe():
    code, out, _ = run(f"postgresql://u:{ENC}@h.example.com/db")
    assert code == 0 and "$(" not in out.replace(shlex.quote(PW), "")  # the value is single-quoted by shlex
    assert parse(f"postgresql://u:{ENC}@h.example.com/db")["SRC_PGPASSWORD"] == PW


def test_unencoded_at_sign_in_password_still_resolves_host():
    assert parse("postgresql://u:pa@ss@h.example.com:5432/db")["SRC_PGHOST"] == "h.example.com"


def test_clean_paste_artifacts_are_removed():
    d = parse("\x1b[200~'postgresql://u:pw@h.example.com:5432/db'\x1b[201~\r\n")
    assert d["SRC_PGHOST"] == "h.example.com"


@pytest.mark.parametrize("value,reason", [
    ("", "nothing was entered"),
    ("   \n", "nothing was entered"),
    ("mysql://u:pw@h.example.com/db", "postgresql://"),
    ("https://abcd.supabase.co", "web URL"),
    ("psql postgresql://u:pw@h.example.com/db", "command line"),
    ("not a uri", "postgresql://"),
    ("postgresql://u:pw@:5432/db", "hostname is missing"),
    ("postgresql://u@h.example.com:5432/db", "password is missing"),
    ("postgresql://:pw@h.example.com:5432/db", "username is missing"),
    ("postgresql://u:pw@h.example.com:5432", "database name is missing"),
    ("postgresql://u:pw@h.example.com:5432/", "database name is missing"),
    ("postgresql://u:[YOUR-PASSWORD]@h.example.com:5432/db", "placeholder"),
    ("postgresql://u:pw@h.example.com:6543/db", "TRANSACTION pooler"),
    ("postgresql://u:pw@h.example.com:notaport/db", "cannot be parsed"),
    ("postgresql://u:pw@h.example.com:5432/db?sslmode=bogus", "sslmode"),
    ("postgresql://u:pw@localhost:5432/db", "this computer"),
    ("postgresql://u:pw@127.0.0.1:5432/db", "this computer"),
])
def test_rejections_print_nothing_on_stdout_and_never_echo_secrets(value, reason):
    code, out, err = run(value)
    assert code == 2 and out == ""
    assert reason in err
    assert "pw" not in err.replace("password", "").replace("pooler", "") or "psql" in value  # the secret value itself is never echoed


def test_local_host_allowed_only_with_explicit_test_flag():
    assert run("postgresql://u:pw@localhost:5432/db")[0] == 2
    assert parse("postgresql://u:pw@localhost:5432/db", PG_URI_ALLOW_LOCAL="1")["SRC_PGSSLMODE"] == "prefer"


def test_unset_environment_does_not_matter_and_nothing_is_read_from_it():
    # parser depends only on stdin: with PG* variables unset or poisoned the result is identical
    a = parse("postgresql://u:pw@h.example.com/db")
    b = parse("postgresql://u:pw@h.example.com/db", PGHOST="evil", PGPASSWORD="x", SRC_PGHOST="evil")
    assert a == b and a["SRC_PGHOST"] == "h.example.com"
