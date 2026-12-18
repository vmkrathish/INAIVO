"""Phase D audit: a draft invoice that outlives its cancelled order (data cancelled before the service cancelled drafts with the order) must not be issuable."""
import uuid

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import post, put
from tests.test_zz_p1_order_preparation_db import call, flow_on, rev  # noqa: F401  (flow_on is a fixture)
from tests.test_zz_d_approval_and_invoice import invoices_of, profile, ready


def test_a_cancelled_orders_leftover_draft_cannot_be_issued(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    draft = call(world, "office", "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=uuid.uuid4().hex)[0][0]   # a legacy draft (new ones are retired)
    call(world, "office", "select order_cancel(:o, :r)", o=oid, r="customer asked")          # the old path: the database function alone leaves the draft behind
    r = post(client, world, "office", f"/invoices/{draft}/issue")
    assert r.status_code == 409 and r.json()["code"] == "ORDER_NOT_BILLABLE", r.text
    assert [row[1] for row in invoices_of(oid)] == ["DRAFT"]                    # still a draft, nothing was issued
    assert osql("select count(*) from invoices where order_id = :o and status = 'ISSUED'", o=oid)[0][0] == 0
