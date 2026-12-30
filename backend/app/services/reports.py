"""Sales report: what was billed, per day and product. Read-only; a bill counts on the India date it was issued."""
from datetime import date

from sqlalchemy import text
from sqlalchemy.orm import Session

_SQL = """
with bills as (
  select i.id, i.current_version_id as version_id, v.grand_total, (coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date as day
    from invoices i join invoice_versions v on v.id = i.current_version_id
   where i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and (coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date between :df and :dt)
select b.id as bill_id, b.day, b.grand_total, it.product_id, p.name as product_name, br.name as brand, it.quantity_pieces as pieces, it.pieces_per_case,
       coalesce(it.line_type::text, '') = 'COMPLEMENTARY' as free, it.line_total - it.discount as net
  from bills b join invoice_items it on it.invoice_version_id = b.version_id join products p on p.id = it.product_id left join brands br on br.id = p.brand_id
 order by b.day, b.id, it.line_total desc
"""


def sales_report(db: Session, date_from: date, date_to: date) -> dict:
    lines = [dict(r) for r in db.execute(text(_SQL), {"df": date_from, "dt": date_to}).mappings()]
    by_bill: dict = {}
    for r in lines:
        by_bill.setdefault(r["bill_id"], []).append(r)
    rows: dict = {}
    days: dict = {}
    for items in by_bill.values():
        paid = [x for x in items if not x["free"]]
        if paid:   # paise lost to bill rounding go to the largest line, so the products always add up to the bills
            paid[0]["net"] += items[0]["grand_total"] - sum(x["net"] for x in paid)
        days[items[0]["day"]] = days.get(items[0]["day"], 0) + 1
        for x in items:
            row = rows.setdefault((x["day"], x["product_id"]), {"day": str(x["day"]), "product_id": x["product_id"], "product_name": x["product_name"], "brand": x["brand"],
                                                              "case_pieces": x["pieces_per_case"], "pieces": 0, "free_pieces": 0, "value": 0})
            if x["free"]:
                row["free_pieces"] += int(x["pieces"])
            else:
                row["pieces"] += int(x["pieces"])
                row["value"] += x["net"]
    return {"rows": [r | {"value": f"{r['value']:.2f}"} for r in rows.values()], "bills": [{"day": str(d), "count": n} for d, n in sorted(days.items())]}
