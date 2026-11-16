"""Wall-clock time of the same requests when every database statement costs 170 ms (what Render -> Supabase costs in production)."""
import os
import time

import pytest
from sqlalchemy import event

from app.core.db import engine
from tests.test_api_access import hdr, tok
from tests.test_roundtrips import _image, fake  # noqa: F401

RTT = float(os.environ.get("INAIVO_RTT_MS", "0")) / 1000


@pytest.mark.skipif(not RTT, reason="probe only")
def test_latency_probe(client, world, fake):
    admin = tok(client, world, "admin")
    ids = [_image(client, fake, admin) for _ in range(12)]
    client.get("/api/v1/products", headers=hdr(admin))
    e = engine(); slow = lambda *a, **k: time.sleep(RTT)
    for ev in ("before_cursor_execute", "commit", "rollback"):
        event.listen(e, ev, slow)
    out = {}
    def timed(name, fn):
        t = time.perf_counter(); fn(); out[name] = round((time.perf_counter() - t) * 1000)
    timed("GET /products", lambda: client.get("/api/v1/products", headers=hdr(admin)))
    timed("GET /masters/categories", lambda: client.get("/api/v1/masters/categories", headers=hdr(admin)))
    timed("1 picture link", lambda: client.get(f"/api/v1/files/{ids[0]}/download-url", headers=hdr(admin)))
    timed("12 picture links, one request each, in sequence", lambda: [client.get(f"/api/v1/files/{i}/download-url", headers=hdr(admin)) for i in ids])
    if any(r.path == "/api/v1/files/download-urls" for r in client.app.routes):
        timed("12 picture links, one batched request", lambda: client.get("/api/v1/files/download-urls", params={"ids": ",".join(ids)}, headers=hdr(admin)))
    print("\nLATENCY_MS", out)
