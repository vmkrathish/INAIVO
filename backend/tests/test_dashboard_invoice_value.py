"""The dashboard's "Invoiced" figure is ISSUED invoices only. Drafts are reported separately (draftTotal / draftCount) so they can be shown as "not counted"
instead of silently inflating the number. Test database only; every amount is a test value."""
from decimal import Decimal as D

from sqlalchemy import text  # noqa: F401

from tests.conftest import osql
from tests.test_invoices import API, H, L, agency, draft, drinks, issue  # noqa: F401  (fixtures)


def _sales(client, world):
    r = client.get(f"{API}/dashboard", headers=H(client, world, "admin"))
    assert r.status_code == 200, r.text
    s = r.json()["sales"]
    return D(s["invoicedTotal"]), D(s["draftTotal"]), s["draftCount"]


def test_invoiced_counts_issued_invoices_only_and_drafts_are_reported_separately(client, world, agency, drinks):
    inv0, draft0, n0 = _sales(client, world)
    d_issued = draft(client, world, [L(drinks["coca"], cases=1)])
    assert issue(client, world, d_issued["id"]).status_code == 200
    d_open = draft(client, world, [L(drinks["fanta"], cases=1)])          # stays a draft
    inv1, draft1, n1 = _sales(client, world)
    assert inv1 - inv0 == D("910.00")          # only the issued invoice
    assert draft1 - draft0 == D("910.00") and n1 - n0 == 1   # the draft is reported on its own line, never in "Invoiced"
    # the figures agree with the invoice tables, not with anything estimated
    issued_sum = osql("select coalesce(sum(v.grand_total), 0) from invoices i join invoice_versions v on v.id = i.current_version_id where i.status not in ('DRAFT', 'CANCELLED')")[0][0]
    draft_sum = osql("select coalesce(sum(v.grand_total), 0) from invoices i join invoice_versions v on v.id = i.current_version_id where i.status = 'DRAFT'")[0][0]
    assert inv1 == D(issued_sum) and draft1 == D(draft_sum)
    assert d_open["id"]


def test_the_sales_card_has_data_as_soon_as_an_invoice_exists_even_with_no_orders_or_payments(client, world, agency, drinks):
    draft(client, world, [L(drinks["bisleri"], cases=1)])
    s = client.get(f"{API}/dashboard", headers=H(client, world, "admin")).json()["sales"]
    assert s["hasData"] is True
