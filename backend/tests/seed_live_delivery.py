"""Phase 12.3B: leaves a realistic delivery scenario in the disposable local test database so the REAL apps can be exercised against a running backend.
NOT collected by the normal suite (the file name does not start with test_). Run on purpose:

    cd backend && INAIVO_LIVE_SEED=1 python3 -m pytest tests/seed_live_delivery.py -q -p no:cacheprovider

It rebuilds the local `inaivo_test` database (as every test run does), creates the data with the same helpers the tests use, gives each demo user a fresh random password
and writes them ONLY to ../.dev/live_accounts.txt (mode 600, git-ignored). Nothing is printed. It cannot reach Supabase: tests/conftest.py pins the local database."""
import json
import os
import secrets
import stat
import uuid
from pathlib import Path

import pytest

from app.security.passwords import hash_password
from tests.conftest import osql
from tests.test_deliveries_phase1 import key
from tests.test_dispatch import bill, create, product, route, shop
from tests.test_invoices import L, agency  # noqa: F401


@pytest.mark.skipif(os.environ.get("INAIVO_LIVE_SEED") != "1", reason="set INAIVO_LIVE_SEED=1 to leave live demo data in the local test database")
def test_seed_live_delivery_scenario(client, world, agency):
    r = route("Live Route")
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=world.salesman, r=r)
    s2 = osql("insert into users (full_name, phone, password_hash, role, email) values ('Second Salesman', :p, 'x', 'SALESMAN', :e) returning id",
              p="9" + str(uuid.uuid4().int)[:9], e=f"second.{uuid.uuid4().hex[:6]}@example.com")[0][0]
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=s2, r=r)
    shops = {n: shop(world, n, r, ph) for n, ph in (("Sri Murugan Stores", "9444400001"), ("Lakshmi Traders", "9444400002"), ("Annai Provisions", "9444400003"))}
    biscuit, soap, oil = product(world, 24, "960.00"), product(world, 12, "480.00"), product(world, 6, "1200.00")
    osql("update products set name = 'Marie Biscuit 24 pk' where id = :p", p=biscuit); osql("update products set name = 'Bath Soap 12 pk' where id = :p", p=soap); osql("update products set name = 'Sunflower Oil 1 L' where id = :p", p=oil)
    lines = lambda: [L(biscuit, cases=2, pieces=3), L(soap, cases=1), L(oil, pieces=4)]   # noqa: E731  three products on every invoice
    plan = [("UPI", "Sri Murugan Stores"), ("ZERO", "Sri Murugan Stores"), ("CASH", "Lakshmi Traders"), ("RETRY", "Lakshmi Traders"), ("BANK", "Annai Provisions"), ("SPARE", "Annai Provisions")]
    invs = {tag: bill(client, world, shops[n], lines()) for tag, n in plan}
    d = create(client, world, [i["id"] for i in invs.values()], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    rows = osql("select d.id, i.invoice_number from deliveries d join invoices i on i.id = d.invoice_id where d.dispatch_id = :x", x=d.json()["id"])
    by_no = {str(n): str(i) for i, n in rows}

    # fresh random passwords for the demo users; the file is the only place they are written
    accounts = {"ADMIN": world.admin, "OFFICE_STAFF": world.office, "SALESMAN": world.salesman, "SALESMAN2": s2, "CUSTOMER": osql("select user_id from customers where id = :c", c=shops["Sri Murugan Stores"])[0][0]}
    lines_out = []
    for role, uid in accounts.items():
        pw = secrets.token_urlsafe(12)
        osql("update users set password_hash = :h where id = :u", h=hash_password(pw), u=uid)
        lines_out.append(f"{role}|{osql('select phone from users where id = :u', u=uid)[0][0]}|{pw}")
    out = Path(__file__).resolve().parents[2] / ".dev"
    out.mkdir(exist_ok=True)
    f = out / "live_accounts.txt"
    f.write_text("\n".join(lines_out) + "\n"); f.chmod(stat.S_IRUSR | stat.S_IWUSR)
    (out / "live_scenario.json").write_text(json.dumps({tag: {"invoiceNumber": inv["invoiceNumber"], "total": str(inv["grandTotal"]), "deliveryId": by_no[inv["invoiceNumber"]], "shop": n}
                                                         for (tag, n), inv in zip(plan, invs.values())}, indent=1))
