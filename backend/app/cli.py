"""Operator commands (run from the backend folder, with backend/.env present):
  python -m app.cli create-admin                  one-time bootstrap of the first Administrator (prompts for a password)
  python -m app.cli check-connection [--full]     prove FastAPI -> Supabase PostgreSQL / Storage works; --full adds the rollback-only
                                                  security tests and a signed-URL upload/download round trip (a tiny test image
                                                  that is deleted again)
  python -m app.cli check-connection --url URL    additionally call a running server's health and readiness endpoints
  python -m app.cli ensure-buckets                create the six private Storage buckets through the Storage API if missing
  python -m app.cli set-initial-password --phone P [--generate-to FILE | --password-stdin] [--temporary]
                                                  one-time: gives a freshly bootstrapped administrator a password (generated into a
                                                  private file that is never printed, or typed at a prompt). Refuses once a password exists.
  python -m app.cli setup-agency --display-name N --owner-name O --admin-phone P
                                                  creates the agency profile with only what you supply (never overwrites)
  python -m app.cli import-catalogue --admin-phone P [--dry-run]
                                                  the 43 SRS Agency products as PENDING (idempotent); the [DEMO] products become INACTIVE.
                                                  --dry-run does everything in a transaction and rolls it back
  python -m app.cli update-catalogue --admin-phone P [--dry-run]
                                                  740ml renames, new Bisleri Rockstar 300ml + six 200ml glass SKUs (PENDING, no prices), deactivates
                                                  Charged by Thums Up 250ml (idempotent; --dry-run rolls back)
  python -m app.cli add-skus --admin-phone P [--dry-run]
                                                  adds Bovonto/Vibro/Maaza 135ml PET Box as PENDING, Piece only, no prices (idempotent)
  python -m app.cli fix-maaza-135 --admin-phone P [--dry-run]
                                                  corrects Maaza 135ml to Tetra Pak, 40 per case, in place (no price touched)
  python -m app.cli price-maaza-135 --admin-phone P [--dry-run]
                                                  one PENDING price row for Maaza 135ml Tetra Pak: piece MRP 7.00 x 40 (case MRP 280); retailer price unset
  python -m app.cli apply-proposed NAME [--dry-run]
                                                  runs alembic/proposed/NAME.up.sql through the backend's owner connection (MIGRATION_DATABASE_URL) in ONE
                                                  transaction and records it in supabase_migrations.schema_migrations; --dry-run rolls everything back
  python -m app.cli seed-demo --admin-phone P     idempotent demonstration data, created as that administrator through the approval workflows
  python -m app.cli import-catalogue --admin-phone P [--dry-run]
                                                  the 43 SRS Agency products as PENDING (idempotent); the [DEMO] products become INACTIVE.
                                                  --dry-run does everything in a transaction and rolls it back
  python -m app.cli export-local-images --manifest FILE [--dry-run] [--force]
                                                  development only: read-only download of the manifest's image objects into LOCAL_IMAGE_DIR, using SUPABASE_URL and
                                                  SUPABASE_SERVICE_ROLE_KEY from YOUR shell (never printed or stored)
  python -m app.cli reset-password --phone P      owner connection: sets a new password (prompted), unlocks the account, ends its sessions
"""
import getpass
import os
import re
import secrets
import sys
import uuid
from pathlib import Path

from sqlalchemy import create_engine, func, select, text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.db import session_factory, set_context
from app.catalogue_import import import_catalogue
from app.catalogue_update import add_skus, correct_maaza_135, set_maaza_135_price, update_catalogue
from app.demo_seed import PENDING_HASH, seed_demo, setup_agency
from app.models import Users
from app.security.passwords import MIN_PASSWORD_LENGTH, PASSWORD_MIN_MESSAGE, hash_password
from app.storage.supabase import BUCKETS, PURPOSES, SupabaseStorage

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"


def _tiny_png() -> bytes:
    """A valid 1x1 PNG, built here so no hand-typed bytes can be wrong. Used only for the optional storage round trip."""
    import struct
    import zlib

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"\x00\xff\xff\xff")) + chunk(b"IEND", b"")


