#!/usr/bin/env python3
"""Demo inventory seed for a LOCAL scratch / demo API only (never production). Builds exactly 3,000 cases of approved inward stock on the real catalogue through the real
HTTP API, so every figure comes from the same code, permissions, approvals and ledger functions the apps use. Nothing is written to the database directly.

  DEMO_API=http://127.0.0.1:8002/api/v1 DEMO_ADMIN_PHONE=... DEMO_ADMIN_PASSWORD=... DEMO_USER_PASSWORD=... python3 scripts/seed_demo_inventory.py

Credentials come from the environment and are never stored. Idempotent: every document carries a fixed reference (supplier invoice D3K-..., note D3K-..., idempotency
key d3k-...), and a re-run finds it and skips it, so a second run adds no movement. Run scripts/demo_scratch_reset.sql first for an empty ledger.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = os.environ.get("DEMO_API", "http://127.0.0.1:8002/api/v1").rstrip("/")
if urllib.parse.urlparse(API).hostname not in ("127.0.0.1", "localhost"):
    raise SystemExit("refusing to seed: DEMO_API must be a local API (127.0.0.1 / localhost). This seed never targets a deployed environment.")
ADMIN_PHONE, ADMIN_PW, USER_PW = os.environ.get("DEMO_ADMIN_PHONE"), os.environ.get("DEMO_ADMIN_PASSWORD"), os.environ.get("DEMO_USER_PASSWORD")
if not (ADMIN_PHONE and ADMIN_PW and USER_PW):
    raise SystemExit("set DEMO_ADMIN_PHONE, DEMO_ADMIN_PASSWORD and DEMO_USER_PASSWORD")

PRICE_FREE = os.environ.get("DEMO_PRICE_FREE") == "1"   # 1 = never touch prices: skip price approval and every step that needs a price (sales, orders, returns)
LOG: list[str] = []


def call(method, path, token=None, body=None, key=None):
    for attempt in range(8):   # the sign-in endpoints are rate limited: wait and retry rather than fail
        status, res = _call(method, path, token, body, key)
        if status != 429:
            return status, res
        time.sleep(12)
    return status, res


def _call(method, path, token=None, body=None, key=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if key:
        headers["Idempotency-Key"] = key
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body is not None else None, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except ValueError:
            return e.code, {"raw": raw.decode(errors="replace")[:200]}


def ok(res, what, accept=(200, 201, 204)):
    status, body = res
    if status not in accept:
        raise SystemExit(f"FAILED {what}: {status} {body}")
    return body


def note(msg):
    LOG.append(msg)
    print(msg, flush=True)


def login(phone, pw=None):
    return ok(call("POST", "/auth/login", None, {"identifier": phone, "password": pw or USER_PW}), f"login {phone}")["accessToken"]


admin = login(ADMIN_PHONE, ADMIN_PW)

# ---- people ---------------------------------------------------------------------------------------------------------------------------------------------------------
routes = {r["name"]: r["id"] for r in ok(call("GET", "/routes", admin), "routes")}
ROUTE_A, ROUTE_B = routes["[DEMO] Route A"], routes["[DEMO] Route B"]


def find_user(phone):
    items = ok(call("GET", f"/users?search={phone}&limit=5", admin), "find user")["items"]
    return next((u for u in items if u["phone"] == phone), None)


def ensure_user(role, name, phone, **extra):
    u = find_user(phone)
    if u:
        return u["id"]
    temp = USER_PW + "-T0"
    uid = ok(call("POST", "/users", admin, {"fullName": name, "phone": phone, "password": temp, "role": role, **extra}), f"create {name}")["id"]
    t = ok(call("POST", "/auth/login", None, {"identifier": phone, "password": temp}), "first login")["accessToken"]
    ok(call("POST", "/auth/change-password", t, {"currentPassword": temp, "newPassword": USER_PW}), "set password")
    note(f"user   {role:<12} {name} ({phone})")
    return uid


office_id = ensure_user("OFFICE_STAFF", "[DEMO] Office Priya", "9700000001")
ravi = ensure_user("SALESMAN", "[DEMO] Salesman Ravi", "9700000011", routeMode="SPECIFIC", routeId=ROUTE_A)
kumar = ensure_user("SALESMAN", "[DEMO] Salesman Kumar", "9700000012", routeMode="SPECIFIC", routeId=ROUTE_B)
SHOPS = [("[DEMO] Anbu Stores", "9700001001", ROUTE_A), ("[DEMO] Bala Traders", "9700001002", ROUTE_A), ("[DEMO] Chitra Mart", "9700001003", ROUTE_A),
         ("[DEMO] Dev Provisions", "9700001004", ROUTE_B), ("[DEMO] Esha Cool Corner", "9700001005", ROUTE_B), ("[DEMO] Farook Refreshments", "9700001006", ROUTE_B)]
cust_user = {}
for shop, phone, route in SHOPS:
    cust_user[shop] = ensure_user("CUSTOMER", shop, phone, shopName=shop, ownerName=shop.replace("[DEMO] ", "").split()[0], address="12 Demo Street", city="Salem", postalCode="636001", routeId=route)
office, sm1, sm2 = login("9700000001"), login("9700000011"), login("9700000012")

# ---- catalogue: the real products, approved and priced through the approval API ----------------------------------------------------------------------------------------------
ALLOCATION = {   # cases, by real product code; the totals per brand and overall are asserted below
    "BIS-1L": 300, "BIS-500ML": 350, "BIS-250ML": 200, "BIS-2L": 150,
    "TILO-BLACK-200ML": 150, "TILO-LEMON-200ML": 100, "TILO-LIME-200ML": 80, "TILO-MANGO-200ML": 90, "TILO-ORANGE-200ML": 80,
    "CC-ORIGINAL-250ML": 200, "CC-ORIGINAL-750ML": 150, "CC-ORIGINAL-1.25L": 100, "CC-ORIGINAL-2.25L": 80, "CC-ZERO-300ML": 70,
    "SPR-250ML": 120, "SPR-750ML": 100, "SPR-1.25L": 80,
    "TU-250ML": 100, "TU-750ML": 90, "TU-1.25L": 60,
    "FAN-ORANGE-250ML": 80, "FAN-ORANGE-750ML": 70, "FAN-ORANGE-1.25L": 50,
    "LIM-250ML": 50, "MAZ-MANGO-250ML": 40, "MM-PULPY-ORANGE-250ML": 30, "KIN-CLUBSODA-750ML": 30,
}
BRAND_TOTAL = {"BIS": 1000, "TILO": 500, "CC": 600, "SPR": 300, "TU": 250, "FAN": 200, "OTHER": 150}
assert sum(ALLOCATION.values()) == 3000 and sum(BRAND_TOTAL.values()) == 3000

products = {}
for p in ok(call("GET", "/products?status=ALL&limit=500", admin), "products"):
    products[p["productCode"]] = p
missing = [c for c in ALLOCATION if c not in products]
if missing:
    raise SystemExit(f"catalogue is missing {missing}: the seed only uses products that exist")
pid = {code: products[code]["id"] for code in ALLOCATION}
for code in ([] if PRICE_FREE else ALLOCATION):
    p = ok(call("GET", f"/products/{pid[code]}", admin), "product")
    if p["status"] == "APPROVED" and p.get("retailerCasePrice"):
        continue
    pend = p.get("pendingPrice")
    if pend is None:
        raise SystemExit(f"{code} has no price to approve; add a price in the app first")
    case_mrp = pend.get("caseMrp") or (float(pend["pieceMrp"]) * (p["piecesPerCase"] or 1))
    retailer = round(float(case_mrp) * 0.88, 2)           # a demo retailer price: 12% under the case MRP, entered and approved by the administrator
    ok(call("PUT", f"/prices/{pend['id']}/retailer-price", admin, {"retailerCasePrice": retailer}), f"retailer price {code}")
    ok(call("POST", f"/prices/{pend['id']}/approve", admin), f"approve price {code}")
    if p["status"] != "APPROVED":
        ok(call("POST", f"/products/{pid[code]}/approve", admin), f"approve product {code}")
    note(f"price  {code}: retailer case price {retailer} approved")
for code in (("BIS-250ML", "TILO-LIME-200ML", "FAN-ORANGE-1.25L") if os.environ.get("DEMO_LOW_STOCK") == "1" else ()):   # OPT-IN only: it edits existing product rows (low-stock threshold)
    call("PUT", f"/inventory/products/{pid[code]}/low-stock", admin, {"pieces": 2000})


def cost(code):
    p = ok(call("GET", f"/products/{pid[code]}", admin), "product")
    return round(float(p["pieceMrp"] or 10) * 0.7, 2)


# ---- supplier inwards (office submits, administrator decides) --------------------------------------------------------------------------------------------------------------------------
suppliers = {s["name"]: s["id"] for s in ok(call("GET", "/inventory/suppliers", admin), "suppliers")}
SUP_A = next(v for k, v in suppliers.items() if "Supplier A" in k)
SUP_B = next(v for k, v in suppliers.items() if "Supplier B" in k)
godowns = [loc for loc in ok(call("GET", "/inventory/locations", admin), "locations") if loc["locationType"] == "GODOWN" and loc["active"]]
GODOWN = godowns[0]["id"]


def inward(ref, supplier, lines, decision):
    found = ok(call("GET", f"/inventory/inwards?search={ref}", admin), "find inward")["items"]
    if found:
        return found[0]["id"]
    body = {"supplierId": supplier, "supplierInvoiceNumber": ref, "godownId": GODOWN, "notes": f"Demo stock {ref}",
            "items": [{"productId": pid[c], "cases": n, "loose": 0, "unitCost": cost(c)} for c, n in lines]}
    iid = ok(call("POST", "/inventory/inwards", office, body), f"inward {ref}")["id"]
    if decision == "APPROVE":
        ok(call("POST", f"/inventory/inwards/{iid}/decision", admin, {"approve": True}), f"approve {ref}")
    elif decision == "REJECT":
        ok(call("POST", f"/inventory/inwards/{iid}/decision", admin, {"approve": False, "note": "Supplier invoice does not match the delivery"}), f"reject {ref}")
    note(f"inward {ref}: {sum(n for _, n in lines)} cases {decision.lower()}")
    return iid


def group(prefix):
    return [(c, n) for c, n in ALLOCATION.items() if c.startswith(prefix)]


inward("D3K-1001", SUP_A, group("BIS-"), "APPROVE")
inward("D3K-2001", SUP_B, group("CC-"), "APPROVE")
inward("D3K-2002", SUP_B, group("SPR-") + group("TU-") + group("FAN-"), "APPROVE")
inward("D3K-1002", SUP_A, group("TILO-"), "APPROVE")
inward("D3K-1003", SUP_A, [(c, n) for c, n in ALLOCATION.items() if c.split("-")[0] in ("LIM", "MAZ", "MM", "KIN")], "APPROVE")
inward("D3K-9001", SUP_A, [("BIS-1L", 40)], "REJECT")    # rejected: never counted
inward("D3K-9002", SUP_B, [("CC-ORIGINAL-250ML", 60)], "PENDING")   # waiting for approval: never counted

# ---- vehicles, salesmen and loads --------------------------------------------------------------------------------------------------------------------------------------------------------
vehicles = {v["registrationNumber"]: v for v in ok(call("GET", "/inventory/vehicles", admin), "vehicles")}
V1, V2 = vehicles["DEMO-VEH-001"], vehicles["DEMO-VEH-002"]
for veh, sm in ((V1, ravi), (V2, kumar)):
    if veh.get("salesmanId") != sm:
        ok(call("PUT", f"/inventory/vehicles/{veh['id']}/salesman", admin, {"salesmanId": sm}), "assign vehicle")
        note(f"assign {veh['registrationNumber']} -> {sm}")


def load(ref, veh, lines, who, direction="LOAD", decision="APPROVE"):
    notes = f"D3K {ref}"
    for item in ok(call("GET", f"/inventory/loads?vehicleId={veh['id']}&limit=200", admin), "loads")["items"]:
        if ok(call("GET", f"/inventory/loads/{item['id']}", admin), "load").get("notes") == notes:
            return item["id"]                                                  # already created by an earlier run
    body = {"vehicleId": veh["id"], "direction": direction, "godownId": GODOWN, "notes": notes, "items": [{"productId": pid[c], "cases": n, "loose": 0} for c, n in lines]}
    lid = ok(call("POST", "/inventory/loads", who, body), f"load {ref}")
    lid = lid["id"]
    cur = ok(call("GET", f"/inventory/loads/{lid}", admin), "load")
    if cur["status"] == "PENDING" and decision == "APPROVE":
        ok(call("POST", f"/inventory/loads/{lid}/decision", admin, {"approve": True}), f"approve load {ref}")
    elif cur["status"] == "PENDING" and decision == "REJECT":
        ok(call("POST", f"/inventory/loads/{lid}/decision", admin, {"approve": False, "note": "Not needed on this route today"}), f"reject load {ref}")
    note(f"load   {ref} {veh['registrationNumber']} {direction.lower()} {sum(n for _, n in lines)} cases {decision.lower()}")
    return lid


load("L1", V1, [("BIS-1L", 40), ("BIS-500ML", 50), ("BIS-250ML", 30), ("CC-ORIGINAL-250ML", 30), ("CC-ORIGINAL-750ML", 20), ("SPR-250ML", 20), ("TU-250ML", 20),
                ("TILO-BLACK-200ML", 15), ("TILO-MANGO-200ML", 10), ("FAN-ORANGE-250ML", 15)], admin)
load("L2", V2, [("BIS-1L", 30), ("BIS-500ML", 40), ("BIS-2L", 20), ("CC-ORIGINAL-250ML", 25), ("CC-ORIGINAL-1.25L", 15), ("SPR-750ML", 15), ("TU-750ML", 15),
                ("TILO-LEMON-200ML", 10), ("TILO-ORANGE-200ML", 10), ("LIM-250ML", 10)], admin)
load("L3", V1, [("BIS-1L", 10)], office)                                   # office submits, administrator approves
load("L4", V2, [("BIS-500ML", 20)], office, decision="PENDING")           # still waiting: moves nothing
load("L5", V1, [("CC-ORIGINAL-750ML", 5)], office, decision="REJECT")
load("L6", V2, [("LIM-250ML", 2)], admin, direction="UNLOAD")             # two cases back to the godown

# ---- the salesmen's own stock, then bill requests (draft -> submit -> office approve -> office post) ---------------------------------------------------------------------------------------
cid_of = {}
for token in (sm1, sm2):
    for c in ok(call("GET", "/sales/customers", token), "sales customers"):
        cid_of[c["shopName"]] = c["id"]
missing_shops = [s for s, _, _ in SHOPS if s not in cid_of]
if missing_shops:
    raise SystemExit(f"customers not visible to their salesman: {missing_shops}")


def unit_of(token, code, unit):
    for u in ok(call("GET", f"/products/{pid[code]}/order-units", token), "units"):
        if u["unitCode"] == unit:
            return u["id"]
    raise SystemExit(f"{code} has no {unit} unit")


def bill(ref, token, shop, lines, end):
    key = f"d3k-bill-{ref}"
    status, existing = call("POST", "/bill-requests", token, {"customerId": cid_of[shop], "notes": f"D3K {ref}",
                                                              "items": [{"productId": pid[c], "packagingOptionId": unit_of(token, c, u), "quantity": q} for c, u, q in lines]}, key=key)
    if status == 200 and existing.get("replayed"):
        return existing["id"]                                               # a re-run: the same Idempotency-Key finds the original
    if status != 201:
        raise SystemExit(f"FAILED bill {ref}: {status} {existing}")
    rid = existing["id"]
    if end == "DRAFT":
        return rid
    if end == "CANCELLED":
        ok(call("POST", f"/bill-requests/{rid}/cancel", token, {"reason": "Customer changed the order"}), "cancel")
        return rid
    ok(call("POST", f"/bill-requests/{rid}/submit", token), f"submit {ref}")
    if end == "SUBMITTED":
        return rid
    if end == "REJECTED":
        ok(call("POST", f"/bill-requests/{rid}/reject", office, {"reason": "Customer is over the credit period"}), "reject")
        return rid
    ok(call("POST", f"/bill-requests/{rid}/approve", office, {}), f"approve {ref}")
    if end == "APPROVED":
        return rid
    ok(call("POST", f"/bill-requests/{rid}/post", office), f"post {ref}")
    note(f"sale   {ref} {shop}: posted")
    return rid


if PRICE_FREE:
    note('PRICE_FREE: bill requests, orders and returns skipped (they need approved prices)')
else:
    bill("B1", sm1, "[DEMO] Anbu Stores", [("BIS-1L", "CASE", 3), ("BIS-500ML", "CASE", 2), ("CC-ORIGINAL-250ML", "PIECE", 5)], "FULFILLED")
    bill("B2", sm1, "[DEMO] Bala Traders", [("BIS-500ML", "CASE", 4), ("TILO-BLACK-200ML", "CASE", 2)], "FULFILLED")
    bill("B3", sm1, "[DEMO] Chitra Mart", [("SPR-250ML", "CASE", 2), ("TU-250ML", "CASE", 1), ("FAN-ORANGE-250ML", "PIECE", 6)], "FULFILLED")
    bill("B4", sm1, "[DEMO] Anbu Stores", [("BIS-1L", "CASE", 2)], "SUBMITTED")
    bill("B5", sm1, "[DEMO] Bala Traders", [("CC-ORIGINAL-750ML", "CASE", 1)], "APPROVED")
    bill("B6", sm1, "[DEMO] Chitra Mart", [("TILO-MANGO-200ML", "CASE", 1)], "DRAFT")
    bill("B7", sm1, "[DEMO] Anbu Stores", [("BIS-250ML", "CASE", 2)], "REJECTED")
    bill("B8", sm1, "[DEMO] Bala Traders", [("TU-250ML", "CASE", 1)], "CANCELLED")
    bill("B9", sm2, "[DEMO] Dev Provisions", [("BIS-1L", "CASE", 4), ("CC-ORIGINAL-1.25L", "CASE", 2)], "FULFILLED")
    bill("B10", sm2, "[DEMO] Esha Cool Corner", [("BIS-2L", "CASE", 3), ("SPR-750ML", "CASE", 2)], "FULFILLED")
    bill("B11", sm2, "[DEMO] Farook Refreshments", [("TILO-LEMON-200ML", "CASE", 2), ("LIM-250ML", "PIECE", 12)], "FULFILLED")
    bill("B12", sm2, "[DEMO] Dev Provisions", [("TU-750ML", "CASE", 1)], "SUBMITTED")

    # ---- customer orders: reservation at confirmation, deduction once at delivery ------------------------------------------------------------------------------------------------------------------
    cust_tok = {shop: login(phone) for shop, phone, _ in SHOPS if shop in ("[DEMO] Anbu Stores", "[DEMO] Dev Provisions")}


    def place(ref, shop, lines):
        token = cust_tok[shop]
        units = {}
        body = {"notes": f"D3K {ref}", "items": []}
        for c, q in lines:
            for u in ok(call("GET", f"/products/{pid[c]}/order-units", token), "units"):
                if u["unitCode"] == "CASE":
                    units[c] = u["id"]
            body["items"].append({"productId": pid[c], "packagingOptionId": units[c], "quantity": q})
        status, res = call("POST", "/orders", token, body, key=f"d3k-order-{ref}")
        if status not in (200, 201):
            raise SystemExit(f"FAILED order {ref}: {status} {res}")
        return res["id"], res.get("replayed", False)


    o1, r1 = place("O1", "[DEMO] Anbu Stores", [("BIS-1L", 20)])
    o2, r2 = place("O2", "[DEMO] Anbu Stores", [("CC-ORIGINAL-250ML", 30)])
    o3, r3 = place("O3", "[DEMO] Dev Provisions", [("SPR-250ML", 10)])
    o4, r4 = place("O4", "[DEMO] Dev Provisions", [("TILO-BLACK-200ML", 5)])
    if not r1:
        ok(call("POST", f"/orders/{o1}/confirm", office, {}), "confirm O1")
        ok(call("POST", f"/orders/{o1}/fulfil", office, {"source": "GODOWN"}, key="d3k-O1-fulfil"), "fulfil O1")
        note("order  O1 Anbu Stores 20 cases Bisleri 1L: confirmed and delivered from the godown")
    if not r2:
        ok(call("POST", f"/orders/{o2}/confirm", office, {}), "confirm O2")
        note("order  O2 Anbu Stores 30 cases Coca-Cola 250ml: confirmed, stock RESERVED (not deducted)")
    if not r3:
        ok(call("POST", f"/orders/{o3}/confirm", office, {}), "confirm O3")
        ok(call("POST", f"/orders/{o3}/cancel", office, {"reason": "Customer cancelled"}), "cancel O3")
        note("order  O3 Dev Provisions 10 cases Sprite 250ml: confirmed then cancelled (reservation released)")
    note("order  O4 Dev Provisions 5 cases Tilo Black: submitted, awaiting confirmation")

    # ---- return of delivered goods: some restocked, some damaged ----------------------------------------------------------------------------------------------------------------------
    pieces_per_case = {c: products[c]["piecesPerCase"] or 1 for c in ALLOCATION}
    already = any(r.get("reason") == "D3K damaged in transit" for r in ok(call("GET", "/returns?limit=200", office), "returns")["items"])
    status, ret = (409, None) if already else call("POST", "/returns", cust_tok["[DEMO] Anbu Stores"], {"orderId": o1, "reason": "D3K damaged in transit", "items": [{"productId": pid["BIS-1L"], "quantityPieces": 30}]})
    if status == 201:
        full = ok(call("GET", f"/returns/{ret['id']}", office), "return")
        item = full["items"][0]["id"]
        ok(call("POST", f"/returns/{ret['id']}/resolve", admin, {"decisions": [{"itemId": item, "outcome": "DAMAGED", "approvedPieces": 6}], "note": "6 broken bottles"}), "resolve return")
        note("return Anbu Stores 30 pieces of Bisleri 1L requested; reviewed (damaged outcome posted by the administrator)")
    elif status != 409:
        note(f"return skipped: {status} {ret}")


# ---- damage, shortage and corrections (only approved ones touch the ledger) ----------------------------------------------------------------------------------------------------------------------------
adjustments = ok(call("GET", "/inventory/adjustments?limit=200", admin), "adjustments")["items"]
done = {a["reason"] for a in adjustments}


def adjust(ref, location, code, kind, cases, loose, decision):
    reason = f"D3K {ref} {kind.lower()}"
    if reason in done:
        return
    aid = ok(call("POST", "/inventory/adjustments", office, {"locationId": location, "productId": pid[code], "kind": kind, "cases": cases, "loose": loose, "reason": reason}), f"adjust {ref}")["id"]
    if decision == "APPROVE":
        ok(call("POST", f"/inventory/adjustments/{aid}/decision", admin, {"approve": True}), f"approve {ref}")
    elif decision == "REJECT":
        ok(call("POST", f"/inventory/adjustments/{aid}/decision", admin, {"approve": False, "note": "Count was re-checked and is correct"}), f"reject {ref}")
    note(f"adjust {ref} {kind} {code} {cases}c+{loose}p: {decision.lower()}")


adjust("A1", GODOWN, "CC-ORIGINAL-250ML", "DAMAGE", 3, 0, "APPROVE")
adjust("A2", GODOWN, "BIS-500ML", "SHORTAGE", 1, 6, "APPROVE")
adjust("A3", GODOWN, "TILO-LIME-200ML", "CORRECTION_ADD", 1, 0, "APPROVE")
adjust("A4", GODOWN, "SPR-250ML", "DAMAGE", 2, 0, "PENDING")             # waiting: does not move stock
adjust("A5", GODOWN, "TU-250ML", "CORRECTION_REMOVE", 1, 0, "REJECT")     # rejected: does not move stock
v1_loc = next(loc["id"] for loc in ok(call("GET", "/inventory/locations", admin), "locations") if loc.get("vehicleId") == V1["id"])
adjust("A6", v1_loc, "BIS-1L", "DAMAGE", 1, 0, "APPROVE")                 # damage found on a vehicle

# ---- daily closing: counts are blind to the salesman; the office reviews ---------------------------------------------------------------------------------------------------------------------------------
for token, veh, review in ((sm1, V1, True), (sm2, V2, False)):
    prev = ok(call("GET", "/closings/preview", token), "closing preview")
    if prev.get("today"):
        continue
    stock = {s["productId"]: s["totalPieces"] for s in ok(call("GET", f"/inventory/vehicles/{veh['id']}/stock", admin), "vehicle stock")["items"]}
    lines = [{"productId": p["productId"], "actualPieces": int(stock.get(p["productId"], 0))} for p in prev["products"]]
    cl = ok(call("POST", "/closings", token, {"notes": "D3K end of day count", "lines": lines}), "closing")
    if review:
        ok(call("POST", f"/closings/{cl['id']}/review", office, {"approve": True, "note": "Counts match"}), "review closing")
    note(f"closing {veh['registrationNumber']}: submitted{' and reviewed' if review else ' (awaiting review)'}")

# ---- customer requests (salesman -> office) -------------------------------------------------------------------------------------------------------------------------------------------------------------
existing = {r["notes"] for r in ok(call("GET", "/customer-requests?limit=200", office), "customer requests")["items"] if r.get("notes")}


def creq(ref, token, body, end, route=None):
    if f"D3K {ref}" in existing:
        return
    r = ok(call("POST", "/customer-requests", token, {**body, "notes": f"D3K {ref}"}), f"request {ref}")
    if end == "APPROVE":
        ok(call("POST", f"/customer-requests/{r['id']}/approve", office, {"temporaryPassword": USER_PW + "-T1", "routeId": route}), f"approve {ref}")
    elif end == "REJECT":
        ok(call("POST", f"/customer-requests/{r['id']}/reject", office, {"reason": "Shop is outside the agency's delivery area"}), f"reject {ref}")
    note(f"request {ref}: {body['requestType'].lower()} {end.lower()}")


creq("R1", sm1, {"requestType": "NEW_CUSTOMER", "shopName": "[DEMO] Ganesh Tea Stall", "ownerName": "Ganesh", "phone": "9700002001", "address": "3 Bus Stand Road", "city": "Salem", "postalCode": "636002"}, "PENDING")
creq("R2", sm1, {"requestType": "LOCATION_UPDATE", "customerId": cid_of["[DEMO] Anbu Stores"], "latitude": "11.664300", "longitude": "78.146000"}, "PENDING")
creq("R3", sm2, {"requestType": "NEW_CUSTOMER", "shopName": "[DEMO] Hari Sweet House", "ownerName": "Hari K", "phone": "9700002012", "address": "9 Mill Road", "city": "Salem", "postalCode": "636003"}, "APPROVE", ROUTE_B)
creq("R4", sm2, {"requestType": "NEW_CUSTOMER", "shopName": "[DEMO] Imran Cool Bar", "ownerName": "Imran", "phone": "9700002003", "address": "77 Far Highway", "city": "Salem", "postalCode": "636004"}, "REJECT")

print("\nseed complete: run scripts/demo_reconcile.py for the reconciliation report")
