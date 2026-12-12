"""The invoice-tax switch is gone (disposable database only). Nothing depends on it: no column, no SQL function, no API field, no blocker. The HSN code stays on the product and on the invoice line as information,
no tax is ever worked out, and an older app that still sends the retired field can still save the Agency Profile."""
from tests.conftest import osql
from tests.test_invoices import API, H, L, agency, drinks, draft, get, issue  # noqa: F401  (fixtures)


def test_the_column_and_every_sql_function_that_read_it_are_gone():
    assert osql("select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'agency_profile' and column_name = 'tax_enabled'")[0][0] == 0
    assert osql("select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.prokind in ('f', 'p') and pg_get_functiondef(p.oid) ilike '%tax_enabled%'")[0][0] == 0


def test_the_agency_profile_has_no_tax_field_and_an_older_app_can_still_save(client, world, agency):
    h = H(client, world, "admin")
    got = client.get(f"{API}/agency/profile", headers=h)
    assert got.status_code == 200 and "taxEnabled" not in got.json()
    body = dict(agency)                                                                                          # what an app sends when it saves the profile
    legacy = client.put(f"{API}/agency/profile", headers=h, json={**body, "taxEnabled": True})      # an older app still sends it: accepted and ignored
    assert legacy.status_code == 200, legacy.text
    saved = client.put(f"{API}/agency/profile", headers=h, json=body)
    assert saved.status_code == 200 and "taxEnabled" not in saved.json()


def test_the_only_thing_that_can_still_stop_an_issue_is_a_missing_invoice_prefix(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert get(client, world, d["id"]).json()["blockers"] == []
    osql("update agency_profile set invoice_prefix = ' ' where id = 1")
    try:
        shown = get(client, world, d["id"]).json()
        assert shown["blockers"] == ["Set the invoice prefix in the Agency Profile first"] and shown["canIssue"] is False
        refused = issue(client, world, d["id"])
        assert refused.status_code == 409 and "invoice prefix" in refused.json()["message"]
        assert osql("select invoice_number from invoices where id = :i", i=d["id"])[0][0] is None            # a refused issue leaves the draft unnumbered
    finally:
        osql("update agency_profile set invoice_prefix = 'INV' where id = 1")
    assert issue(client, world, d["id"]).status_code == 200
