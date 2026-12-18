"""Signed database identity (ID1 phase A / ID2 phase B). Every check here runs as the REAL runtime role (inaivo_app) on the REAL database, never through a mock.

What is being proven: a session that can run arbitrary SQL as inaivo_app can no longer become ADMIN, OFFICE_STAFF, SALESMAN or another user by writing app.role / app.user_id /
app.auth / app.worker, and cannot reuse, extend or alter a context the backend signed. The harness mode decides what a forged setting means:
strict (default)  - ID1 + ID2: forged settings are ignored; only a valid signed context is an identity.
compat            - ID1 only, backend signs: a PRESENT invalid context is refused; settings alone are still honoured (phase A, documented below).
compat-unsigned   - ID1 only and the backend still sends the old settings (an old backend against the new database): everything keeps working.
off               - no ID migration (the original behaviour); only the tests that do not need the migration run."""
import time
import uuid

import pytest
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError

from app.core.db import engine as app_engine
from app.security import identity
from tests.conftest import IDENTITY_MODE, TEST_IDENTITY_KEY, app_conn, osql, owner_ctx_conn, run, set_identity

needs_id = pytest.mark.skipif(IDENTITY_MODE == "off", reason="ID1 is not installed in this harness mode")
strict_only = pytest.mark.skipif(IDENTITY_MODE != "strict", reason="phase B only")
signed_modes = pytest.mark.skipif(IDENTITY_MODE not in ("strict", "compat"), reason="the backend signs only in strict and compat")
KEY = identity.parse_key(TEST_IDENTITY_KEY, 1, 20)
ANON = (None, None, False, False)


def ident(c):
    r = c.exec_driver_sql("select app_role(), app_user_id()::text, app_flag('auth'), app_flag('worker')").one()
    return tuple(r)


def forge(c, role="ADMIN", user=None, auth=True, worker=True):
    c.exec_driver_sql("select set_config('app.role', %s, true), set_config('app.user_id', %s, true), set_config('app.auth', %s, true), set_config('app.worker', %s, true)",
                      (role, str(user or uuid.uuid4()), "on" if auth else "", "on" if worker else ""))


def put(c, ctx):
    """Only sets the setting: what a forger who can run raw SQL can do. The nonce is NOT claimed."""
    c.exec_driver_sql("select set_config('app.ctx', %s, true)", (ctx,))


def claimed(c, ctx):
    """What the backend does: sets the setting and claims the nonce for this transaction in the same statement."""
    c.exec_driver_sql("select set_config('app.ctx', %s, true), identity_claim(%s)", (ctx, ctx))


# ---- 1. a signed identity is what the backend says it is -----------------------------------------------------------------------------------------------------------

@signed_modes
@pytest.mark.parametrize("role,who", [("ADMIN", "admin"), ("OFFICE_STAFF", "office"), ("SALESMAN", "salesman"), ("CUSTOMER", "cust_user1")])
def test_a_signed_context_resolves_to_exactly_that_user_and_role(world, role, who):
    uid = getattr(world, who)
    with app_conn(user_id=uid, role=role) as c:
        assert ident(c) == (role, str(uid), False, False)


@signed_modes
def test_the_auth_and_worker_flags_are_part_of_what_is_signed(world):
    with app_conn(auth=True) as c:
        assert ident(c) == (None, None, True, False)
    with app_conn(worker=True) as c:
        assert ident(c) == (None, None, False, True)
    with app_conn() as c:
        assert ident(c) == ANON


# ---- 2. forging the old settings -----------------------------------------------------------------------------------------------------------------------------------

@strict_only
def test_forged_settings_alone_are_anonymous_in_strict_mode(world):
    with app_engine().connect() as c:
        forge(c, "ADMIN", world.admin)
        assert ident(c) == ANON
        assert c.exec_driver_sql("select count(*) from users").scalar() == 0                    # row-level security sees nobody
        assert c.exec_driver_sql("select count(*) from payments").scalar() == 0
        assert c.exec_driver_sql("select count(*) from audit_logs").scalar() == 0


@strict_only
@pytest.mark.parametrize("role", ["ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"])
def test_forging_every_role_and_a_real_user_id_gives_nothing(world, role):
    with app_engine().connect() as c:
        forge(c, role, world.admin, auth=False, worker=False)
        assert ident(c) == ANON
        assert c.exec_driver_sql("select count(*) from customers").scalar() == 0
        assert c.exec_driver_sql("select count(*) from invoices").scalar() == 0


