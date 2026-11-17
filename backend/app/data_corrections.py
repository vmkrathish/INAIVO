"""One-off production data corrections (17 Nov 2026), run through the operator CLI inside the caller's transaction (ADMIN context).

  * demo customers: identified by the [DEMO] marker on the shop, the owner AND the login name, then removed by migration 0023's
    purge_demo_customer(), which itself refuses anything that is not demonstration data or that has real business records attached.
  * Bisleri 2L: the Rs 220 that was keyed in as the distributor purchase cost is the RETAILER selling price per case.

Both are idempotent and report before/after values. Nothing here touches stock, other prices, other customers, orders or invoices.
"""
from decimal import ROUND_HALF_UP, Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.audit.service import audit

DEMO = "[DEMO]%"


def plan_demo_purge(db: Session) -> dict:
    """Read-only. Lists every customer that carries the demo marker, what hangs off it and what the purge will do. Anything only partly
    marked is reported as ambiguous and blocks the purge."""
    rows = db.execute(text(
        "select c.id, c.customer_code, c.shop_name, c.owner_name, c.status::text, c.user_id, u.full_name, u.phone, u.status::text, u.role::text "
        "from customers c left join users u on u.id = c.user_id "
        "where c.shop_name like :d or coalesce(c.owner_name, '') like :d or coalesce(u.full_name, '') like :d order by c.customer_code"), {"d": DEMO}).all()
    targets, ambiguous = [], []
    for cid, code, shop, owner, status, uid, uname, phone, ustatus, urole in rows:
        full = shop.startswith("[DEMO]") and (owner or "").startswith("[DEMO]") and (uname or "").startswith("[DEMO]") and urole == "CUSTOMER"
        deps = {}
        for label, sql in {
            "route_assignments": "select count(*) from customer_route_assignments where customer_id = :c",
            "orders": "select count(*) from orders where customer_id = :c",
            "order_value": "select coalesce(sum(grand_total), 0) from orders where customer_id = :c",
            "invoices": "select count(*) from invoices where customer_id = :c",
            "invoices_not_draft": "select count(*) from invoices where customer_id = :c and (status::text <> 'DRAFT' or issued_at is not null or invoice_number is not null)",
            "payments": "select count(*) from payments where customer_id = :c",
            "returns": "select count(*) from returns where customer_id = :c",
            "wallet_accounts": "select count(*) from wallet_accounts where customer_id = :c",
            "audit_rows_naming_login": "select count(*) from audit_logs where actor_user_id = :u",
            "sessions": "select count(*) from refresh_tokens where user_id = :u",
        }.items():
            deps[label] = str(db.execute(text(sql), {"c": cid, "u": uid}).scalar_one())
        item = {"id": str(cid), "customer_code": code, "shop_name": shop, "customer_status": status, "login_phone": phone, "login_status": ustatus, "dependents": deps}
        (targets if full else ambiguous).append(item)
    for t in targets:
        t["planned"] = ("delete customer, its route assignment, its zero-value order(s) and never-issued draft invoice(s); "
                        + ("anonymise the login account (named in append-only audit history)" if t["dependents"]["audit_rows_naming_login"] != "0" else "delete the login account"))
    genuine = db.execute(text("select count(*) from customers where shop_name not like :d"), {"d": DEMO}).scalar_one()
    return {"targets": targets, "ambiguous": ambiguous, "genuine_customers": genuine}


