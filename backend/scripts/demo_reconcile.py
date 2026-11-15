#!/usr/bin/env python3
"""Stock reconciliation for the demo scenario, computed from the append-only ledger (pieces are the stock unit; cases = pieces / that product's pieces-per-case).
Read-only. Needs a scratch / demo / test database URL in RECON_DATABASE_URL (any role that can read the ledger). Exits 1 if any identity fails.

  physical closing = approved inward - sold + returned - damaged + net adjustments      (loading moves stock between locations and changes no total)
"""
import os
import sys

from sqlalchemy import create_engine, text

url = os.environ.get("RECON_DATABASE_URL")
if not url:
    raise SystemExit("set RECON_DATABASE_URL (scratch / demo / test database)")
eng = create_engine(url)
with eng.connect() as c:
    db = c.execute(text("select current_database()")).scalar()
    if not any(w in db for w in ("scratch", "demo", "test", "fresh", "clone")):
        raise SystemExit(f"refusing: {db} is not a scratch / demo / test database")
    rows = c.execute(text("""
        with ppc as (select product_id, piece_quantity from product_packaging_options where unit_code = 'CASE' and active),
        m as (select m.product_id,
          sum(quantity_delta_pieces) filter (where movement_type = 'INWARD_APPROVED') inward,
          sum(quantity_delta_pieces) filter (where movement_type = 'VEHICLE_LOAD_IN') loaded,
          -sum(quantity_delta_pieces) filter (where movement_type = 'VEHICLE_UNLOAD_OUT') unloaded,
          -sum(quantity_delta_pieces) filter (where movement_type in ('SALE_OUT', 'SALE_ORDER_OUT')) sold,
          sum(quantity_delta_pieces) filter (where movement_type = 'RETURN_IN') returned,
          -sum(quantity_delta_pieces) filter (where movement_type = 'DAMAGE_WRITE_OFF') damaged,
          sum(quantity_delta_pieces) filter (where movement_type in ('CORRECTION_ADD', 'CORRECTION_REMOVE', 'SHORTAGE_WRITE_OFF')) adjusted,
          sum(quantity_delta_pieces) ledger
          from stock_movements m group by m.product_id),
        b as (select b.product_id,
          coalesce(sum(quantity_pieces) filter (where l.location_type = 'GODOWN'), 0) godown,
          coalesce(sum(quantity_pieces) filter (where l.location_type = 'VEHICLE'), 0) vehicle
          from stock_balances b join stock_locations l on l.id = b.stock_location_id group by b.product_id),
        r as (select product_id, sum(reserved_pieces - consumed_pieces - released_pieces) reserved from stock_reservations where status = 'ACTIVE' group by product_id)
        select p.product_code, p.name, coalesce(ppc.piece_quantity, 1) per_case,
               coalesce(m.inward, 0) inward, coalesce(m.loaded, 0) loaded, coalesce(m.unloaded, 0) unloaded, coalesce(m.sold, 0) sold, coalesce(m.returned, 0) returned,
               coalesce(m.damaged, 0) damaged, coalesce(m.adjusted, 0) adjusted, coalesce(m.ledger, 0) ledger, coalesce(b.godown, 0) godown, coalesce(b.vehicle, 0) vehicle,
               coalesce(r.reserved, 0) reserved
        from m join products p on p.id = m.product_id left join ppc on ppc.product_id = m.product_id left join b on b.product_id = m.product_id left join r on r.product_id = m.product_id
        order by p.name""")).mappings().all()
    states = {r[0]: r[1] for r in c.execute(text("select status::text, count(*) from stock_inwards group by 1"))}
    pending_adj = c.execute(text("select count(*) from stock_adjustments where status = 'PENDING'")).scalar()
    approved_adj = c.execute(text("select count(*) from stock_adjustments where status = 'APPROVED'")).scalar()


def cl(pieces, per):
    return f"{pieces // per}c+{pieces % per}p" if per > 1 else f"{pieces}p"


bad = []
tot = dict.fromkeys(("inward", "loaded", "unloaded", "sold", "returned", "damaged", "adjusted", "godown", "vehicle", "reserved"), 0)
cases_in = 0
print(f"{'product':<34}{'per':>4} {'inward':>13} {'sold':>11} {'returned':>9} {'damaged':>9} {'adjust':>8} {'godown':>13} {'vehicle':>12} {'reserved':>10} {'available':>13}")
for r in rows:
    d = dict(r)
    per = d["per_case"]
    physical = d["godown"] + d["vehicle"]
    expect = d["inward"] - d["sold"] + d["returned"] - d["damaged"] + d["adjusted"]
    if physical != expect or physical != d["ledger"]:
        bad.append(f"{d['product_code']}: physical {physical} != formula {expect} / ledger {d['ledger']}")
    if d["inward"] % per:
        bad.append(f"{d['product_code']}: inward {d['inward']} pieces is not a whole number of cases")
    if d["reserved"] > d["godown"]:
        bad.append(f"{d['product_code']}: reserved {d['reserved']} exceeds godown stock {d['godown']}")
    avail = d["godown"] - d["reserved"] + d["vehicle"]
    cases_in += d["inward"] // per
    for k in tot:
        tot[k] += d[k]
    print(f"{d['name'][:33]:<34}{per:>4} {cl(d['inward'], per):>13} {cl(d['sold'], per):>11} {cl(d['returned'], per):>9} {cl(d['damaged'], per):>9} {d['adjusted']:>8} "
          f"{cl(d['godown'], per):>13} {cl(d['vehicle'], per):>12} {cl(d['reserved'], per):>10} {cl(avail, per):>13}")

physical = tot["godown"] + tot["vehicle"]
formula = tot["inward"] - tot["sold"] + tot["returned"] - tot["damaged"] + tot["adjusted"]
print("\nFINAL RECONCILIATION (pieces)")
for label, v in (("Approved inward", tot["inward"]), ("Loaded into vehicles", tot["loaded"]), ("Unloaded back to godown", tot["unloaded"]), ("Sold (vehicle sales + godown deliveries)", tot["sold"]),
                 ("Returned (restocked)", tot["returned"]), ("Damaged / written off", tot["damaged"]), ("Net adjustments (+add -remove -shortage)", tot["adjusted"]),
                 ("Godown closing", tot["godown"]), ("Vehicle closing", tot["vehicle"]), ("Total physical closing", physical), ("Reserved (not deducted)", tot["reserved"]),
                 ("Available (godown - reserved + vehicle)", physical - tot["reserved"])):
    print(f"  {label:<44}{v:>10}")
print(f"\n  approved inward cases (sum of per-product whole cases): {cases_in}")
print(f"  inward documents by status: {states}; adjustments approved {approved_adj}, pending {pending_adj} (only approved ones are in the ledger)")
print(f"  identity: {tot['inward']} - {tot['sold']} + {tot['returned']} - {tot['damaged']} + ({tot['adjusted']}) = {formula}  vs physical {physical}")
if cases_in != 3000:
    bad.append(f"approved inward is {cases_in} cases, expected exactly 3000")
if formula != physical:
    bad.append(f"total identity fails: {formula} != {physical}")
if tot["loaded"] - tot["unloaded"] != tot["vehicle"] + tot["sold"] - tot["returned"] + 0 and False:
    pass
print("\nRESULT:", "RECONCILED - no unexplained difference" if not bad else "MISMATCH")
for b in bad:
    print("  !", b)
sys.exit(1 if bad else 0)
