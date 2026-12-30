"""Help Desk: a shop raises a query with photos, the office answers, both are told, and nobody else can see it. Test database only."""
import uuid

from tests.conftest import osql
from tests.test_invoices import API, H


def photo(owner):
    return osql("insert into file_assets (bucket_name, object_path, original_filename, mime_type, file_size_bytes, owner_user_id, upload_status) "
                "values ('return-evidence', :p, 'a.jpg', 'image/jpeg', 10, :u, 'UPLOADED') returning id", p=f"query/{uuid.uuid4().hex}.jpg", u=owner)[0][0]


def notes(user, kind):
    return osql("select count(*) from notifications where recipient_user_id = :u and notification_type = :k", u=user, k=kind)[0][0]


def test_query_round_trip_notifications_and_privacy(client, world):
    shop, other, office, admin = (H(client, world, w) for w in ("cust_user1", "cust_user2", "office", "admin"))
    first = photo(world.cust_user1)
    made = client.post(f"{API}/queries", headers=shop, json={"category": "DAMAGED", "message": "Two bottles leaking", "product_id": str(world.product), "photo_ids": [str(first)]})
    assert made.status_code == 201, made.text
    q = made.json()
    assert q["state"] == "NEW" and q["number"].startswith("CMP-") and q["messages"][0]["photo_ids"] == [str(first)] and not q["messages"][0]["from_office"]
    for who in (world.office, world.admin):
        assert notes(who, "QUERY_NEW") == 1
    assert client.get(f"{API}/queries", headers=office).json()["waiting"] == 1
    assert client.get(f"{API}/files/{first}/download-url", headers=office).status_code != 404

    answer = photo(world.office)
    res = client.post(f"{API}/queries/{q['id']}/messages", headers=office, json={"message": "We will replace them", "photo_ids": [str(answer)]})
    assert res.status_code == 201, res.text
    assert res.json()["state"] == "ANSWERED" and res.json()["messages"][-1]["from_office"]
    assert notes(world.cust_user1, "QUERY_ANSWERED") == 1 and notes(world.cust_user2, "QUERY_ANSWERED") == 0
    # the shop can open the office's photo; another shop and the salesman can open nothing
    assert client.get(f"{API}/files/{answer}/download-url", headers=shop).status_code != 404
    for head in (other, H(client, world, "salesman")):
        assert client.get(f"{API}/queries/{q['id']}", headers=head).status_code in (403, 404)
        assert client.post(f"{API}/queries/{q['id']}/messages", headers=head, json={"message": "hi"}).status_code in (403, 404)
        assert client.post(f"{API}/queries/{q['id']}/close", headers=head, json={}).status_code == 403
        for f in (first, answer):
            assert client.get(f"{API}/files/{f}/download-url", headers=head).status_code == 404
    assert client.get(f"{API}/queries", headers=other).json()["items"] == []
    # another shop's photo cannot be attached to gain sight of it
    assert client.post(f"{API}/queries", headers=other, json={"category": "OTHER", "message": "x", "photo_ids": [str(first)]}).status_code == 404

    again = client.post(f"{API}/queries/{q['id']}/messages", headers=shop, json={"message": "Thank you"})
    assert again.status_code == 201 and again.json()["state"] == "NEW" and notes(world.office, "QUERY_NEW") == 2
    assert client.post(f"{API}/queries/{q['id']}/close", headers=shop, json={}).status_code == 403
    assert client.post(f"{API}/queries/{q['id']}/close", headers=admin, json={}).json()["state"] == "CLOSED"
    assert client.post(f"{API}/queries/{q['id']}/messages", headers=shop, json={"message": "more"}).status_code == 409


def test_query_input_is_checked(client, world):
    shop = H(client, world, "cust_user1")
    assert client.post(f"{API}/queries", headers=shop, json={"category": "CANCEL", "message": "Please cancel my order"}).status_code in (200, 201)
    for body in ({"category": "DAMAGED", "message": "   "}, {"category": "NOPE", "message": "x"}, {"category": "OTHER", "message": "x", "photo_ids": [str(uuid.uuid4())] * 4},
                 {"category": "OTHER", "message": "x", "from_office": True}):
        assert client.post(f"{API}/queries", headers=shop, json=body).status_code == 422, body
    assert client.post(f"{API}/queries", headers=H(client, world, "office"), json={"category": "OTHER", "message": "x"}).status_code == 403