TINY_PNG = _tiny_png()


def create_admin(session: Session, full_name: str, phone: str, email: str | None, password: str, allow_additional: bool = False) -> Users:
    if len(password) < MIN_PASSWORD_LENGTH:
        raise ValueError(PASSWORD_MIN_MESSAGE)
    if not re.fullmatch(r"[0-9+]{8,20}", phone):
        raise ValueError("Phone must be 8-20 digits (optionally starting with +)")
    if not allow_additional and session.scalar(select(func.count()).select_from(Users).where(Users.role == "ADMIN")):
        raise RuntimeError("An administrator already exists. Use the Admin screens to add staff (or --allow-additional).")
    user = Users(full_name=full_name, phone=phone, email=email.lower() if email else None, password_hash=hash_password(password), role="ADMIN")
    session.add(user)
    session.commit()
    return user


def _cmd_create_admin(argv: list[str]) -> int:
    s = get_settings()
    if not s.migration_database_url:
        print("MIGRATION_DATABASE_URL is required: the runtime role is not allowed to create an administrator.")
        return 2
    name = input("Full name: ").strip()
    phone = input("Phone (digits, optional leading +): ").strip()
    email = input("Email (optional): ").strip() or None
    pw = getpass.getpass(f"Password ({MIN_PASSWORD_LENGTH}+ characters): ")
    if pw != getpass.getpass("Repeat password: "):
        print("Passwords do not match")
        return 1
    engine = create_engine(s.migration_database_url, pool_pre_ping=True)
    with Session(engine) as session:
        try:
            create_admin(session, name, phone, email, pw, allow_additional="--allow-additional" in argv)
        except (ValueError, RuntimeError) as e:
            print(f"Not created: {e}")
            return 1
    print("Administrator created. Sign in with your phone (or email) and password.")
    return 0


def _phone(value: str) -> str:
    return re.sub(r"[\s-]", "", value.strip())  # the same normalisation the sign-in uses


def set_initial_password(db: Session, phone: str, password: str, must_change: bool = False) -> bool:
    """One-time: replaces the bootstrap placeholder of an ADMIN account with an Argon2id hash. Only works while the placeholder is still there,
    so it cannot be used to change an existing password. Runs through the restricted runtime role with the same 'auth' context sign-in uses."""
    db.info.update(auth=True)
    row = db.execute(text("update users set password_hash = :h, must_change_password = :m, password_changed_at = case when :m then null else now() end "
                          "where phone = :p and role = 'ADMIN' and password_hash = :ph returning id"),
                     {"h": hash_password(password), "m": must_change, "p": phone, "ph": PENDING_HASH}).first()
    db.commit()
    return row is not None


def reset_password(session: Session, phone: str, password: str) -> bool:
    """Owner connection. Sets a new password, clears any lock-out and ends every session of that account."""
    if len(password) < MIN_PASSWORD_LENGTH:
        raise ValueError(PASSWORD_MIN_MESSAGE)
    row = session.execute(text("update users set password_hash = :h, failed_login_count = 0, locked_until = null where phone = :p returning id"),
                          {"h": hash_password(password), "p": phone}).first()
    if row:
        session.execute(text("update refresh_tokens set revoked_at = now() where user_id = :u and revoked_at is null"), {"u": row[0]})
    session.commit()
    return row is not None


def _admin_session(phone: str):
    """A runtime-role session acting as the ADMIN with this phone, set up the same way a signed-in request is."""
    db = session_factory()()
    db.info.update(auth=True)
    row = db.execute(text("select id from users where phone = :p and role = 'ADMIN' and status = 'ACTIVE'"), {"p": phone}).first()
    if row is None:
        db.close()
        raise RuntimeError("There is no active administrator with that phone number")
    set_context(db, user_id=row[0], role="ADMIN")
    return db, row[0]