def purge_demo_customers(db: Session, admin_id: UUID) -> dict:
    plan = plan_demo_purge(db)
    if plan["ambiguous"]:
        raise RuntimeError(f"{len(plan['ambiguous'])} customer(s) are only partly marked [DEMO]; refusing to purge until a person confirms them: "
                           + ", ".join(a["customer_code"] for a in plan["ambiguous"]))
    results = []
    for t in plan["targets"]:
        results.append(db.execute(text("select purge_demo_customer(:c, :a)"), {"c": t["id"], "a": admin_id}).scalar_one())
    remaining = db.execute(text("select count(*) from customers where shop_name like :d or coalesce(owner_name, '') like :d"), {"d": DEMO}).scalar_one()
    genuine_after = db.execute(text("select count(*) from customers where shop_name not like :d"), {"d": DEMO}).scalar_one()
    if remaining != 0 or genuine_after != plan["genuine_customers"]:
        raise RuntimeError(f"verification failed inside the transaction (demo remaining {remaining}, genuine {plan['genuine_customers']} -> {genuine_after}); rolled back")
    if results:
        audit(db, actor_id=admin_id, action="demo.customers_purged", entity_type="customer", detail={"customers": [r["customer_code"] for r in results], "count": len(results)})
    return {"removed": len(results), "genuine_customers_before": plan["genuine_customers"], "genuine_customers_after": genuine_after, "demo_customers_remaining": remaining, "details": results}


BIS_CODE, BIS_NAME = "BIS-2L", "Bisleri 2L"
BIS_RETAILER = Decimal("220.00")


def fix_bisleri_2l_price(db: Session, admin_id: UUID, apply: bool = True) -> dict:
    """The only price row of Bisleri 2L is PENDING (never approved) with Rs 220 in the distributor-cost column. Rs 220 is the RETAILER price per case.
    The row is corrected in place (a pending row is the workflow's editable version; there is no approved price to preserve), stays PENDING for an
    administrator to approve, and the before/after values are written to the audit log."""
    prod = db.execute(text("select id, name, status::text from products where product_code = :c"), {"c": BIS_CODE}).first()
    if prod is None or prod[1] != BIS_NAME:
        raise RuntimeError(f"{BIS_CODE}: product '{BIS_NAME}' not found (found {prod})")
    rows = db.execute(text("select id, approval_status::text, piece_mrp, pieces_per_case, full_case_price, piece_price, distributor_case_price from product_prices where product_id = :p order by created_at"), {"p": prod[0]}).all()
    pending = [r for r in rows if r[1] == "PENDING"]
    if len(pending) != 1:
        raise RuntimeError(f"{BIS_CODE}: expected exactly one PENDING price row, found {len(pending)}")
    pid, _, mrp, ppc, retailer, piece_price, dist = pending[0]
    other_rows = len(rows) - 1
    ref = (BIS_RETAILER / ppc).quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)
    before = {"retailer_case_price": None if retailer is None else str(retailer), "distributor_case_price": None if dist is None else str(dist), "piece_mrp": str(mrp), "pieces_per_case": ppc, "case_mrp": str(mrp * ppc)}
    after = {"retailer_case_price": str(BIS_RETAILER), "distributor_case_price": None, "piece_mrp": str(mrp), "pieces_per_case": ppc, "case_mrp": str(mrp * ppc), "approval_status": "PENDING (needs administrator approval)"}
    if retailer == BIS_RETAILER and dist is None:
        return {"product_id": str(prod[0]), "price_id": str(pid), "already_corrected": 1, "before": before, "after": after, "other_price_rows": other_rows}
    if not (retailer is None and dist == BIS_RETAILER and mrp == Decimal("30.00") and ppc == 9):
        raise RuntimeError(f"{BIS_CODE}: the price row is not in the expected state {before}; nothing changed")
    if BIS_RETAILER > mrp * ppc:
        raise RuntimeError("the retailer price would exceed the case MRP; nothing changed")
    if apply:
        db.execute(text("update product_prices set full_case_price = :r, piece_price = :ref, distributor_case_price = null where id = :i and approval_status = 'PENDING'"), {"r": BIS_RETAILER, "ref": ref, "i": pid})
        audit(db, actor_id=admin_id, action="price.reclassified", entity_type="product", entity_id=prod[0],
              detail={"price_id": str(pid), "product_code": BIS_CODE, "reason": "Rs 220 was entered as distributor purchase cost but is the retailer selling price per case", "before": before, "after": after})
    return {"product_id": str(prod[0]), "price_id": str(pid), "already_corrected": 0, "before": before, "after": after, "other_price_rows": other_rows}