@strict_only
def test_forged_settings_do_not_override_or_extend_a_valid_signed_identity(world):
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        forge(c, "ADMIN", world.admin)
        assert ident(c) == ("CUSTOMER", str(world.cust_user1), False, False)                  # the settings are ignored, the signed identity stands
        assert c.exec_driver_sql("select count(*) from users").scalar() <= 1                    # a customer sees at most themselves


@signed_modes
def test_an_invalid_context_is_never_downgraded_to_the_old_settings_even_in_phase_A(world):
    with app_engine().connect() as c:
        forge(c, "ADMIN", world.admin)
        good = identity.issue(KEY, user_id=world.cust_user1, role="CUSTOMER")
        put(c, good[:-1] + ("0" if good[-1] != "0" else "1"))                                   # one character of the signature changed
        assert ident(c) == ANON


@pytest.mark.skipif(IDENTITY_MODE not in ("compat", "compat-unsigned"), reason="documents phase A only")
def test_phase_A_still_honours_the_old_settings_when_no_context_is_sent_which_is_why_phase_B_exists(world):
    with app_engine().connect() as c:
        forge(c, "ADMIN", world.admin)
        assert ident(c)[0] == "ADMIN"
        assert c.exec_driver_sql("select count(*) from users").scalar() > 0


# ---- 3. tampering, expiry, wrong key, replay -----------------------------------------------------------------------------------------------------------------------

@signed_modes
@pytest.mark.parametrize("field,value", [(1, "99"), (2, "00000000-0000-4000-8000-000000000001"), (3, "ADMIN"), (4, "1"), (5, "1"), (6, "99999999999")])
def test_changing_any_signed_field_without_the_key_is_refused(world, field, value):
    with app_conn() as c:
        parts = identity.issue(KEY, user_id=world.cust_user1, role="CUSTOMER").split(".")
        if parts[field] == value:
            value = value + "0"
        parts[field] = value
        put(c, ".".join(parts))
        assert ident(c) == ANON


@signed_modes
def test_an_expired_context_is_refused_and_so_is_one_with_an_absurd_lifetime(world):
    with app_conn() as c:
        put(c, identity.issue(KEY, user_id=world.admin, role="ADMIN", now=time.time() - 60))      # expired 40 seconds ago
        assert ident(c) == ANON
        put(c, identity.issue(identity.SigningKey(1, bytes.fromhex(TEST_IDENTITY_KEY), 3600), user_id=world.admin, role="ADMIN"))   # signed correctly, valid for an hour
        assert ident(c) == ANON


@signed_modes
def test_a_context_signed_with_another_key_or_an_unknown_or_revoked_key_id_is_refused(world):
    other = identity.SigningKey(1, bytes.fromhex("11" * 32), 20)
    with app_conn() as c:
        put(c, identity.issue(other, user_id=world.admin, role="ADMIN"))
        assert ident(c) == ANON                                                                 # right key id, wrong key
        put(c, identity.issue(identity.SigningKey(4242, bytes.fromhex(TEST_IDENTITY_KEY), 20), user_id=world.admin, role="ADMIN"))
        assert ident(c) == ANON                                                                 # a key id that was never installed


@signed_modes
def test_key_rotation_new_key_works_beside_the_old_one_and_a_revoked_key_stops_working_at_once(world):
    k8, k9 = "8a" * 32, "9b" * 32
    with owner_ctx_conn() as oc:
        pass
    osql("select identity_key_install(8, :k)", k=k8)
    osql("select identity_key_install(9, :k)", k=k9)
    try:
        for kid, hexkey in ((1, TEST_IDENTITY_KEY), (8, k8), (9, k9)):
            with app_conn() as c:
                claimed(c, identity.issue(identity.SigningKey(kid, bytes.fromhex(hexkey), 20), user_id=world.admin, role="ADMIN"))
                assert ident(c)[0] == "ADMIN", kid
        osql("select identity_key_revoke(8)")
        with app_conn() as c:
            put(c, identity.issue(identity.SigningKey(8, bytes.fromhex(k8), 20), user_id=world.admin, role="ADMIN"))
            assert ident(c) == ANON
            c.rollback()
            claimed(c, identity.issue(identity.SigningKey(9, bytes.fromhex(k9), 20), user_id=world.admin, role="ADMIN"))
            assert ident(c)[0] == "ADMIN"
        with pytest.raises(Exception, match="already exists"):
            osql("select identity_key_install(9, :k)", k="cc" * 32)                           # a key id is never replaced
    finally:
        osql("select identity_key_revoke(8); select identity_key_revoke(9)")


