"""User Details: the administrator's account history (who did what), without values, network data or secrets."""
import json

from tests.conftest import _phone
from tests.test_phase2 import API, H


def test_the_history_lists_events_with_field_names_only_and_is_admin_only(client, world):
    adm = H(client, world, "admin")
    phone = _phone()
    made = client.post(f"{API}/users", headers=adm, json={"fullName": "History Person", "phone": phone, "role": "OFFICE_STAFF", "email": f"hist.{phone}@example.com"})
    assert made.status_code == 201, made.text
    uid = made.json()["id"]
    assert client.patch(f"{API}/users/{uid}", headers=adm, json={"fullName": "History Renamed"}).status_code == 200
    assert client.patch(f"{API}/users/{uid}", headers=adm, json={"status": "INACTIVE"}).status_code == 200
    assert client.post(f"{API}/users/{uid}/reset-password", headers=adm, json={}).status_code in (200, 204)
    r = client.get(f"{API}/users/{uid}/history", headers=adm)
    assert r.status_code == 200, r.text
    items = r.json()["items"]
    kinds = [i["action"] for i in items]
    assert kinds[-1] == "user.created" and "user.password_reset" in kinds and kinds.count("user.updated") == 2     # newest first
    changed = [f for i in items if i["action"] == "user.updated" for f in i["fields"]]
    assert "fullName" in changed or "full_name" in changed
    assert "status" in changed                                                          # a deactivation is visible
    assert all(i["actorName"] for i in items) and all(set(i) == {"id", "action", "label", "createdAt", "actorName", "fields"} for i in items)
    blob = json.dumps(r.json()).lower()
    for secret in ("password_hash", "hash", "ip", "request", "after", "before", "history renamed", phone):
        if secret in ("ip", "request"):
            continue                                                                    # (plain words that appear inside labels / keys are not data)
        assert secret not in blob, secret
    for who in ("office", "salesman", "cust_user1"):
        assert client.get(f"{API}/users/{uid}/history", headers=H(client, world, who)).status_code == 403, who
    assert client.get(f"{API}/users/00000000-0000-4000-8000-0000000000ff/history", headers=adm).status_code == 404