def _arg(argv: list[str], name: str, required: bool = True) -> str | None:
    if name in argv:
        return argv[argv.index(name) + 1]
    if required:
        raise SystemExit(f"Missing {name}")
    return None


def _cmd_set_initial_password(argv: list[str]) -> int:
    phone, target = _phone(_arg(argv, "--phone")), _arg(argv, "--generate-to", required=False)
    temporary = "--temporary" in argv  # a password somebody else chose: the person MUST change it at first sign-in
    created: Path | None = None
    if target:
        path = Path(target).expanduser()
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        password = secrets.token_urlsafe(18)  # 24 characters, about 144 bits
        try:
            fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)  # private to you; refuses to overwrite an existing file
        except FileExistsError:
            print(f"{path} already exists. Move it away first (it may hold a password you still need).")
            return 1
        with os.fdopen(fd, "w") as f:
            f.write(password + "\n")
        created = path
    elif "--password-stdin" in argv:
        password = sys.stdin.read().rstrip("\r\n")  # never a command-line argument, so it cannot appear in a process list or shell history
    else:
        password = getpass.getpass(f"New password ({MIN_PASSWORD_LENGTH}+ characters): ")
        if password != getpass.getpass("Repeat password: "):
            print("The passwords do not match.")
            return 1
    if len(password) < MIN_PASSWORD_LENGTH:
        print(PASSWORD_MIN_MESSAGE)
        if created:
            created.unlink(missing_ok=True)
        return 1
    db = session_factory()()
    try:
        done = set_initial_password(db, phone, password, must_change=temporary)
    finally:
        db.close()
    if not done:
        if created:
            created.unlink(missing_ok=True)  # nothing was set, so the file would be misleading
        print("Not changed: that administrator does not exist or already has a password. Use reset-password (owner connection) to change one.")
        return 1
    print("Password set (Argon2id)." + (" The person must change it at first sign-in." if temporary else "")
          + (f" It was written to {created} (permissions 600) and is not shown here." if created else ""))
    return 0


def _cmd_reset_password(argv: list[str]) -> int:
    s = get_settings()
    if not s.migration_database_url:
        print("MIGRATION_DATABASE_URL (the owner connection) is required.")
        return 2
    phone = _phone(_arg(argv, "--phone"))
    pw = getpass.getpass(f"New password ({MIN_PASSWORD_LENGTH}+ characters): ")
    if pw != getpass.getpass("Repeat password: "):
        print("Passwords do not match")
        return 1
    with Session(create_engine(s.migration_database_url, pool_pre_ping=True)) as session:
        try:
            ok = reset_password(session, phone, pw)
        except ValueError as e:
            print(e)
            return 1
    print("Password changed, the account is unlocked and its sessions are ended." if ok else "No account with that phone number.")
    return 0 if ok else 1


