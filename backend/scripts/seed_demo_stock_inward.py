#!/usr/bin/env python3
"""STOCK-ONLY demo inward: exactly 3,000 cases of approved stock inward on the 27 existing products, through the real inventory API and approval workflow.

What it does: Office submits 5 inward documents ("[DEMO] D3K-3001" .. "[DEMO] D3K-3005") against the EXISTING suppliers and the EXISTING godown; the Admin approves them.
What it never does: no customers, users, orders, sales, bill requests, reservations, returns, vehicle loads, damage/corrections, prices, products, agency or any other write.

  Dry run (default, writes nothing but the two sign-in audit rows):   python3 scripts/seed_demo_stock_inward.py
  Execute:                                                              python3 scripts/seed_demo_stock_inward.py --execute

Target: INAIVO_API must be the production API below (or a local API 127.0.0.1/localhost for rehearsal). Passwords are typed at a hidden prompt (or read from
OFFICE_PHONE/OFFICE_PASSWORD/ADMIN_PHONE/ADMIN_PASSWORD for a local rehearsal only), never stored or printed. Idempotent: a re-run reconciles existing [DEMO] documents by reference
(skips APPROVED, approves PENDING, refuses on a mismatch or REJECTED one) and never creates a second copy. A timeout is never treated as a failure: the database state is re-read first.
"""
import getpass
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

PROJECT_REF = "kkelgkxcabujmqmqhxta"
PROD_API = "https://inaivo.onrender.com/api/v1"
API = (os.environ.get("INAIVO_API") or "").rstrip("/")
LOCAL = urllib.parse.urlparse(API).hostname in ("127.0.0.1", "localhost")
if API != PROD_API and not LOCAL:
    raise SystemExit(f"refusing: INAIVO_API must be {PROD_API} (or a local API for rehearsal), got {API or '(unset)'}")
EXECUTE = "--execute" in sys.argv
REF = "[DEMO] D3K-"

ALLOCATION = {
    "BIS-1L": 300, "BIS-500ML": 350, "BIS-250ML": 200, "BIS-2L": 150,
    "TILO-BLACK-200ML": 150, "TILO-LEMON-200ML": 100, "TILO-LIME-200ML": 80, "TILO-MANGO-200ML": 90, "TILO-ORANGE-200ML": 80,
    "CC-ORIGINAL-250ML": 200, "CC-ORIGINAL-740ML": 150, "CC-ORIGINAL-1.25L": 100, "CC-ORIGINAL-2.25L": 80, "CC-ZERO-300ML": 70,
    "SPR-250ML": 120, "SPR-740ML": 100, "SPR-1.25L": 80,
    "TU-250ML": 100, "TU-740ML": 90, "TU-1.25L": 60,
    "FAN-ORANGE-250ML": 80, "FAN-ORANGE-740ML": 70, "FAN-ORANGE-1.25L": 50,
    "LIM-250ML": 50, "MAZ-MANGO-250ML": 40, "MM-PULPY-ORANGE-250ML": 30, "KIN-CLUBSODA-750ML": 30,
}
assert len(ALLOCATION) == 27 and sum(ALLOCATION.values()) == 3000


def grp(*prefixes):
    return [(c, n) for c, n in ALLOCATION.items() if c.split("-")[0] in prefixes]


DOCS = [("3001", "A", grp("BIS")), ("3002", "B", grp("CC")), ("3003", "B", grp("SPR", "TU", "FAN")), ("3004", "A", grp("TILO")), ("3005", "A", grp("LIM", "MAZ", "MM", "KIN"))]
assert sorted(c for _, _, ls in DOCS for c, _ in ls) == sorted(ALLOCATION) and sum(n for _, _, ls in DOCS for _, n in ls) == 3000


def call(method, path, token=None, body=None):
    for _ in range(8):
        status, res = _call(method, path, token, body)
        if status != 429:
            return status, res
        time.sleep(12)
    return status, res


