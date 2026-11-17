"""A4 consolidated route-sales / dispatch sheet (reportlab). Section A: product summary. Section B: every shop. Amounts print as Rs. (the base PDF fonts have no rupee glyph).
This is not a tax invoice: each original invoice stays a separate document."""
from io import BytesIO

from reportlab.lib.pagesizes import A4
from reportlab.pdfgen import canvas

W, H = A4
L, R = 28.0, W - 28.0


def _fit(c: canvas.Canvas, s: str, width: float, font="Helvetica", size=8.5) -> str:
    s = str(s or "")
    while s and c.stringWidth(s, font, size) > width:
        s = s[:-1]
    return s


def _q(x: dict) -> str:
    return f"{x['cases']}c + {x['loose']}p" if x["cases"] and x["loose"] else (f"{x['cases']} case{'s' if x['cases'] != 1 else ''}" if x["cases"] else f"{x['loose']} pcs")


def render_dispatch_sheet(d: dict, agency: str) -> bytes:
    buf = BytesIO(); c = canvas.Canvas(buf, pagesize=A4); c.setTitle(f"Dispatch {d['dispatch_number']}")
    y = [H - 36.0]

    def need(h: float):
        if y[0] - h < 40:
            c.showPage(); y[0] = H - 36.0

    def line(txt, font="Helvetica", size=9, gap=13, x=L):
        need(gap); c.setFont(font, size); c.drawString(x, y[0], _fit(c, txt, R - x, font, size)); y[0] -= gap

    line(agency, "Helvetica-Bold", 14, 18)
    line("Consolidated Route Sales / Dispatch Sheet", "Helvetica-Bold", 11, 16)
    line(f"Dispatch {d['dispatch_number']}   Date {d['dispatch_date']:%d-%m-%Y}   Status {d['status'].replace('_', ' ')}")
    line(f"Vehicle {d['registration_number']} ({d['vehicle_name']})   Salesman {d.get('salesman_name') or '-'}")
    line("Routes: " + (", ".join(r["route_name"] for r in d["routes"]) or "-"))
    t = d["report"]["totals"]
    line(f"{t['invoice_count']} invoices, {t['shop_count']} shops. Invoiced Rs.{t['invoice_total']}  Paid Rs.{t['paid']}  Balance due Rs.{t['due']}. Complimentary items are not payable.")
    c.setFont("Helvetica", 7.5); line("This sheet is for dispatch only. Each original invoice remains a separate document.", "Helvetica-Oblique", 7.5, 14)
    line("A. Consolidated product summary", "Helvetica-Bold", 10, 15)
    cols = [(L, "Product"), (250, "Cases"), (295, "Loose"), (340, "Pieces"), (395, "Comp. pcs"), (460, "Total incl. comp.")]

    def head(cols_):
        need(16); c.setFont("Helvetica-Bold", 8.5)
        for x, h in cols_:
            c.drawString(x, y[0], h)
        y[0] -= 4; c.line(L, y[0], R, y[0]); y[0] -= 11
    head(cols)
    for p in d["report"]["products"]:
        need(13); c.setFont("Helvetica", 8.5)
        c.drawString(L, y[0], _fit(c, f"{p['name']}{' - ' + p['brand'] if p['brand'] else ''}", 215))
        for x, v in ((250, p["ordered"]["cases"]), (295, p["ordered"]["loose"]), (340, p["ordered"]["pieces"]), (395, p["complementary"]["pieces"]), (460, p["total"]["pieces"])):
            c.drawString(x, y[0], str(v))
        y[0] -= 12
    y[0] -= 8
    line("B. Individual shop breakdown", "Helvetica-Bold", 10, 15)
    for s in d["report"]["shops"]:
        need(60)
        line(f"{s['sequence']}. {s['shop_name']}   ({s.get('route_name') or 'no route'})", "Helvetica-Bold", 9.5, 13)
        line(f"Invoice {s['invoice_number']}  {s['invoice_date']:%d-%m-%Y}   Amount Rs.{s['total']}  Paid Rs.{s['paid']}  Balance Rs.{s['due']}  [{s['payment_status'].replace('_', ' ')}]", size=8.5, gap=12, x=L + 10)
        for i in s["items"]:
            line(f"{i['name']} - {_q(i)} ({i['pieces']} pcs)", size=8.5, gap=11, x=L + 14)
        for i in s["complementary_items"]:
            line(f"Complimentary: {i['name']} - {_q(i)} ({i['pieces']} pcs) - not payable", "Helvetica-Oblique", 8.5, 11, L + 14)
        y[0] -= 5
    c.save()
    return buf.getvalue()