def _cmd_setup_agency(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        created = setup_agency(db, admin, _arg(argv, "--display-name"), _arg(argv, "--owner-name"))
        db.commit()
    finally:
        db.close()
    print("Agency profile created. Address, city, state, postal code, phone, e-mail, GSTIN and legal name are left empty for you to fill in." if created else "The agency profile already exists and was left unchanged.")
    return 0


def _cmd_seed_demo(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        counts = seed_demo(db, admin)
        db.commit()
    finally:
        db.close()
    for k, v in counts.items():
        print(f"{k:28s} {v}")
    return 0


def _cmd_import_catalogue(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        report = import_catalogue(db, admin)
        if "--dry-run" in argv:
            db.rollback()
        else:
            db.commit()
    finally:
        db.close()
    print("DRY RUN (rolled back)" if "--dry-run" in argv else "COMMITTED")
    for k, v in report.items():
        print(f"{k:28s} {v}")
    return 0


def _cmd_fix_maaza_135(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        report = correct_maaza_135(db, admin)
        if "--dry-run" in argv:
            db.rollback()
        else:
            db.commit()
    finally:
        db.close()
    print("DRY RUN (rolled back)" if "--dry-run" in argv else "COMMITTED")
    for k, v in report.items():
        print(f"{k:28s} {v}")
    return 0


def _cmd_price_maaza_135(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        report = set_maaza_135_price(db, admin)
        for row in db.execute(text("select p.product_code, p.status::text, x.piece_mrp, x.pieces_per_case, x.full_case_price, x.piece_price, x.approval_status::text "
                                   "from product_prices x join products p on p.id = x.product_id where p.product_code = 'MAZ-MANGO-135ML-TETRAPAK'")).all():
            print("price row (in this transaction):", tuple(str(v) for v in row))
        if "--dry-run" in argv:
            db.rollback()
        else:
            db.commit()
    finally:
        db.close()
    print("DRY RUN (rolled back)" if "--dry-run" in argv else "COMMITTED")
    for k, v in report.items():
        print(f"{k:28s} {v}")
    return 0


def _cmd_add_skus(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        report = add_skus(db, admin)
        if "--dry-run" in argv:
            db.rollback()
        else:
            db.commit()
    finally:
        db.close()
    print("DRY RUN (rolled back)" if "--dry-run" in argv else "COMMITTED")
    for k, v in report.items():
        print(f"{k:28s} {v}")
    return 0


def _cmd_update_catalogue(argv: list[str]) -> int:
    db, admin = _admin_session(_phone(_arg(argv, "--admin-phone")))
    try:
        report = update_catalogue(db, admin)
        if "--dry-run" in argv:
            db.rollback()
        else:
            db.commit()
    finally:
        db.close()
    print("DRY RUN (rolled back)" if "--dry-run" in argv else "COMMITTED")
    for k, v in report.items():
        print(f"{k:28s} {v}")
    return 0


def _cmd_apply_proposed(argv: list[str]) -> int:
    names = [a for a in argv[2:] if not a.startswith("--")]
    if len(names) != 1 or not re.fullmatch(r"[0-9]{4}_[a-z0-9_]+", names[0]):
        print("usage: python -m app.cli apply-proposed NAME [--dry-run]   (e.g. 0019_customer_features)", file=sys.stderr)
        return 2
    name, dry = names[0], "--dry-run" in argv
    path = Path(__file__).resolve().parents[1] / "alembic" / "proposed" / f"{name}.up.sql"
    if not path.is_file():
        print(f"{path} not found", file=sys.stderr)
        return 2
    s = get_settings()
    if not s.migration_database_url:
        print("MIGRATION_DATABASE_URL is not set in backend/.env", file=sys.stderr)
        return 2
    sql = path.read_text(encoding="utf-8")
    label = f"inaivo_{name}" if name[:4] <= "0006" else name
    engine = create_engine(s.migration_database_url, pool_pre_ping=True)
    with engine.connect() as conn:
        done = conn.execute(text("select 1 from supabase_migrations.schema_migrations where name = :n"), {"n": label}).first()
        if done:
            print(f"{label} is already recorded as applied; nothing to do")
            return 0
        raw = conn.connection.dbapi_connection
        try:
            raw.cursor().execute(sql)
            version = conn.execute(text("select to_char(now() at time zone 'utc', 'YYYYMMDDHH24MISS')")).scalar_one()
            conn.execute(text("insert into supabase_migrations.schema_migrations (version, name, statements) values (:v, :n, array[:s])"), {"v": version, "n": label, "s": sql})
            if dry:
                conn.rollback()
                print(f"DRY RUN: {label} ran cleanly and was rolled back")
            else:
                conn.commit()
                print(f"APPLIED {label} (version {version})")
        except Exception as e:  # noqa: BLE001 - report and leave nothing half-applied
            conn.rollback()
            print(f"FAILED, rolled back: {str(e).strip().splitlines()[0][:300]}", file=sys.stderr)
            return 1
    return 0


def run_rollback_script(engine, filename: str, marker: str) -> tuple[bool, str]:
    """Run a verification script whose last statement aborts the transaction on purpose, so nothing is ever stored.
    Success is an error message starting with `marker` that contains no failure flag."""
    raw = engine.raw_connection()
    message = ""
    try:
        try:
            raw.cursor().execute((SCRIPTS / filename).read_text(encoding="utf-8"))
        except Exception as e:  # noqa: BLE001 - the abort is the expected outcome
            message = str(e)
    finally:
        raw.rollback()
        raw.close()
    found = marker in message
    flaws = [f for f in ("(BAD)", "ALLOWED", "ABORTED", "cannot grant") if f in message]
    detail = message.split(marker, 1)[1].strip().splitlines()[0][:300] if found else (message.strip().splitlines() or ["no result"])[0][:200]
    return found and not flaws, (detail if found else detail) + (f" [{', '.join(flaws)}]" if flaws else "")


def _expect_refused(engine, sql: str) -> bool:
    with engine.connect() as c:
        try:
            c.execute(text(sql))
            return False
        except DBAPIError:
            return True
        finally:
            c.rollback()


def check_connection(full: bool = False, storage: SupabaseStorage | None = None, base_url: str | None = None) -> list[tuple[str, str, str]]:
    """Returns (check, PASS|FAIL|SKIP, detail). Nothing is stored: write tests are rolled back; the optional storage round trip deletes its object."""
    s = get_settings()
    out: list[tuple[str, str, str]] = []

    def add(name: str, ok: bool | None, detail: str = "") -> None:
        out.append((name, "SKIP" if ok is None else ("PASS" if ok else "FAIL"), detail))

    engine = create_engine(s.database_url, pool_pre_ping=True, connect_args={"connect_timeout": s.db_connect_timeout, "prepare_threshold": None})
    runtime_user = None
    try:
        with engine.connect() as c:
            db, runtime_user, ver = c.execute(text("select current_database(), current_user, current_setting('server_version')")).one()
            add("PostgreSQL connection (runtime role)", True, f"database={db} user={runtime_user} postgres={ver}")
            su, byp, cr, cdb = c.execute(text("select rolsuper, rolbypassrls, rolcreaterole, rolcreatedb from pg_roles where rolname = current_user")).one()
            add("runtime role is restricted", not (su or byp or cr or cdb), f"superuser={su} bypassrls={byp} createrole={cr} createdb={cdb}")
            tables = c.execute(text("select count(*) from pg_tables where schemaname = 'public' and tablename <> 'alembic_version'")).scalar()
            missing = c.execute(text("select count(*) from pg_tables where schemaname = 'public' and tablename <> 'alembic_version' and not rowsecurity")).scalar()
            add("schema installed", tables >= 60, f"{tables} tables")
            add("row-level security on every table", missing == 0, f"{missing} tables without RLS")
            for role in ("anon", "authenticated"):
                if c.execute(text("select 1 from pg_roles where rolname = :r"), {"r": role}).first():
                    n = c.execute(text("select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind in ('r','v') "
                                       "and has_table_privilege(:r, c.oid, 'select,insert,update,delete')"), {"r": role}).scalar()
                    f = c.execute(text("select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname <> 'rls_auto_enable' "
                                       "and has_function_privilege(:r, p.oid, 'execute')"), {"r": role}).scalar()
                    add(f"no public Data API access for {role}", n == 0 and f == 0, f"{n} tables, {f} functions reachable")
            c.rollback()
        add("runtime role cannot run DDL", all(_expect_refused(engine, q) for q in (
            "create table public.zz_inaivo_probe (i int)", "alter table public.users add column zz_probe int", "drop table public.users", "create schema zz_inaivo_probe")),
            "CREATE, ALTER, DROP and CREATE SCHEMA are all refused")
        add("runtime role cannot read migration bookkeeping", _expect_refused(engine, "select 1 from public.alembic_version"), "alembic_version is not readable")
        with Session(engine) as db:  # write path, rolled back
            new_id = uuid.uuid4()  # client-side id: the runtime role may write audit rows but not read them back
            db.execute(text("select set_config('app.auth', 'on', true)"))
            db.execute(text("insert into audit_logs (id, action, entity_type) values (:i, 'connection_check', 'system')"), {"i": new_id})
            db.rollback()
        with Session(engine) as db2:
            db2.execute(text("select set_config('app.role', 'ADMIN', true)"))
            left = db2.execute(text("select count(*) from audit_logs where id = :i"), {"i": new_id}).scalar()
        add("runtime write path (rolled back, nothing stored)", left == 0, "insert accepted, then rolled back")
    except Exception as e:  # noqa: BLE001
        add("PostgreSQL connection (runtime role)", False, f"{type(e).__name__}: {str(e)[:200]}")

    owner_engine = None
    if s.migration_database_url:
        try:
            from alembic.config import Config
            from alembic.script import ScriptDirectory

            head = ScriptDirectory.from_config(Config(str(Path(__file__).resolve().parents[1] / "alembic.ini"))).get_current_head()
            owner_engine = create_engine(s.migration_database_url, pool_pre_ping=True)
            with owner_engine.connect() as c:
                cur = c.execute(text("select version_num from alembic_version")).scalar()
                migration_user = c.execute(text("select current_user")).scalar()
            add("migrations at head (owner connection)", cur == head, f"database={cur} code={head}")
            add("migration role differs from runtime role", migration_user != runtime_user, f"migration={migration_user} runtime={runtime_user}")
        except Exception as e:  # noqa: BLE001
            add("migrations at head (owner connection)", False, f"{type(e).__name__}: {str(e)[:200]}")
    else:
        add("migrations at head (owner connection)", None, "MIGRATION_DATABASE_URL not set")

    if full:
        if owner_engine is None:
            add("RLS enforcement per role (rollback-only)", None, "needs MIGRATION_DATABASE_URL")
            add("stock, wallet and approval invariants (rollback-only)", None, "needs MIGRATION_DATABASE_URL")
        else:
            ok, detail = run_rollback_script(owner_engine, "verify_rls_rollback.sql", "RLS_OK:")
            add("RLS enforcement per role (rollback-only)", ok, detail)
            ok, detail = run_rollback_script(owner_engine, "verify_rollback.sql", "VERIFY_OK:")
            add("stock, wallet and approval invariants (rollback-only)", ok, detail)

    if storage is not None or (s.supabase_url and s.supabase_service_role_key):
        try:
            st = storage or SupabaseStorage()
            key_kind = "new-format key (apikey header only)" if "authorization" not in {h.lower() for h in st._headers} else "legacy JWT key (apikey + Bearer)"
            found = {b["id"]: b for b in st.list_buckets()}
            miss = sorted(set(BUCKETS) - set(found))
            pub = sorted(b for b in BUCKETS if found.get(b, {}).get("public"))
            add("Supabase Storage reachable, six buckets exist", not miss, f"{key_kind}; " + (f"missing: {miss}" if miss else "all present"))
            add("all buckets private", not pub, f"public: {pub}" if pub else "all private")
            st.signed_upload_url("agency-assets", "connection-check/probe.png")
            add("signed upload URL creation", True, "no object created")
            if full:
                path = f"connection-check/{uuid.uuid4().hex}.png"
                try:
                    up = st.signed_upload_url("agency-assets", path)
                    code = st.put_signed(up["upload_url"], TINY_PNG, "image/png")
                    info = st.object_info("agency-assets", path)
                    add("signed upload accepted and object visible", code in (200, 201) and bool(info) and info.get("size") == len(TINY_PNG),
                        f"PUT status {code}; storage reports {info and {k: info[k] for k in ('size', 'content_type')}}")
                    url = st.signed_download_url("agency-assets", path)
                    got = st.get_signed(url)
                    add("signed download returns the uploaded bytes", got.status_code == 200 and got.content == TINY_PNG, f"GET status {got.status_code}")
                    bad = st.get_signed(url.split("token=")[0] + "token=tampered" + (url.split("token=")[1][:0]))
                    add("a tampered signed URL is refused", bad.status_code in (400, 401, 403), f"GET status {bad.status_code}")
                finally:
                    st.delete("agency-assets", path)
                gone = st.object_info("agency-assets", path) is None
                add("test object removed again", gone, "nothing left in storage" if gone else f"DELETE FAILED: remove agency-assets/{path} by hand")
        except Exception as e:  # noqa: BLE001
            add("Supabase Storage", False, f"{type(e).__name__}: {str(getattr(e, 'detail', e))[:200]}")
    else:
        add("Supabase Storage", None, "SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY not set")

    try:
        if base_url:
            import httpx

            h, r = (httpx.get(base_url.rstrip("/") + p, timeout=10) for p in ("/api/v1/health", "/api/v1/health/ready"))
            where = base_url
        else:
            from fastapi.testclient import TestClient

            from app.main import create_app

            with TestClient(create_app()) as tc:
                h, r = tc.get("/api/v1/health"), tc.get("/api/v1/health/ready")
            where = "in-process"
        add("FastAPI health endpoint", h.status_code == 200 and h.json().get("status") == "ok", f"{where}: HTTP {h.status_code}")
        add("FastAPI readiness endpoint", r.status_code == 200 and r.json().get("status") == "ready", f"{where}: HTTP {r.status_code} {r.json().get('checks', '')}")
    except Exception as e:  # noqa: BLE001
        add("FastAPI health / readiness", False, f"{type(e).__name__}: {str(e)[:200]}")
    return out


def _cmd_link_local_images(argv: list[str]) -> int:
    """Development only: link images exported by hand into LOCAL_IMAGE_DIR (outside the repo) to local products, users and the agency logo."""
    try:
        from app.local_images import link_images, load_manifest
    except ModuleNotFoundError:   # development-only module: not shipped with the deployed application
        print("link-local-images needs the development-only module app.local_images, which is not part of this build. Nothing was done.")
        return 2
    from app.storage.local_files import enabled

    if not enabled():
        print("LOCAL_IMAGE_DIR is not set (or ENV is production). This command is for localhost development only.")
        return 2
    phone, manifest = _phone(_arg(argv, "--admin-phone")), Path(_arg(argv, "--manifest")).expanduser()
    avatar_map = {}
    for i, a in enumerate(argv):
        if a == "--avatar-map":
            prod, _, local = argv[i + 1].partition("=")
            avatar_map[prod.strip()] = _phone(local)
    db, admin_id = _admin_session(phone)
    try:
        rep = link_images(db, admin_id, load_manifest(manifest), avatar_map)
        if "--dry-run" in argv:
            db.rollback()
        else:
            db.commit()
    finally:
        db.close()
    print(f"{'Would link' if '--dry-run' in argv else 'Linked'} {len(rep.linked)} image(s); skipped {len(rep.skipped)}.")
    for label, why in rep.skipped:
        print(f"  skipped {label}: {why}")
    return 0


def _cmd_export_local_images(argv: list[str]) -> int:
    """Development only: download exactly the objects listed in the manifest from the authorised Supabase project into LOCAL_IMAGE_DIR (outside the repo).
    READ-ONLY: one authenticated GET per listed object, nothing is written to Supabase. The service key is read from YOUR shell (SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY),
    is never printed, logged or stored, and is not read from backend/.env. Only the three image buckets in the manifest are touched; every file must really be a PNG/JPEG/WebP."""
    import httpx

    try:
        from app.local_images import ENTITY_BUCKET, load_manifest
    except ModuleNotFoundError:   # development-only module: not shipped with the deployed application
        print("export-local-images needs the development-only module app.local_images, which is not part of this build. Nothing was done.")
        return 2
    from app.storage.local_files import enabled
    from app.storage.supabase import sniff_image

    if not enabled():
        print("LOCAL_IMAGE_DIR is not set (or ENV is production). This command is for localhost development only.")
        return 2
    url, key = (os.environ.get("SUPABASE_URL") or "").rstrip("/"), os.environ.get("SUPABASE_SERVICE_ROLE_KEY") or ""
    if not url.startswith("https://") or not key:
        print("Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in this terminal first (export them; do not put them in a file). Nothing was downloaded.")
        return 2
    from urllib.parse import quote, urlsplit
    host = urlsplit(url).hostname or ""
    if not host.endswith(".supabase.co") or urlsplit(url).path not in ("", "/"):   # the key is only ever sent to a Supabase project host, never to any other address
        print("SUPABASE_URL must be the project URL https://<project-ref>.supabase.co. Nothing was downloaded.")
        return 2
    root, manifest = Path(get_settings().local_image_dir or "").resolve(), Path(_arg(argv, "--manifest")).expanduser()
    done = skipped = failed = 0
    with httpx.Client(timeout=30.0, follow_redirects=False, headers={"Authorization": f"Bearer {key}", "apikey": key}) as client:
        for it in load_manifest(manifest):
            bucket, path = it.get("bucket"), it.get("path")
            if bucket not in set(ENTITY_BUCKET.values()) or not path or ".." in str(path).split("/") or str(path).startswith("/"):
                print(f"  skipped {bucket}/{path}: not an allowed image object")
                skipped += 1
                continue
            target = (root / bucket / path).resolve()
            if root not in target.parents:
                print(f"  skipped {bucket}/{path}: outside the image folder")
                skipped += 1
                continue
            if target.exists() and "--force" not in argv:
                skipped += 1
                continue
            if "--dry-run" in argv:
                print(f"  would download {bucket}/{path}")
                continue
            try:
                r = client.get(f"{url}/storage/v1/object/authenticated/{quote(str(bucket))}/{quote(str(path), safe='/')}")
            except httpx.HTTPError:
                print(f"  failed {bucket}/{path}: storage not reachable")
                failed += 1
                continue
            data = r.content
            if r.status_code != 200 or not data or len(data) > 5_000_000 or sniff_image(data) is None:
                print(f"  failed {bucket}/{path}: HTTP {r.status_code}, or not a real image")
                failed += 1
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            done += 1
    print(f"Downloaded {done}; already present or skipped {skipped}; failed {failed}.")
    return 0 if not failed else 1


def main(argv: list[str]) -> int:
    cmd = argv[1] if len(argv) > 1 else ""
    if cmd == "create-admin":
        return _cmd_create_admin(argv)
    if cmd == "check-connection":
        url = argv[argv.index("--url") + 1] if "--url" in argv else None
        results = check_connection(full="--full" in argv, base_url=url)
        for name, status, detail in results:
            print(f"[{status}] {name}" + (f" - {detail}" if detail else ""))
        bad = [r for r in results if r[1] == "FAIL"]
        print(f"\n{len(results) - len(bad)} of {len(results)} checks passed or skipped; {len(bad)} failed." + ("" if "--full" in argv else "  (Run with --full for the rollback-only security tests and the signed-URL round trip.)"))
        return 1 if bad else 0
    if cmd == "set-initial-password":
        return _cmd_set_initial_password(argv)
    if cmd == "reset-password":
        return _cmd_reset_password(argv)
    if cmd == "setup-agency":
        return _cmd_setup_agency(argv)
    if cmd == "apply-proposed":
        return _cmd_apply_proposed(argv)
    if cmd == "price-maaza-135":
        return _cmd_price_maaza_135(argv)
    if cmd == "fix-maaza-135":
        return _cmd_fix_maaza_135(argv)
    if cmd == "add-skus":
        return _cmd_add_skus(argv)
    if cmd == "update-catalogue":
        return _cmd_update_catalogue(argv)
    if cmd == "import-catalogue":
        return _cmd_import_catalogue(argv)
    if cmd == "seed-demo":
        return _cmd_seed_demo(argv)
    if cmd == "link-local-images":
        return _cmd_link_local_images(argv)
    if cmd == "export-local-images":
        return _cmd_export_local_images(argv)
    if cmd == "ensure-buckets":
        st = SupabaseStorage()
        for rule in {r.bucket: r for r in PURPOSES.values()}.values():
            print(f"{rule.bucket}: {st.ensure_bucket(rule)}")
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