def _call(method, path, token=None, body=None):
    h = {"Content-Type": "application/json"}
    if token:
        h["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body is not None else None, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except ValueError:
            return e.code, {"raw": raw.decode(errors="replace")[:200]}


def ok(res, what):
    if res[0] not in (200, 201, 204):
        raise SystemExit(f"STOP: {what} failed: {res[0]} {json.dumps(res[1])[:300]}")
    return res[1]


def cred(role):
    phone = os.environ.get(f"{role}_PHONE") or input(f"{role.title()} phone/identifier: ").strip()
    pw = os.environ.get(f"{role}_PASSWORD") or getpass.getpass(f"{role.title()} password (hidden): ")
    return phone, pw


def login(role):
    phone, pw = cred(role)
    t = ok(call("POST", "/auth/login", None, {"identifier": phone, "password": pw}), f"{role} sign-in")["accessToken"]
    me = ok(call("GET", "/auth/me", t), f"{role} profile")
    return t, me


def pieces_of(row):
    for k in ("totalPieces", "quantityPieces", "pieces", "quantity"):
        if k in row and row[k] is not None:
            return int(row[k])
    return None


def godown_stock(tok):
    items = ok(call("GET", "/inventory/stock?limit=500", tok), "godown stock")["items"]
    return {r["productId"]: pieces_of(r) or 0 for r in items}


def movement_count(tok):
    r = ok(call("GET", "/inventory/movements?type=INWARD_APPROVED&limit=500", tok), "movements")
    return r["total"] if isinstance(r, dict) and "total" in r else len(r["items"] if isinstance(r, dict) else r)


VOLATILE = ("stock", "piece", "available", "reserved", "godown", "updated")


def catalogue_fingerprint(products):
    def clean(v):
        if isinstance(v, dict):
            return {k: clean(x) for k, x in sorted(v.items()) if not any(w in k.lower() for w in VOLATILE)}
        if isinstance(v, list):
            return [clean(x) for x in v]
        return v
    return hashlib.sha256(json.dumps(clean(sorted(products, key=lambda p: p["id"])), sort_keys=True).encode()).hexdigest()[:16]


print(f"Target: {API}  (project {PROJECT_REF})  mode: {'EXECUTE' if EXECUTE else 'DRY RUN (no writes)'}")
office, me_o = login("OFFICE")
admin, me_a = login("ADMIN")
print(f"Office account: role {me_o['role']}; Admin account: role {me_a['role']}")
if me_o["role"] not in ("OFFICE_STAFF", "ADMIN") or me_a["role"] != "ADMIN":
    raise SystemExit("STOP: the first login must be an Office/Admin account that may submit inwards and the second must be the Admin")
if me_o["id"] == me_a["id"]:
    raise SystemExit("STOP: maker-checker: the submitting account and the approving Admin must be different accounts")

# ---- read-only preflight ---------------------------------------------------------------------------------------------------------------------------------------
products_raw = ok(call("GET", "/products?status=ALL&limit=500", admin), "products")
by_code = {p["productCode"]: p for p in products_raw}
problems = [c for c in ALLOCATION if c not in by_code or by_code[c]["status"] != "APPROVED"]
if problems:
    raise SystemExit(f"STOP: not all 27 products exist and are APPROVED: {problems}")
ppc = {c: int(by_code[c]["piecesPerCase"]) for c in ALLOCATION}
expected = {by_code[c]["id"]: ALLOCATION[c] * ppc[c] for c in ALLOCATION}
total_pieces = sum(expected.values())
print(f"Distribution check: {len(ALLOCATION)} products, {sum(ALLOCATION.values())} cases, {total_pieces} pieces (case sizes used: {sorted(set(ppc.values()))})")
if total_pieces != 64470:
    raise SystemExit(f"STOP: expected 64470 pieces from the verified production case sizes, computed {total_pieces}")
godowns = [loc for loc in ok(call("GET", "/inventory/locations", admin), "locations") if loc["locationType"] == "GODOWN" and loc["active"]]
if len(godowns) != 1:
    raise SystemExit(f"STOP: expected exactly one active godown, found {len(godowns)}")
GODOWN = godowns[0]["id"]
sup = ok(call("GET", "/inventory/suppliers", admin), "suppliers")
SUP = {}
for key in ("A", "B"):
    m = [s for s in sup if f"Supplier {key}" in s["name"]]
    if len(m) != 1:
        raise SystemExit(f"STOP: expected exactly one existing supplier matching 'Supplier {key}', found {len(m)}")
    SUP[key] = m[0]["id"]
pre_stock, pre_moves, pre_fp = godown_stock(admin), movement_count(admin), catalogue_fingerprint(products_raw)
pre_inwards = ok(call("GET", "/inventory/inwards?limit=200", admin), "inwards")["total"]
print(f"Pre-state: godown '{godowns[0]['name']}', {len(pre_stock)} stocked products, {sum(pre_stock.values())} pieces on hand, {pre_moves} inward movements, {pre_inwards} inward documents, catalogue fingerprint {pre_fp}")


def find(ref):
    items = ok(call("GET", "/inventory/inwards?search=" + urllib.parse.quote(ref.split("] ")[1]) + "&limit=50", admin), "find inward")["items"]
    return [i for i in items if (i.get("supplierInvoiceNumber") or "") == ref]


def doc_items(iid):
    d = ok(call("GET", f"/inventory/inwards/{iid}", admin), "inward")
    return {i["productId"]: int(i["totalPieces"]) for i in d["items"]}, d["status"]


plan = []
for num, s, lines in DOCS:
    ref = REF + num
    exp = {by_code[c]["id"]: n * ppc[c] for c, n in lines}
    found = find(ref)
    if len(found) > 1:
        raise SystemExit(f"STOP: {ref} exists {len(found)} times; reconcile by hand")
    state = "NEW"
    if found:
        items, status = doc_items(found[0]["id"])
        if items != exp:
            raise SystemExit(f"STOP: existing {ref} ({status}) does not match the plan; not touching it")
        if status == "REJECTED":
            raise SystemExit(f"STOP: existing {ref} was REJECTED; decide by hand")
        state = status
    plan.append((ref, s, lines, exp, state, found[0]["id"] if found else None))
    print(f"  {ref}: supplier {s}, {len(lines)} products, {sum(n for _, n in lines)} cases, {sum(exp.values())} pieces -> {'will create + approve' if state == 'NEW' else 'exists ' + state}")
if not EXECUTE:
    print("\nDRY RUN complete. Nothing was written (apart from the two sign-in audit rows). Re-run with --execute to upload.")
    raise SystemExit(0)
if not LOCAL:
    if input(f"\nType  UPLOAD 3000 CASES TO {PROJECT_REF}  to proceed: ").strip() != f"UPLOAD 3000 CASES TO {PROJECT_REF}":
        raise SystemExit("not confirmed; nothing written")

# ---- execute: Office submits, Admin approves ---------------------------------------------------------------------------------------------------------------------------
for ref, s, lines, exp, state, iid in plan:
    if state == "NEW":
        body = {"supplierId": SUP[s], "supplierInvoiceNumber": ref, "godownId": GODOWN, "notes": "[DEMO] demonstration stock inward",
                "items": [{"productId": by_code[c]["id"], "cases": n, "loose": 0, "unitCost": 0} for c, n in lines]}
        try:
            status, res = _call("POST", "/inventory/inwards", office, body)
        except Exception as e:                       # a timeout does not mean failure: read the real state before anything else
            status, res = None, str(e)
        if status != 201:
            for _ in range(6):
                time.sleep(5)
                f = find(ref)
                if f:
                    break
            else:
                f = []
            if len(f) != 1:
                raise SystemExit(f"STOP at {ref}: submit result unknown/failed ({status} {str(res)[:200]}). Not retrying blindly: re-run this script, it reconciles first.")
            iid = f[0]["id"]
        else:
            iid = res["id"]
        state = "PENDING"
        print(f"  submitted {ref}")
    if state == "PENDING":
        try:
            status, res = _call("POST", f"/inventory/inwards/{iid}/decision", admin, {"approve": True})
        except Exception as e:
            status, res = None, str(e)
        _, st = doc_items(iid)
        if st != "APPROVED":
            raise SystemExit(f"STOP at {ref}: approval did not take effect ({status} {str(res)[:200]}); status is {st}. Re-run to reconcile.")
        print(f"  approved  {ref}")
    else:
        print(f"  already approved {ref}")

# ---- verification from the live API -----------------------------------------------------------------------------------------------------------------------------------
print("\n=== VERIFICATION (live API) ===")
post_stock = godown_stock(admin)
bad = []
posted_now = {pid: n for ref, s, lines, exp, state, iid in plan if state in ("NEW", "PENDING") for pid, n in exp.items()}   # only documents approved by THIS run move stock now
for code in ALLOCATION:
    pid = by_code[code]["id"]
    delta = post_stock.get(pid, 0) - pre_stock.get(pid, 0)
    if delta != posted_now.get(pid, 0):
        bad.append((code, pre_stock.get(pid, 0), post_stock.get(pid, 0), posted_now.get(pid, 0)))
extra = [p for p in post_stock if p not in expected and post_stock[p] != pre_stock.get(p, 0)]
print(f"godown balance change per product vs approved inward: {'ALL 27 OK' if not bad else bad}; other products changed: {len(extra)}")
inward_total = sum(expected.values())
print(f"demonstration inward pieces: {inward_total}; godown pieces before {sum(pre_stock.values())}, after {sum(post_stock.values())} (pre-existing stock reported separately)")
docs = [(ref, ok(call('GET', f'/inventory/inwards/{find(ref)[0]["id"]}', admin), 'doc')) for ref, *_ in plan]
for ref, d in docs:
    print(f"  {ref}: {d['status']}  {sum(int(i['totalPieces']) for i in d['items'])} pieces  approved_by={d.get('approvedByName')}")
print(f"inward movements: before {pre_moves}, after {movement_count(admin)}")
rec = call("GET", "/inventory/reconciliation", admin)
print("server reconciliation:", json.dumps(rec[1])[:400] if rec[0] == 200 else f"unavailable ({rec[0]})")
post_products = ok(call("GET", "/products?status=ALL&limit=500", admin), "products")
print(f"catalogue fingerprint before {pre_fp} / after {catalogue_fingerprint(post_products)}: {'UNCHANGED' if pre_fp == catalogue_fingerprint(post_products) else 'DIFFERS - investigate'}")
print(f"inward documents total: before {pre_inwards}, after {ok(call('GET', '/inventory/inwards?limit=200', admin), 'inwards')['total']}")
print("DONE")