@signed_modes
def test_a_captured_context_cannot_be_replayed_in_another_transaction_or_on_another_connection(world):
    with app_engine().connect() as a:
        ctx = identity.issue(KEY, user_id=world.admin, role="ADMIN")
        claimed(a, ctx)
        assert ident(a)[0] == "ADMIN"                                                           # its own transaction: fine
        a.commit()                                                                              # the request finished: its nonce is now spent for good
        put(a, ctx)
        assert ident(a) == ANON                                                                 # same connection, next transaction, set without a claim
        a.rollback()
        with pytest.raises(DBAPIError):
            claimed(a, ctx)                                                                     # claiming it again is refused outright
        a.rollback()
        with app_engine().connect() as b:
            put(b, ctx)
            assert ident(b) == ANON                                                             # another connection: nonce not claimed by its transaction
            b.rollback()
            with pytest.raises(DBAPIError):
                claimed(b, ctx)


@signed_modes
def test_residual_a_context_from_a_transaction_that_rolled_back_can_be_claimed_once_more_until_it_expires(world):
    """Documented residual: a rolled-back transaction never spent its nonce. The attacker would first have to read another user's live context, which is never returned to any client."""
    with app_engine().connect() as a:
        ctx = identity.issue(KEY, user_id=world.admin, role="ADMIN")
        claimed(a, ctx)
        a.rollback()
        claimed(a, ctx)
        assert ident(a)[0] == "ADMIN"
        a.commit()
        with pytest.raises(DBAPIError):
            claimed(a, ctx)                                                                     # and after a commit, never again
        a.rollback()


@signed_modes
def test_a_valid_but_never_claimed_context_is_useless_and_a_claim_needs_a_valid_signature(world):
    with app_engine().connect() as a:
        put(a, identity.issue(KEY, user_id=world.admin, role="ADMIN"))
        assert ident(a) == ANON                                                                 # perfectly signed, but nobody claimed it in this transaction
        a.rollback()
        bad = identity.issue(KEY, user_id=world.admin, role="ADMIN")
        bad = bad[:-1] + ("0" if bad[-1] != "0" else "1")
        with pytest.raises(DBAPIError):
            claimed(a, bad)                                                                     # a forged context cannot even claim, so the nonce table cannot be flooded
        a.rollback()
        with pytest.raises(DBAPIError):
            claimed(a, identity.issue(KEY, user_id=world.admin, role="ADMIN", now=time.time() - 60))
        a.rollback()
        with pytest.raises(DBAPIError):
            a.exec_driver_sql("insert into identity_nonce (nonce, xid, exp) values ('x', pg_current_xact_id(), 9999999999)")   # the runtime role cannot write the table itself


@signed_modes
def test_a_claim_made_in_one_transaction_does_not_carry_into_the_next_on_a_pooled_connection(world):
    with app_engine().connect() as a:
        ctx = identity.issue(KEY, user_id=world.admin, role="ADMIN")
        claimed(a, ctx)
        a.commit()                                                                              # transaction-local setting is gone, and so is the claim's transaction
        assert ident(a) == ANON


@needs_id
@pytest.mark.parametrize("garbage", ["", "v1", "v1.1", "x" * 5000, "v1.1." + "." * 8, "v1.1.-.-.0.0.99999999999.aa.-." + "0" * 64, "v1.1.'; drop table users;--.-.0.0.1.aa.-." + "0" * 64,
                                     "v1.99999999999999999999.-.-.0.0.1.aaaaaaaa.-." + "0" * 64, "\u0000", "v1.1.-.ADMIN.1.1.9999999999.aaaaaaaa.1:1." + "f" * 64])
def test_malformed_contexts_are_anonymous_and_never_raise_or_explain(world, garbage):
    with app_engine().connect() as c:
        try:
            c.exec_driver_sql("select set_config('app.ctx', %s, true)", (garbage.replace("\u0000", ""),))
        except DBAPIError:
            pytest.skip("the driver refused the value itself")
        assert ident(c) == ANON or IDENTITY_MODE.startswith("compat")


# ---- 4. the key and its functions are out of the runtime role's reach ----------------------------------------------------------------------------------------------

@needs_id
def test_the_runtime_role_cannot_read_write_or_manage_the_keys_or_the_mode(world):
    with app_engine().connect() as c:
        for sql in ("select * from identity_keys", "select ipad from identity_keys", "select * from identity_config", "insert into identity_keys (kid, ipad, opad) values (50, '\\x00', '\\x00')",
                    "update identity_keys set revoked_at = null", "delete from identity_keys", "update identity_config set mode = 'compat'", "truncate identity_keys",
                    "select identity_key_install(51, repeat('ab', 32))", "select identity_key_revoke(1)", "drop table identity_keys", "alter table identity_keys disable row level security"):
            with pytest.raises(DBAPIError):
                c.exec_driver_sql(sql)
            c.rollback()


