"""Phase 12.3A: the 15-step delivery scenario from the brief, driven through the real HTTP API against real rows in the disposable local test database
(tests/conftest.py). It is an API-level end-to-end test: no Flutter/React screen is involved here (those have their own widget tests). Nothing here can reach Supabase."""
import uuid
from decimal import Decimal

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, two  # noqa: F401
from tests.test_delivery_collection import cust_user, complete, mine, n_attempts, n_payments, notes, total_of  # noqa: F401
from tests.test_dispatch import bill, shop, stock_total  # noqa: F401
from tests.test_invoices import L, agency  # noqa: F401
from tests.test_phase2 import API, H


def listing(client, world, who, **q):
    r = client.get(f"{API}/deliveries", headers=H(client, world, who), params=q)
    assert r.status_code == 200, r.text
    return r.json()["items"]


def test_the_whole_delivery_and_collection_scenario(client, world, mine):
    two = mine; did, inv, cust = two["dA"], two["A"]["id"], two["cust_a"]
    total = total_of(inv); part = (total * Decimal("0.6")).quantize(Decimal("0.01"))
    stock = stock_total()

    # 1-4  the invoice was assigned through the existing dispatch flow and now shows for the assigned salesman under Out for Delivery
    mine_now = listing(client, world, "salesman", stage="active")
    row = next(x for x in mine_now if x["id"] == did)
    assert row["status"] == "OUT_FOR_DELIVERY" and row["salesmanName"] and row["invoiceNumber"] == two["A"]["invoiceNumber"]
    assert row["shopName"] and row["phone"] and row["address"] is not None
    assert Decimal(row["invoiceTotal"]) == total and row["paymentStatus"] == "UNPAID" and Decimal(row["collectedPending"]) == 0

    # 5  opening it shows customer, invoice date, every product with quantity, unit price and line total
    d = get(client, world, "salesman", did).json()
    assert d["invoiceDate"] and Decimal(d["invoiceTotal"]) == total and d["shopName"] == row["shopName"]
    assert d["items"] and all(i["name"] and i["quantityPieces"] > 0 and Decimal(i["unitPrice"]) > 0 and Decimal(i["lineTotal"]) > 0 for i in d["items"])
    assert not {"pieceMrp", "taxRate", "subtotal", "creditLimit", "grandTotal"} & set(str(d).replace("'", " ").replace(",", " ").split()), "other money keys stay hidden from a salesman"
    outstanding_before = Decimal(d["collection"]["customerOutstanding"])

    # 6-9  Delivered Successfully + a partial UPI collection, one request
    k = key()
    r = complete(client, world, "salesman", did, str(part), "UPI", "UTR998877665", k=k)
    assert r.status_code == 201, r.text
    done = r.json()

    # 10  delivery history
    assert done["status"] == "DELIVERED" and done["closedAt"] and done["attemptsUsed"] == 1
    assert [a["outcome"] for a in done["attempts"]] == ["DELIVERED"] and done["attempts"][0]["recordedByName"]
    assert any(e["toStatus"] == "DELIVERED" for e in done["events"])

    # 11  the collection is pending, with its mode and reference
    c = done["collection"]
    assert [(p["status"], p["method"], Decimal(p["amount"]), p["reference"]) for p in c["payments"]] == [("PENDING", "UPI", part, "UTR998877665")]
    assert Decimal(c["pendingTotal"]) == part and Decimal(c["paidTotal"]) == 0 and c["paymentStatus"] == "UNPAID"

    # 12  what the customer owes has NOT dropped before the office verifies
    assert Decimal(c["customerOutstanding"]) == outstanding_before == total
    after = next(x for x in listing(client, world, "salesman") if x["id"] == did)
    assert Decimal(after["collectedPending"]) == part and after["paymentStatus"] == "UNPAID" and after["status"] == "DELIVERED"

    # 13  the customer's in-app notification says what was reported, that it awaits verification, and does not claim an external message
    (title, body), = notes(cust_user(cust))
    assert title == "Delivery & payment update" and two["A"]["invoiceNumber"] in body and "awaiting verification" in body
    assert "WhatsApp" not in body and "SMS" not in body

    # 14  another salesman cannot see or open it, and a customer cannot use the module
    other = osql("insert into users (full_name, phone, password_hash, role, email) select 'Other Sales', :ph, password_hash, 'SALESMAN', 'o' || substr(md5(random()::text),1,6) || '@t.test' from users where id = :s returning id",
                 ph="9" + str(uuid.uuid4().int)[:9], s=world.salesman)[0][0]
    osql("update deliveries set assigned_salesman_id = :o where id = :d", o=other, d=two["dB"])
    assert two["dB"] not in [x["id"] for x in listing(client, world, "salesman")]
    assert get(client, world, "salesman", two["dB"]).status_code in (403, 404)
    assert client.get(f"{API}/deliveries", headers=H(client, world, "cust_user1")).status_code == 403

    # 15  a duplicate submission (same key) and a second submission (new key) create nothing new
    again = complete(client, world, "salesman", did, str(part), "UPI", "UTR998877665", k=k)
    assert again.status_code == 201 and len(again.json()["collection"]["payments"]) == 1
    assert complete(client, world, "salesman", did, str(part), "UPI", "UTR998877665").status_code in (400, 409)
    assert n_payments(inv) == 1 and n_attempts(did) == 1 and len(notes(cust_user(cust))) == 1
    assert stock_total() == stock                                                               # no stock moved by delivering
