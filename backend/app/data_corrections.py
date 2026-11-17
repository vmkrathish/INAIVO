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


PURGE_PRODUCT_CODES = ("BIS-LIMONATA-160ML", "BIS-CLUBSODA-600ML", "TILO-LIME-200ML")
PURGE_PRODUCT_NAMES = {"BIS-LIMONATA-160ML": "Bisleri Limonata 160ml", "BIS-CLUBSODA-600ML": "Bisleri Club Soda 600ml", "TILO-LIME-200ML": "Tilo Lime (Citrus Lemon) 200ml"}


def _catalogue_snapshot(db: Session) -> dict:
    """Everything that must NOT change for the other products (counts and totals, excluding the three targets)."""
    q = lambda sql: db.execute(text(sql), {"c": list(PURGE_PRODUCT_CODES)}).scalar_one()  # noqa: E731
    return {
        "products": q("select count(*) from products where product_code <> all(:c)"),
        "price_rows": q("select count(*) from product_prices x join products p on p.id = x.product_id where p.product_code <> all(:c)"),
        "price_sum": str(q("select coalesce(sum(coalesce(full_case_price,0)+coalesce(piece_mrp,0)+coalesce(distributor_case_price,0)),0) from product_prices x join products p on p.id = x.product_id where p.product_code <> all(:c)")),
        "packaging": q("select count(*) from product_packaging_options o join products p on p.id = o.product_id where p.product_code <> all(:c)"),
        "stock_balances": q("select count(*) from stock_balances b join products p on p.id = b.product_id where p.product_code <> all(:c)"),
        "stock_pieces": q("select coalesce(sum(quantity_pieces),0) from stock_balances b join products p on p.id = b.product_id where p.product_code <> all(:c)"),
        "stock_movements": q("select count(*) from stock_movements m join products p on p.id = m.product_id where p.product_code <> all(:c)"),
        "inward_items": q("select count(*) from stock_inward_items i join products p on p.id = i.product_id where p.product_code <> all(:c)"),
        "inward_headers": db.execute(text("select count(*) from stock_inwards")).scalar_one(),
        "tilo_lemon_pieces": db.execute(text("select coalesce(sum(b.quantity_pieces),0) from stock_balances b join products p on p.id = b.product_id where p.product_code = 'TILO-LEMON-200ML'")).scalar_one(),
    }


def plan_product_purge(db: Session) -> list[dict]:
    rows = db.execute(text("select id, product_code, name, status::text from products where product_code = any(:c) order by product_code"), {"c": list(PURGE_PRODUCT_CODES)}).all()
    plan = []
    for pid, code, name, status in rows:
        d = {"id": str(pid), "product_code": code, "name": name, "status": status}
        for label, sql in (("packaging_options", "select count(*) from product_packaging_options where product_id = :p"), ("price_rows", "select count(*) from product_prices where product_id = :p"),
                           ("stock_balances", "select count(*) from stock_balances where product_id = :p"), ("stock_pieces", "select coalesce(sum(quantity_pieces),0) from stock_balances where product_id = :p"),
                           ("stock_inward_items", "select count(*) from stock_inward_items where product_id = :p"), ("stock_movements", "select count(*) from stock_movements where product_id = :p"),
                           ("image_rows", "select count(*) from file_assets f join products p on p.image_file_id = f.id where p.id = :p")):
            d[label] = db.execute(text(sql), {"p": pid}).scalar_one()
        plan.append(d)
    return plan


def purge_catalogue_products(db: Session, admin_id: UUID) -> dict:
    plan = plan_product_purge(db)
    for d in plan:
        if d["name"] != PURGE_PRODUCT_NAMES[d["product_code"]]:
            raise RuntimeError(f"{d['product_code']}: name is '{d['name']}', expected '{PURGE_PRODUCT_NAMES[d['product_code']]}'; nothing removed")
    if not plan:
        return {"removed": 0, "already_absent": len(PURGE_PRODUCT_CODES)}
    before = _catalogue_snapshot(db)
    results = [db.execute(text("select purge_catalogue_product(:p, :a, :c)"), {"p": d["id"], "a": admin_id, "c": d["product_code"]}).scalar_one() for d in plan]
    after = _catalogue_snapshot(db)
    # inside the transaction: the other inward items of the same header must be intact (only the Tilo Lime item left it)
    gone = db.execute(text("select count(*) from products where product_code = any(:c)"), {"c": list(PURGE_PRODUCT_CODES)}).scalar_one()
    if before != after or gone != 0:
        raise RuntimeError(f"verification failed inside the transaction (other products changed {before} -> {after}, targets remaining {gone}); rolled back")
    audit(db, actor_id=admin_id, action="catalogue.products_purged", entity_type="product", detail={"products": [d["product_code"] for d in plan], "results": results})
    return {"removed": len(results), "unrelated_unchanged": before, "details": results}


DEMO_ACCOUNT_ID = "0df9731e-1d7f-47cb-bce4-348a4f5e77c1"


def purge_demo_account(db: Session, admin_id: UUID, expected_audit: int = 20) -> dict:
    """Owner-authorised permanent removal of the leftover login 0000000101 and the audit rows that identify it (migration 0025). The audit entry for this
    operation carries counts only: it must not re-introduce the phone, name or id."""
    row = db.execute(text("select 1 from users where id = :u"), {"u": DEMO_ACCOUNT_ID}).first()
    if row is None:
        return {"removed": 0, "already_absent": 1}
    users_before = db.execute(text("select count(*) from users")).scalar_one()
    others_before = db.execute(text("select count(*) from audit_logs")).scalar_one()
    res = db.execute(text("select purge_demo_account(:u, :a, :n)"), {"u": DEMO_ACCOUNT_ID, "a": admin_id, "n": expected_audit}).scalar_one()
    users_after = db.execute(text("select count(*) from users")).scalar_one()
    audit_after = db.execute(text("select count(*) from audit_logs")).scalar_one()
    left = db.execute(text("select count(*) from audit_logs a where to_jsonb(a)::text ilike '%0000000101%' or to_jsonb(a)::text ilike :i or to_jsonb(a)::text ilike '%demo account%'"), {"i": f"%{DEMO_ACCOUNT_ID}%"}).scalar_one()
    if users_after != users_before - 1 or audit_after != others_before - expected_audit or left != 0:
        raise RuntimeError(f"verification failed inside the transaction (users {users_before}->{users_after}, audit {others_before}->{audit_after}, identifying audit rows left {left}); rolled back")
    audit(db, actor_id=admin_id, action="demo.account_purged", entity_type="user", detail={"audit_rows_removed": expected_audit, "users_before": users_before, "users_after": users_after})
    return {"removed": 1, "users_before": users_before, "users_after": users_after, "details": res}


def purge_demo_invoice_audit(db: Session, admin_id: UUID) -> dict:
    """Migration 0026: the 4 audit rows of one deleted, never-issued demo draft invoice. The audit entry written for this operation carries counts only."""
    before = db.execute(text("select count(*) from audit_logs")).scalar_one()
    res = db.execute(text("select purge_demo_invoice_audit(:a)"), {"a": admin_id}).scalar_one()
    after = db.execute(text("select count(*) from audit_logs")).scalar_one()
    if after != before - 4:
        raise RuntimeError(f"verification failed inside the transaction (audit {before}->{after}); rolled back")
    audit(db, actor_id=admin_id, action="demo.invoice_audit_purged", entity_type="invoice", detail={"audit_rows_removed": 4})
    return {"audit_before": before, "audit_after_removal": after, "details": res}