@needs_id
def test_nothing_the_runtime_role_can_read_contains_key_material(world):
    key_hex = TEST_IDENTITY_KEY
    with app_engine().connect() as c:
        bodies = c.exec_driver_sql("select string_agg(prosrc, ' ') from pg_proc where pronamespace = 'public'::regnamespace").scalar()
        assert key_hex not in bodies
        assert c.exec_driver_sql("select count(*) from pg_settings where setting like %s", (f"%{key_hex}%",)).scalar() == 0
    ipad_hex = osql("select encode(ipad, 'hex') from identity_keys where kid = 1")[0][0]
    assert ipad_hex != key_hex                                                                   # the table holds derived pads, and only the owner can read even those


@needs_id
def test_the_key_tables_deny_every_non_owner_role_by_privileges_and_row_level_security(world):
    rows = osql("select relname, relrowsecurity from pg_class where relname in ('identity_keys', 'identity_config') order by 1")
    assert rows == [("identity_config", True), ("identity_keys", True)]
    for role in ("inaivo_app", "anon", "authenticated", "public"):
        has = osql("select count(*) from information_schema.role_table_grants where grantee = :r and table_name in ('identity_keys', 'identity_config')", r=role)[0][0]
        assert has == 0, role


@needs_id
def test_the_signing_key_object_never_shows_the_key():
    assert TEST_IDENTITY_KEY not in repr(KEY) and TEST_IDENTITY_KEY not in str(KEY)
    for bad in ("zz", "ab" * 31, "ab" * 33, ""):
        with pytest.raises(ValueError) as e:
            identity.parse_key(bad, 1, 20)
        assert bad == "" or bad not in str(e.value)
    from pydantic import SecretStr, ValidationError
    from app.core.config import Settings
    with pytest.raises(ValidationError) as e:
        Settings(database_url="postgresql+psycopg://inaivo_app:x@localhost/x", jwt_secret="k" * 48, identity_signing_key=SecretStr("not-a-key-but-secret-12345"))
    assert "not-a-key-but-secret-12345" not in str(e.value)


# ---- 5. pools, requests and workers --------------------------------------------------------------------------------------------------------------------------------

@signed_modes
def test_one_pooled_connection_never_carries_an_identity_into_the_next_request(world):
    """Same physical connection (same backend pid) reused for different people and for nobody: each transaction sees only its own identity."""
    eng = app_engine()
    pids = set()
    sequence = [("ADMIN", world.admin), (None, None), ("CUSTOMER", world.cust_user1), ("SALESMAN", world.salesman), (None, None), ("OFFICE_STAFF", world.office), (None, None)] * 4
    for role, uid in sequence:
        with eng.connect() as c:
            pids.add(c.exec_driver_sql("select pg_backend_pid()").scalar())
            c.rollback()
            if role:
                set_identity(c, uid, role)
            seen = ident(c)
            assert seen == ((role, str(uid), False, False) if role else ANON), (role, seen)
            c.commit()
    assert len(pids) <= eng.pool.size() + 6                                                      # the pool really reused connections, it did not open one per request


@signed_modes
def test_a_session_level_setting_cannot_make_a_context_survive_the_transaction(world):
    with app_engine().connect() as a:
        set_identity(a, world.admin, "ADMIN")
        a.exec_driver_sql("select set_config('app.ctx', current_setting('app.ctx'), false)")      # an attacker re-sets it for the whole session
        assert ident(a)[0] == "ADMIN"
        a.commit()
        assert ident(a) == ANON                                                                  # the next transaction: the copy is bound to the old one and is refused


@signed_modes
def test_api_requests_work_and_an_unauthenticated_request_gets_nothing_after_an_admin_request(client, world):
    from tests.conftest import login, hdr
    tok = login(client, world.users["admin"])["accessToken"]
    assert client.get("/api/v1/users", headers=hdr(tok)).status_code == 200
    assert client.get("/api/v1/users").status_code in (401, 403)
    ctok = login(client, world.users["cust_user1"])["accessToken"]
    assert client.get("/api/v1/users", headers=hdr(ctok)).status_code in (401, 403)
    assert client.get("/api/v1/users", headers=hdr(tok)).status_code == 200


@strict_only
def test_a_forged_worker_flag_cannot_run_the_scheduler_functions_but_the_signed_worker_can(world):
    with app_engine().connect() as c:
        forge(c, role="", auth=False, worker=True)
        with pytest.raises(DBAPIError):
            c.exec_driver_sql("select order_reminders_run(now())")
        c.rollback()
    with app_conn(worker=True) as c:
        assert run(c, "select order_reminders_run(now())") is not None


