"""V8: delivery numbers restart at 001 every day. Local disposable database only."""
import re

from tests.conftest import osql
from tests.test_deliveries_phase1 import two  # noqa: F401  (fixture)
from tests.test_delivery_collection import mine  # noqa: F401
from tests.test_dispatch import bill, shop, stock_total  # noqa: F401
from tests.test_invoices import agency  # noqa: F401

_TODAY = "select 'DLV-' || to_char(now() at time zone coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata'), 'YYYYMMDD') || '-'"


def _next():
    return osql("select next_doc_number('DELIVERY')")[0][0]


def test_delivery_numbers_are_per_day_and_go_past_999(client, world, mine):
    pfx = osql(_TODAY)[0][0]
    numbers = [r[0] for r in osql("select delivery_number from deliveries where id in (:a, :b)", a=mine["dA"], b=mine["dB"])]
    assert all(re.fullmatch(re.escape(pfx) + r"\d{3}", x) for x in numbers) and len(set(numbers)) == 2, numbers
    top = max(int(r[0][-3:]) for r in osql("select delivery_number from deliveries where delivery_number like :p", p=pfx + "%"))
    assert _next() == f"{pfx}{top + 1:03d}"
    # yesterday's deliveries never move today's counter
    osql("update deliveries set delivery_number = 'DLV-20000101-050' where id = :a", a=mine["dA"])
    osql("update deliveries set delivery_number = :n where id = :b", n=pfx + "999", b=mine["dB"])
    assert _next() == pfx + "1000"
