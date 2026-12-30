"""Changing the id in an address must never open somebody else's record. Two shops and a salesman who does not serve the second one. Test database only."""
import uuid

from fastapi.routing import APIRoute

from app.main import app
from tests.conftest import osql
from tests.test_invoices import API, H, L, agency, draft, drinks, fake, issue  # noqa: F401  (fixtures)
from tests.test_zz_b1_common_order_path import create
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)

# Reachable without signing in, on purpose: health, sign-in and account recovery, and a shared bill opened by its long random link.
PUBLIC = ("/health", "/auth/", "/public/", "/capabilities", "/openapi", "/docs")


def _routes(items):
    for r in items:
        if isinstance(r, APIRoute):
            yield r
        elif hasattr(r, "original_router"):
            yield from _routes(r.original_router.routes)
        elif hasattr(r, "routes"):
            yield from _routes(r.routes)


def test_nothing_with_an_id_in_its_address_opens_without_signing_in(client):
    checked, open_ = 0, []
    for r in _routes(app.routes):
        path = r.path if r.path.startswith("/api/") else API + r.path
        if "{" not in path or any(p in path for p in PUBLIC):
            continue
        for name in r.param_convertors:
            path = path.replace("{%s}" % name, str(uuid.uuid4()))
        for method in r.methods:
            checked += 1
            res = client.request(method, path, json={})
            if res.status_code not in (401, 403):
                open_.append((method, r.path, res.status_code))
    assert checked > 50 and not open_, open_


def test_another_shop_and_an_outside_salesman_cannot_open_a_shops_records(client, world, agency, drinks, fake, flow_on):  # noqa: F811
    world.stock(world.product, 500)
    victim = world.cust2                                                                   # not on the salesman's route
    bill = draft(client, world, [L(drinks["coca"], cases=1)], customer=victim)["id"]
    assert issue(client, world, bill).status_code == 200
    assert client.post(f"{API}/invoices/{bill}/payments", headers=H(client, world, "office"), json={"amount": "100", "method": "CASH"}).status_code == 201
    payment = osql("select payment_id from payment_allocations where invoice_id = :i", i=bill)[0][0]
    made = create(client, world, "office", victim, cases=1)
    assert made.status_code in (200, 201), made.text
    order = made.json()["id"]
    photo = osql("insert into file_assets (bucket_name, object_path, original_filename, mime_type, file_size_bytes, owner_user_id, entity_type, entity_id, upload_status) "
                 "values ('user-avatars', :p, 'a.jpg', 'image/jpeg', 10, :u, 'customer', :c, 'UPLOADED') returning id", p=f"x/{uuid.uuid4().hex}", u=world.cust_user2, c=victim)[0][0]
    note = osql("insert into notifications (recipient_user_id, title, body, notification_type) values (:u, 't', 'x', 'TEST') returning id", u=world.cust_user2)[0][0]

    reads = [f"/invoices/{bill}", f"/invoices/{bill}/pdf", f"/invoices/{bill}/payable", f"/payments/{payment}", f"/orders/{order}", f"/customers/{victim}", f"/users/{world.cust_user2}",
             f"/files/{photo}/download-url"] + [f"/customers/{victim}/{x}" for x in ("financial-summary", "invoices", "payments", "orders", "activity")]
    # the owner and the office really can see them, so a refusal below means something
    for path in (f"/invoices/{bill}", f"/payments/{payment}", f"/orders/{order}", f"/files/{photo}/download-url"):
        assert client.get(API + path, headers=H(client, world, "cust_user2")).status_code == 200, path

    leaks = []
    for who in ("cust_user1", "salesman"):
        head = H(client, world, who)
        for path in reads:
            res = client.get(API + path, headers=head)
            if res.status_code not in (403, 404):
                leaks.append((who, "GET", path, res.status_code))
        for method, path, payload in (("POST", f"/invoices/{bill}/share", {"hours": 1}), ("POST", f"/orders/{order}/cancel", {"reason": "not mine"}),
                                      ("POST", f"/invoices/{bill}/collections", {"amount": "1", "method": "CASH"}), ("POST", f"/files/{photo}/confirm", {}),
                                      ("POST", f"/payments/{payment}/cancel", {"reason": "not mine"})):
            res = client.request(method, API + path, headers=head, json=payload)
            if res.status_code < 400:
                leaks.append((who, method, path, res.status_code))
        for path in ("/invoices", "/orders", "/payments", "/customers", f"/invoices?customerId={victim}", f"/orders?customerId={victim}", f"/payments?customerId={victim}"):
            res = client.get(API + path, headers=head)
            if res.status_code == 200 and any(str(x) in res.text for x in (victim, bill, order, payment)):
                leaks.append((who, "LIST", path, res.status_code))
        many = client.get(f"{API}/files/download-urls?ids={photo}", headers=head)
        if many.status_code == 200 and many.json()["items"]:
            leaks.append((who, "LIST", "/files/download-urls", 200))
        client.post(f"{API}/notifications/{note}/read", headers=head)
        client.delete(f"{API}/notifications/{note}", headers=head)
    assert osql("select read_at from notifications where id = :i", i=note)[0][0] is None, "someone else's notification was changed or removed"
    assert not leaks, leaks
