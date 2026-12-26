"""V7: the last delivery finishes the dispatch and tells the admin and office; nothing finishes while a bill is still open."""
from tests.conftest import osql
from tests.test_deliveries_phase1 import two  # noqa: F401  (fixture)
from tests.test_delivery_collection import complete, mine  # noqa: F401
from tests.test_dispatch import bill, shop, stock_total  # noqa: F401
from tests.test_invoices import agency  # noqa: F401


def _dispatch_of(delivery_id):
    return osql("select d.id, d.status from route_dispatches d join deliveries x on x.dispatch_id = d.id where x.id = :i", i=delivery_id)[0]


def _messages(dispatch_id):
    return osql("select u.role, n.body from notifications n join users u on u.id = n.recipient_user_id where n.notification_type = 'DISPATCH_FINISHED' and n.reference_id = :i", i=dispatch_id)


def test_the_dispatch_finishes_only_when_every_bill_is_delivered(client, world, mine):
    did, status = _dispatch_of(mine["dA"])
    assert status == "OUT_FOR_DELIVERY"
    assert complete(client, world, "salesman", mine["dA"], "100", "CASH").status_code == 201
    assert _dispatch_of(mine["dA"])[1] == "OUT_FOR_DELIVERY" and not _messages(did)
    assert complete(client, world, "salesman", mine["dB"], "40.50", "UPI", "UPI7777777777").status_code == 201
    assert osql("select status from route_dispatches where id = :i", i=did)[0][0] == "COMPLETED"
    got = _messages(did)
    assert got and {r[0] for r in got} <= {"ADMIN", "OFFICE_STAFF"}
    assert "2 of 2 bill(s) delivered" in got[0][1] and "Rs 140.50 (cash 100.00, UPI/bank 40.50)" in got[0][1]
