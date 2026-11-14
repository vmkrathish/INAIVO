import httpx
import pytest
from alembic import command

from app.cli import check_connection
from app.core.config import Settings, db_role, get_settings, normalise_db_url
from app.storage.supabase import SupabaseStorage
from tests.conftest import _alembic, osql
from tests.fake_storage import Fake

OWNER_URL = "postgresql://postgres.abcdefgh:pw@pooler.example.com:5432/postgres"
APP_URL = "postgresql://inaivo_app.abcdefgh:pw@pooler.example.com:6543/postgres"
S = dict(jwt_secret="x" * 40)


def test_supabase_connection_strings_are_accepted_as_shown_in_the_dashboard():
    s = Settings(database_url=APP_URL, migration_database_url=OWNER_URL, supabase_url="https://abcdefgh.supabase.co/", **S)
    assert s.database_url.startswith("postgresql+psycopg://inaivo_app.abcdefgh:") and s.migration_database_url.startswith("postgresql+psycopg://postgres.abcdefgh:")
    assert s.supabase_url == "https://abcdefgh.supabase.co"
    assert normalise_db_url("postgres://a:b@h/d") == "postgresql+psycopg://a:b@h/d" and db_role(APP_URL) == "inaivo_app"


def test_the_runtime_connection_can_never_be_an_owner_and_the_migration_connection_can_never_be_the_runtime_role():
    for owner_like in ("postgres.abcdefgh", "postgres", "supabase_admin", "service_role.x", "inaivo_owner"):
        with pytest.raises(ValueError, match="restricted runtime role"):
            Settings(database_url=f"postgresql://{owner_like}:pw@h/db", **S)
    with pytest.raises(ValueError, match="never inaivo_app"):
        Settings(database_url=APP_URL, migration_database_url=APP_URL.replace(":6543", ":5432"), **S)
    same = APP_URL.replace(":6543", ":5432")
    with pytest.raises(ValueError):  # the same connection for both is refused (by the owner-role rule, and by an explicit identical-URL rule)
        Settings(database_url=same, migration_database_url=same, **S)
    with pytest.raises(ValueError, match="https project URL"):
        Settings(database_url=APP_URL, supabase_url="http://evil.example", **S)


def test_alembic_uses_only_the_owner_connection(monkeypatch, tmp_path):
    cfg = _alembic()
    monkeypatch.setenv("MIGRATION_DATABASE_URL", "postgresql://inaivo_app.abcdefgh:pw@localhost/db")
    with pytest.raises(SystemExit, match="never the runtime role"):
        command.current(cfg)
    monkeypatch.delenv("MIGRATION_DATABASE_URL")
    monkeypatch.chdir(tmp_path)  # no .env here
    with pytest.raises(SystemExit, match="never use DATABASE_URL"):
        command.current(cfg)  # DATABASE_URL is set in this process and is deliberately not used


def test_the_live_migration_state_is_the_head_of_the_chain():
    from alembic.script import ScriptDirectory

    head = ScriptDirectory.from_config(_alembic()).get_current_head()
    assert head == "0010"  # 0007-0009 are proposed, not in the chain
    assert osql("select version_num from alembic_version")[0][0] == head


@pytest.mark.parametrize("key,expected", [("sb_" "secret_not_a_real_key", {"apikey"}), ("eyJhbGciOiJIUzI1NiJ9.legacy.jwt", {"apikey", "authorization"})])
def test_new_format_keys_are_sent_only_in_the_apikey_header(monkeypatch, key, expected):
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", key)
    get_settings.cache_clear()
    try:
        st = SupabaseStorage(client=httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(200, json=[]))))
        assert {h.lower() for h in st._headers} == expected
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()


def test_connection_check_runs_every_check_and_passes_without_storage(monkeypatch):
    before = osql("select count(*) from audit_logs")[0][0]
    monkeypatch.setenv("SUPABASE_URL", "")
    get_settings.cache_clear()
    try:
        results = {name: (status, detail) for name, status, detail in check_connection()}
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()
    assert {n: s for n, (s, _) in results.items() if s == "FAIL"} == {}, results
    for name in ("PostgreSQL connection (runtime role)", "runtime role is restricted", "runtime role cannot run DDL", "runtime role cannot read migration bookkeeping",
                 "row-level security on every table", "runtime write path (rolled back, nothing stored)", "migrations at head (owner connection)",
                 "migration role differs from runtime role", "FastAPI health endpoint", "FastAPI readiness endpoint"):
        assert results[name][0] == "PASS", (name, results[name])
    assert results["Supabase Storage"][0] == "SKIP"
    assert osql("select count(*) from audit_logs")[0][0] == before


def test_full_connection_check_covers_rls_invariants_and_a_signed_url_round_trip(world):
    fake = Fake()
    results = {name: (status, detail) for name, status, detail in check_connection(full=True, storage=fake.storage)}
    rls = results["RLS enforcement per role (rollback-only)"]
    if "cannot grant" in rls[1]:
        pytest.skip("this local database role cannot switch to inaivo_app (grant inaivo_app to inaivo_owner with set true); it works on Supabase")
    assert {n: s for n, (s, _) in results.items() if s == "FAIL"} == {}, results
    for name in ("RLS enforcement per role (rollback-only)", "stock, wallet and approval invariants (rollback-only)", "Supabase Storage reachable, six buckets exist",
                 "all buckets private", "signed upload URL creation", "signed upload accepted and object visible", "signed download returns the uploaded bytes",
                 "a tampered signed URL is refused", "test object removed again"):
        assert results[name][0] == "PASS", (name, results[name])
    assert fake.objects == {} and fake.data == {}  # the round trip deleted its test object
    assert osql("select count(*) from users where full_name like 'V %' or full_name like 'Verify %'")[0][0] == 0  # the rollback-only scripts left nothing


def test_connection_check_reports_a_missing_or_public_bucket():
    fake = Fake(buckets={"agency-assets": {"id": "agency-assets", "name": "agency-assets", "public": True}})
    res = {n: s for n, s, _ in check_connection(storage=fake.storage)}
    assert res["Supabase Storage reachable, six buckets exist"] == "FAIL" and res["all buckets private"] == "FAIL"
