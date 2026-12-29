"""Phone push: what gets sent, to whom, once only, and that dead tokens are removed. Firebase is faked; nothing leaves the machine."""
import httpx
import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from app.core.db import session_factory
from app.notifications import push
from tests.conftest import osql
from tests.test_payments_phase1 import L, agency, collect, drinks, issued  # noqa: F401  (fixtures)
from tests.test_zz_p1_order_preparation_api import post
from tests.test_zz_p1_order_preparation_db import API, H, flow_on, submitted_order  # noqa: F401  (flow_on is a fixture)


@pytest.fixture(autouse=True)
def quiet(migrated):
    """Earlier tests leave many thousands of unread notifications in the shared test database; only this file's own are to be sent."""
    osql("update notifications set read_at = now() where read_at is null returning 1")


class Fake:
    def __init__(self, result="SENT"):
        self.sent, self.result = [], result

    def send(self, token, title, body, data):
        self.sent.append((token, title, data))
        return self.result, None if self.result == "SENT" else "unregistered"


def run(fcm):
    with session_factory()() as db:
        while push.sweep(db, fcm) == push.BATCH:
            pass


def device(client, world, who, token):
    r = client.post(f"{API}/auth/devices", headers=H(client, world, who), json={"token": token, "platform": "android"})
    assert r.status_code == 204, r.text


def kinds(uid, oid):
    return [r[0] for r in osql("select notification_type from notifications where recipient_user_id = :u and reference_id = :o order by created_at", u=uid, o=oid)]


def test_order_alerts_reach_staff_then_the_creator_and_are_sent_once(client, world, flow_on):
    device(client, world, "admin", "tok-admin-" + str(world.admin))
    device(client, world, "cust_user1", "tok-cust-" + str(world.admin))
    oid = submitted_order(client, world)
    assert kinds(world.admin, oid) == ["ORDER_PLACED"] and kinds(world.office, oid) == ["ORDER_PLACED"]
    creator = osql("select created_by from orders where id = :o", o=oid)[0][0]
    assert post(client, world, "office", f"/orders/{oid}/confirm", {}).status_code == 200
    assert kinds(creator, oid) == ["ORDER_APPROVED"] and "ORDER_APPROVED" not in kinds(world.office, oid)
    fake = Fake()
    run(fake)
    mine = [(t, title) for t, title, d in fake.sent if d["referenceId"] == str(oid)]
    assert ("tok-admin-" + str(world.admin), "New order") in mine and ("tok-cust-" + str(world.admin), "Order approved") in mine
    again = Fake()
    run(again)
    assert not [1 for _, _, d in again.sent if d["referenceId"] == str(oid)]
    assert osql("select count(*) from notification_deliveries d join notifications n on n.id = d.notification_id where n.reference_id = :o and d.status = 'NO_DEVICE'", o=oid)[0][0] >= 1


def test_a_dead_token_is_removed_and_a_signed_out_phone_gets_nothing(client, world, flow_on):
    token = "tok-dead-" + str(world.admin)
    device(client, world, "admin", token)
    submitted_order(client, world)
    run(Fake("DEAD"))
    assert osql("select count(*) from device_tokens where fcm_token = :t", t=token)[0][0] == 0
    gone = "tok-gone-" + str(world.admin)
    device(client, world, "admin", gone)
    osql("update refresh_tokens set revoked_at = now() where family_id = (select family_id from device_tokens where fcm_token = :t)", t=gone)
    oid = submitted_order(client, world)
    fake = Fake()
    run(fake)
    assert not [1 for t, _, d in fake.sent if t == gone and d["referenceId"] == str(oid)]


def test_the_google_call_is_signed_and_errors_are_classified():
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    seen = []

    def handler(request):
        seen.append(request)
        if request.url.host == "oauth2.googleapis.com":
            return httpx.Response(200, json={"access_token": "abc"})
        token = request.read().decode()
        return httpx.Response(404 if "dead" in token else 500 if "bad" in token else 200, json={})

    fcm = push.Fcm({"project_id": "p1", "client_email": "s@p1", "private_key": pem}, httpx.Client(transport=httpx.MockTransport(handler)))
    assert [fcm.send(t, "a", "b", {})[0] for t in ("good", "dead", "bad")] == ["SENT", "DEAD", "FAILED"]
    assertion = dict(x.split("=") for x in seen[0].read().decode().split("&"))["assertion"]
    assert jwt.decode(assertion, key.public_key(), algorithms=["RS256"], audience="https://oauth2.googleapis.com/token")["scope"] == push.SCOPE
    assert seen[1].url.path == "/v1/projects/p1/messages:send" and seen[1].headers["authorization"] == "Bearer abc"


def test_push_stays_off_without_the_key_file(monkeypatch):
    monkeypatch.setattr(push.get_settings(), "fcm_credentials_path", "/nonexistent/key.json")
    assert push.load() is None


def test_money_waiting_alerts_the_office_and_the_decision_alerts_the_collector(client, world, agency, drinks):  # noqa: F811
    iid = issued(client, world, [L(drinks["coca"], cases=1)])
    r = collect(client, world, iid, "1.00")
    assert r.status_code == 201, r.text
    pid = r.json()["id"]
    if r.json().get("stage") != "PENDING_VERIFICATION":
        s = client.post(f"{API}/payments/{pid}/submit", headers=H(client, world, "salesman"))
        assert s.status_code == 200, s.text
    assert kinds(world.office, pid) == ["PAYMENT_WAITING"] and kinds(world.admin, pid) == ["PAYMENT_WAITING"]
    v = client.post(f"{API}/payments/{pid}/verify", headers=H(client, world, "office"))
    assert v.status_code == 200, v.text
    who = osql("select received_by from payments where id = :p", p=pid)[0][0]
    assert kinds(who, pid) == ["PAYMENT_VERIFIED"]


def test_a_return_alerts_the_office_and_the_decision_alerts_the_shop(client, world, flow_on):
    from tests.test_phase2 import delivered_order, request_return, stock_godown
    stock_godown(client, world, 40)
    o = delivered_order(client, world)
    r = request_return(client, world, o["id"], 5)
    assert r.status_code == 201, r.text
    ret = r.json()
    assert kinds(world.office, ret["id"]) == ["RETURN_NEW"] and kinds(world.admin, ret["id"]) == ["RETURN_NEW"]
    first = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "office"), json={"decisions": [{"itemId": ret["items"][0]["id"], "outcome": "PENDING_INSPECTION"}]})
    assert first.status_code == 200, first.text
    assert kinds(osql("select c.user_id from returns r join customers c on c.id = r.customer_id where r.id = :r", r=ret["id"])[0][0], ret["id"]) == ["RETURN_CHECKING"]
    done = client.post(f"{API}/returns/{ret['id']}/resolve", headers=H(client, world, "admin"), json={"decisions": [{"itemId": ret["items"][0]["id"], "outcome": "RESTOCK"}]})
    assert done.status_code == 200, done.text
    shop = osql("select c.user_id from returns r join customers c on c.id = r.customer_id where r.id = :r", r=ret["id"])[0][0]
    assert sorted(kinds(shop, ret["id"])) == ["RETURN_ACCEPTED", "RETURN_CHECKING"]
