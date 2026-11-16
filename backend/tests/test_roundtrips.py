"""How many database round trips a request costs. Production's database is an ocean away from the server (about 170 ms each), so the count is the speed."""
import pytest
from sqlalchemy import event

from app.core.db import engine
from app.main import app
from app.storage.supabase import get_storage
from tests.fake_storage import Fake
from tests.test_api_access import IMAGE_BYTES, hdr, tok, up


class Counter:
    def __init__(self):
        self.n = 0
        self.e = engine()
    def hit(self, *a, **k):
        self.n += 1
    def checkout(self, *a, **k):
        if getattr(self.e.pool, "_pre_ping", False):
            self.n += 1                                   # a "select 1" before the connection is used
    def __enter__(self):
        event.listen(self.e, "before_cursor_execute", self.hit); event.listen(self.e, "commit", self.hit); event.listen(self.e, "rollback", self.hit)
        event.listen(self.e.pool, "checkout", self.checkout)
        return self
    def __exit__(self, *a):
        event.remove(self.e, "before_cursor_execute", self.hit); event.remove(self.e, "commit", self.hit); event.remove(self.e, "rollback", self.hit)
        event.remove(self.e.pool, "checkout", self.checkout)


@pytest.fixture
def fake():
    f = Fake()
    app.dependency_overrides[get_storage] = lambda: f.storage
    yield f
    app.dependency_overrides.pop(get_storage, None)


def _image(client, fake, token):
    b = up(client, token, "product_image", "p.png", "image/png", size=1000).json()
    key = f"{b['bucket']}/{b['path']}"
    fake.objects[key], fake.data[key] = {"size": 1000, "content_type": "image/png"}, IMAGE_BYTES["image/png"]
    assert client.post(f"/api/v1/files/{b['fileId']}/confirm", headers=hdr(token)).status_code == 200
    return b["fileId"]


def test_round_trips_per_request(client, world, fake):
    admin = tok(client, world, "admin")
    ids = [_image(client, fake, admin) for _ in range(12)]
    client.get("/api/v1/products", headers=hdr(admin))                      # warm: the pool already holds a connection
    out = {}
    for name, url in (("GET /products", "/api/v1/products"), ("GET /masters/categories", "/api/v1/masters/categories"), ("GET /files/{id}/download-url x1", f"/api/v1/files/{ids[0]}/download-url")):
        with Counter() as c:
            assert client.get(url, headers=hdr(admin)).status_code == 200
        out[name] = c.n
    with Counter() as c:
        for i in ids:
            assert client.get(f"/api/v1/files/{i}/download-url", headers=hdr(admin)).status_code == 200
    out["12 pictures, one request each"] = c.n
    with Counter() as c:
        r = client.get("/api/v1/files/download-urls", params={"ids": ",".join(ids)}, headers=hdr(admin))
        assert r.status_code == 200 and len(r.json()["items"]) == 12
    out["12 pictures, one batched request"] = c.n
    print("\nROUND TRIPS", out)
    assert out["GET /products"] <= 10 and out["GET /masters/categories"] <= 5 and out["GET /files/{id}/download-url x1"] <= 5   # before: 16, 9 and 9
    assert out["12 pictures, one batched request"] <= 5                                                                  # before: 108 for the same twelve pictures