@strict_only
def test_a_forged_auth_flag_cannot_read_users_or_write_audit_rows(world):
    with app_engine().connect() as c:
        forge(c, role="", auth=True, worker=False)
        assert c.exec_driver_sql("select count(*) from users").scalar() == 0
        with pytest.raises(DBAPIError):
            c.exec_driver_sql("insert into audit_logs (id, action, entity_type) values (gen_random_uuid(), 'forged', 'system')")
        c.rollback()
    with app_conn(auth=True) as c:                                                                # the real login path
        run(c, "insert into audit_logs (id, action, entity_type) values (gen_random_uuid(), 'signed_auth_probe', 'system')")


# ---- 6. what a forged ADMIN could do before, including the new P1 data ---------------------------------------------------------------------------------------------

@strict_only
def test_forged_admin_cannot_execute_privileged_order_invoice_or_payment_functions(world):
    with app_engine().connect() as c:
        forge(c, "ADMIN", world.admin)
        for sql in (f"select order_confirm('{uuid.uuid4()}', null)", f"select order_reject('{uuid.uuid4()}', 'forged rejection', null)", f"select order_invoice('{uuid.uuid4()}')"):
            with pytest.raises(DBAPIError) as e:
                c.exec_driver_sql(sql)
            c.rollback()
            assert "not found" not in str(e.value).lower(), sql                                  # refused before it even looked for the order


@strict_only
def test_forged_admin_reads_none_of_the_p1_rejection_or_billing_data(world):
    with app_engine().connect() as c:
        forge(c, "ADMIN", world.admin)
        assert c.exec_driver_sql("select count(*) from order_rejection").scalar() == 0
        assert c.exec_driver_sql("select count(*) from order_billing_internal").scalar() == 0
        assert c.exec_driver_sql("select count(*) from audit_logs").scalar() == 0


@needs_id
def test_the_payment_status_flag_cannot_be_forged_from_a_plain_session_but_works_inside_the_payment_functions(world):
    osql("create or replace function zz_payment_flag_probe() returns boolean language plpgsql security definer set search_path to 'public', 'pg_temp' as $$ "
         "begin perform set_config('app.payment_fn', 'on', true); return app_flag('payment_fn'); end $$")
    osql("grant execute on function zz_payment_flag_probe() to inaivo_app")
    try:
        with app_engine().connect() as c:
            c.exec_driver_sql("select set_config('app.payment_fn', 'on', true)")
            assert c.exec_driver_sql("select app_flag('payment_fn')").scalar() is False             # the forged flag means nothing in a plain session
            c.rollback()
            assert c.exec_driver_sql("select zz_payment_flag_probe()").scalar() is True             # a definer function (what the payment_* functions are) still sets it
    finally:
        osql("drop function if exists zz_payment_flag_probe()")


@needs_id
def test_unknown_flags_are_false_and_the_helpers_stay_pinned_invoker_stable_functions(world):
    with app_conn(user_id=world.admin, role="ADMIN") as c:
        c.exec_driver_sql("select set_config('app.anything', 'on', true)")
        assert run(c, "select app_flag('anything'), app_flag('')")[0] == (False, False)
    rows = osql("select proname, prosecdef, provolatile, proconfig from pg_proc where pronamespace = 'public'::regnamespace and proname in ('app_role','app_user_id','app_flag','app_is_staff','app_is_admin')")
    for name, definer, vol, cfg in rows:
        assert not definer and vol == "s" and cfg == ["search_path=public, pg_temp"], name
    ctx = osql("select prosecdef, provolatile, proconfig from pg_proc where proname = 'identity_ctx'")[0]
    assert ctx[0] is True and ctx[1] == "s" and ctx[2] == ["search_path=public, pg_temp"]


# ---- 7. nothing a legitimate user could do before has been lost ----------------------------------------------------------------------------------------------------

@signed_modes
def test_each_role_keeps_its_own_data_boundary_under_signed_identity(world):
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert run(c, "select count(*) from customers")[0][0] == 1                               # a customer sees their own shop only
        assert run(c, "select count(*) from users where id <> :u", u=world.cust_user1)[0][0] == 0
    with app_conn(user_id=world.admin, role="ADMIN") as c:
        assert run(c, "select count(*) from users")[0][0] >= 5
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        assert run(c, "select count(*) from audit_logs")[0][0] == 0                              # audit trail stays staff-only
