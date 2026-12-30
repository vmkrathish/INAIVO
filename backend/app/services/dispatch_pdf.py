"""A4 consolidated route-sales / dispatch sheet (reportlab). Header and dispatch details, A: product summary, B: every shop with its invoices, totals and notes.

Presentation only: every quantity and amount printed comes from the dispatch report (app.services.dispatch.build_report); the only figures added up here are the
"cases" and "loose pieces" column totals, from the values printed above them. This is not a tax invoice: each original invoice stays a separate document."""
import logging
from datetime import datetime
from decimal import Decimal
from io import BytesIO
from xml.sax.saxutils import escape
from zoneinfo import ZoneInfo

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_RIGHT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.units import mm
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas
from reportlab.platypus import BaseDocTemplate, CondPageBreak, Frame, HRFlowable, Image, KeepTogether, NextPageTemplate, PageTemplate, Paragraph, Spacer, Table, TableStyle

from app.services.invoice_pdf import _UNI, _UNI_BOLD, _load_unicode_font, _logo_ok, _t

IST = ZoneInfo("Asia/Kolkata")
PAGE_W, PAGE_H = A4
BORDER = 9 * mm                    # page edge to the border line
PAD = 5 * mm                       # border line to the content
MARGIN = BORDER + PAD
CONTENT_W = PAGE_W - 2 * MARGIN
FOOT = 7 * mm                      # the page-number strip inside the border
RUNNING_H = 17 * mm                # the short header of the second and later pages

GREEN = colors.HexColor("#17542a")
GREEN_BG = colors.HexColor("#e8f1e4")
INK = colors.HexColor("#1b231d")
GREY = colors.HexColor("#6b736d")
RULE = colors.HexColor("#c9cec9")
ZEBRA = colors.HexColor("#f7f8f6")
STATUS = {"PAID": ("PAID", "#e3f1dd", "#17542a"), "UNPAID": ("UNPAID", "#fbe9e5", "#a5331d"), "PARTIALLY_PAID": ("PARTIALLY PAID", "#fbf0d6", "#855a0e")}


class _Numbered(canvas.Canvas):
    """Writes "Page n of N" once the number of pages is known."""

    def __init__(self, *a, label: str = "", font: str = "Helvetica", **k):
        super().__init__(*a, **k)
        self._pages: list[dict] = []
        self._label, self._foot_font = label, font

    def showPage(self):
        self._pages.append(dict(self.__dict__))
        self._startPage()

    def save(self):
        total = len(self._pages)
        for state in self._pages:
            self.__dict__.update(state)
            self.setFont(self._foot_font, 7.5)
            self.setFillColor(GREY)
            self.drawString(MARGIN, BORDER + 3 * mm, self._label)
            self.drawRightString(PAGE_W - MARGIN, BORDER + 3 * mm, f"Page {self._pageNumber} of {total}")
            super().showPage()
        super().save()


def _styles():
    uni = _load_unicode_font() is not None
    reg, bold = (_UNI, _UNI_BOLD) if uni else ("Helvetica", "Helvetica-Bold")

    def st(name, size=8.5, font=reg, color=INK, **k):
        return ParagraphStyle(name, fontName=font, fontSize=size, leading=k.pop("leading", size * 1.3), textColor=color, **k)

    return uni, reg, bold, {
        "agency": st("agency", 17, bold, GREEN), "title": st("title", 10.5, bold),
        "cell": st("cell"), "bold": st("bold", font=bold), "num": st("num", alignment=TA_RIGHT), "numb": st("numb", font=bold, alignment=TA_RIGHT),
        "head": st("head", 7.8, bold, GREEN), "headr": st("headr", 7.8, bold, GREEN, alignment=TA_RIGHT),
        "label": st("label", 8, bold, GREY), "value": st("value", 9, bold),
        "labelr": st("labelr", 8, bold, GREY, alignment=TA_RIGHT), "money": st("money", 9.5, bold, alignment=TA_RIGHT), "money_l": st("money_l", 9.5, bold),
        "section": st("section", 11, bold, GREEN, spaceAfter=5), "shop": st("shop", 10.5, bold), "small": st("small", 7.6, reg, GREY),
        "badge": st("badge", 7.6, bold, alignment=TA_CENTER), "note": st("note", 8, reg, INK),
    }


def _p(text, style) -> Paragraph:
    return Paragraph(escape(_t(text)), style)


def _table(data, widths, style, **k) -> Table:
    t = Table(data, colWidths=widths, hAlign="LEFT", **k)
    t.setStyle(TableStyle([("VALIGN", (0, 0), (-1, -1), "TOP"), ("LEFTPADDING", (0, 0), (-1, -1), 4), ("RIGHTPADDING", (0, 0), (-1, -1), 4),
                           ("TOPPADDING", (0, 0), (-1, -1), 3), ("BOTTOMPADDING", (0, 0), (-1, -1), 3), *style]))
    return t


def render_dispatch_sheet(d: dict, agency: str, logo: bytes | None = None) -> bytes:
    uni, reg, bold, s = _styles()
    money = lambda v: f"{'₹' if uni else 'Rs.'}{v}"   # noqa: E731  the amount is printed exactly as the report carries it
    day = f"{d['dispatch_date']:%d-%m-%Y}"
    made = d.get("created_at")
    made = made.astimezone(IST) if isinstance(made, datetime) and made.tzinfo else made
    # the only time recorded for a dispatch is when it was prepared; the day is added when that was not the dispatch day
    time = "-" if not made else f"{made:%I:%M %p}" if made.date() == d["dispatch_date"] else f"{made:%I:%M %p} (prepared {made:%d-%m})"
    number = d["dispatch_number"]
    vehicle = d["registration_number"] + (f" ({d['vehicle_name']})" if d.get("vehicle_name") else "")
    status = d["status"].replace("_", " ")
    report, totals = d["report"], d["report"]["totals"]

    def later(c, _doc):
        top = PAGE_H - MARGIN
        c.setFillColor(GREEN); c.setFont(bold, 11); c.drawString(MARGIN, top - 10, _t(agency)[:60])
        c.setFillColor(INK); c.setFont(bold, 8.5); c.drawString(MARGIN, top - 23, "CONSOLIDATED ROUTE SALES / DISPATCH SHEET (continued)")
        c.setFont(reg, 8.5)
        c.drawRightString(PAGE_W - MARGIN, top - 10, _t(f"{number}   {day}"))
        c.drawRightString(PAGE_W - MARGIN, top - 23, _t(f"Vehicle {d['registration_number']}"))
        c.setStrokeColor(GREEN); c.setLineWidth(0.8); c.line(MARGIN, top - 31, PAGE_W - MARGIN, top - 31)

    def border(c, doc):
        c.saveState()
        c.setStrokeColor(GREY); c.setLineWidth(0.7); c.rect(BORDER, BORDER, PAGE_W - 2 * BORDER, PAGE_H - 2 * BORDER)
        if doc.page > 1:
            later(c, doc)
        c.restoreState()

    def frame(name, head_room):
        return Frame(MARGIN, MARGIN + FOOT, CONTENT_W, PAGE_H - 2 * MARGIN - FOOT - head_room, 0, 0, 0, 0, id=name)

    buf = BytesIO()
    doc = BaseDocTemplate(buf, pagesize=A4, title=f"Dispatch {number}", author=_t(agency))
    doc.addPageTemplates([PageTemplate("first", [frame("f", 0)], onPage=border), PageTemplate("next", [frame("n", RUNNING_H)], onPage=border)])
    story: list = [NextPageTemplate("next")]

    # ---- header: logo, agency and title on the left; date, time, number and vehicle at the top right ----
    right = _table([[_p(a, s["label"]), _p(b, s["value"])] for a, b in (("Dispatch Date", day), ("Dispatch Time", time), ("Dispatch No.", number), ("Vehicle No.", vehicle))],
                   [26 * mm, 48 * mm], [("TOPPADDING", (0, 0), (-1, -1), 1), ("BOTTOMPADDING", (0, 0), (-1, -1), 1)])
    name = [_p(agency, s["agency"]), Spacer(1, 3), _p("CONSOLIDATED ROUTE SALES / DISPATCH SHEET", s["title"])]
    picture = None
    if _logo_ok(logo):
        try:
            w, h = ImageReader(BytesIO(logo)).getSize()
            k = min(24 * mm / w, 20 * mm / h)
            picture = Image(BytesIO(logo), w * k, h * k)
        except Exception:   # noqa: BLE001  an unreadable logo never blocks the sheet
            logging.getLogger("inaivo.dispatch_pdf").warning("the saved agency logo could not be drawn", exc_info=True)
    cells, widths = ([picture, name, right], [27 * mm, CONTENT_W - 101 * mm, 74 * mm]) if picture else ([name, right], [CONTENT_W - 74 * mm, 74 * mm])
    story.append(_table([cells], widths, [("LEFTPADDING", (0, 0), (-1, -1), 0), ("RIGHTPADDING", (0, 0), (-1, -1), 0)]))
    story += [Spacer(1, 4), HRFlowable(width="100%", thickness=1.4, color=GREEN, spaceBefore=0, spaceAfter=7)]

    # ---- dispatch details: only what the header does not already say ----
    routes = ", ".join(r["route_name"] for r in d.get("routes") or []) or "-"
    facts = (("Dispatch Status", status), ("Salesman", d.get("salesman_name") or "-"), ("Total Invoices", totals["invoice_count"]), ("Total Shops", totals["shop_count"]))
    rows = [[_p(a, s["label"]) for a, _ in facts], [_p(b, s["value"]) for _, b in facts], [_p("Routes", s["label"]), _p(routes, s["value"]), "", ""]]
    story.append(_table(rows, [CONTENT_W * f for f in (0.31, 0.35, 0.18, 0.16)],
                        [("SPAN", (1, 2), (3, 2)), ("BOX", (0, 0), (-1, -1), 0.6, RULE), ("BACKGROUND", (0, 0), (-1, 0), ZEBRA), ("LINEABOVE", (0, 2), (-1, 2), 0.4, RULE),
                         ("BOTTOMPADDING", (0, 0), (-1, 0), 0), ("TOPPADDING", (0, 1), (-1, 1), 1), ("BACKGROUND", (0, 1), (-1, 1), ZEBRA)]))
    story.append(Spacer(1, 9))

    # ---- A. product summary ----
    story.append(_p("A. CONSOLIDATED PRODUCT SUMMARY", s["section"]))
    widths = [13 * mm, 0, 22 * mm, 14 * mm, 16 * mm, 16 * mm, 28 * mm, 30 * mm]
    widths[1] = CONTENT_W - sum(widths)
    heads = ["S.No.", "Product Name", "Brand", "Cases", "Loose Pieces", "Total Pieces", "Complimentary Pieces", "Total Including Complimentary"]
    data = [[_p(h, s["head" if i < 3 else "headr"]) for i, h in enumerate(heads)]]
    for n, p in enumerate(report["products"], 1):
        data.append([_p(n, s["cell"]), _p(p["name"], s["cell"]), _p(p["brand"] or "-", s["cell"]), _p(p["ordered"]["cases"], s["num"]), _p(p["ordered"]["loose"], s["num"]),
                     _p(p["ordered"]["pieces"], s["num"]), _p(p["complementary"]["pieces"], s["num"]), _p(p["total"]["pieces"], s["numb"])])
    cases = sum(p["ordered"]["cases"] for p in report["products"]); loose = sum(p["ordered"]["loose"] for p in report["products"])
    data.append(["", _p("TOTAL", s["bold"]), "", _p(cases, s["numb"]), _p(loose, s["numb"]), _p(totals["ordered_pieces"], s["numb"]), _p(totals["complementary_pieces"], s["numb"]),
                 _p(totals["total_pieces"], s["numb"])])
    story.append(_table(data, widths, [("BACKGROUND", (0, 0), (-1, 0), GREEN_BG), ("LINEBELOW", (0, 0), (-1, 0), 0.9, GREEN), ("LINEBELOW", (0, 1), (-1, -2), 0.35, RULE),
                                       ("ROWBACKGROUNDS", (0, 1), (-1, -2), [colors.white, ZEBRA]), ("LINEABOVE", (0, -1), (-1, -1), 0.9, GREEN), ("BACKGROUND", (0, -1), (-1, -1), GREEN_BG),
                         ("NOSPLIT", (0, max(1, len(data) - 3)), (-1, -1))], repeatRows=1))
    story += [Spacer(1, 8), HRFlowable(width="100%", thickness=0.8, color=RULE, spaceBefore=0, spaceAfter=6)]

    # ---- B. shops: shops are numbered; the invoices of one shop are numbered inside that shop and kept together in delivery order ----
    shops: dict = {}
    for inv in report["shops"]:
        shops.setdefault(inv["customer_id"], []).append(inv)
    widths = [0, 22 * mm, 28 * mm, 28 * mm]
    widths[0] = CONTENT_W - sum(widths)
    frame_h = PAGE_H - 2 * MARGIN - FOOT - RUNNING_H
    heading = _p("B. INDIVIDUAL SHOP BREAKDOWN", s["section"])
    heading_h = heading.wrap(CONTENT_W, frame_h)[1] + s["section"].spaceAfter
    flat = [("LEFTPADDING", (0, 0), (-1, -1), 0), ("RIGHTPADDING", (0, 0), (-1, -1), 0), ("TOPPADDING", (0, 0), (-1, -1), 0), ("BOTTOMPADDING", (0, 0), (-1, -1), 0)]
    for n, invoices in enumerate(shops.values(), 1):
        for k, inv in enumerate(invoices, 1):
            label, bg, fg = STATUS.get(inv["payment_status"], (inv["payment_status"].replace("_", " "), "#eeeeee", "#1b231d"))
            badge = _table([[Paragraph(label, ParagraphStyle("b", parent=s["badge"], textColor=colors.HexColor(fg)))]], [29 * mm], [("BACKGROUND", (0, 0), (-1, -1), colors.HexColor(bg))])
            who = [_p(f"Shop {n}: {inv['shop_name']}", s["shop"]), _p(f"Route: {inv.get('route_name') or 'No route'}", s["small"])]
            head = _table([[who, _p(f"Invoice {k} of {len(invoices)}", s["numb"]), badge]], [CONTENT_W - 14 - 57 * mm, 26 * mm, 31 * mm],
                          [*flat, ("VALIGN", (0, 0), (-1, -1), "MIDDLE"), ("RIGHTPADDING", (1, 0), (1, 0), 8)])
            money_cols = (("Invoice Amount", money(inv["total"])), ("Paid Amount", money(inv["paid"])), ("Outstanding Balance", money(inv["due"])), ("Paid By", inv.get("paid_by") or "Credit"))
            info = _table([[_p("Invoice No.", s["label"]), _p("Invoice Date", s["label"]), *[_p(a, s["labelr"]) for a, _ in money_cols]],
                           [_p(inv["invoice_number"], s["bold"]), _p(f"{inv['invoice_date']:%d-%m-%Y}", s["cell"]), *[_p(b, s["money"]) for _, b in money_cols]]],
                          [(CONTENT_W - 14) * f for f in (0.23, 0.14, 0.17, 0.15, 0.18, 0.13)], flat)
            rows = [[head, "", "", ""], [info, "", "", ""], [_p("Product", s["head"]), _p("Cases", s["headr"]), _p("Loose Pieces", s["headr"]), _p("Total Pieces", s["headr"])]]
            comp = []
            for i in inv["items"]:
                rows.append([_p(i["name"], s["cell"]), _p(i["cases"], s["num"]), _p(i["loose"], s["num"]), _p(i["pieces"], s["numb"])])
            for i in inv["complementary_items"]:
                comp.append(len(rows))
                tagged = Paragraph(f'{escape(_t(i["name"]))}&nbsp; <font name="{bold}" color="#855a0e">COMPLIMENTARY, not payable</font>', s["cell"])
                rows.append([tagged, _p(i["cases"], s["num"]), _p(i["loose"], s["num"]), _p(i["pieces"], s["numb"])])
            style = [("SPAN", (0, 0), (-1, 0)), ("SPAN", (0, 1), (-1, 1)), ("BOX", (0, 0), (-1, -1), 0.8, RULE), ("LINEBEFORE", (0, 0), (0, -1), 2.5, GREEN),
                     ("BACKGROUND", (0, 0), (-1, 0), ZEBRA), ("LINEBELOW", (0, 0), (-1, 0), 0.4, RULE), ("BACKGROUND", (0, 2), (-1, 2), GREEN_BG),
                     ("LINEBELOW", (0, 3), (-1, -2), 0.35, RULE), ("LEFTPADDING", (0, 0), (-1, -1), 7), ("RIGHTPADDING", (0, 0), (-1, -1), 7),
                     ("TOPPADDING", (0, 0), (-1, 1), 4), ("BOTTOMPADDING", (0, 0), (-1, 1), 4)]
            style += [("BACKGROUND", (0, r), (-1, r), colors.HexColor("#fdf3dc")) for r in comp]
            block = _table(rows, widths, style, repeatRows=3)
            height = block.wrap(CONTENT_W, frame_h)[1]
            first = n == 1 and k == 1
            if k == len(invoices) and "previous_due" in inv:
                now = sum((Decimal(i["due"]) for i in invoices), Decimal("0.00"))
                bills = inv["previous_bills"]
                named = ", ".join(f"{x['invoice_number']} {money(x['due'])}" for x in bills[:4]) + (f" and {len(bills) - 4} more" if len(bills) > 4 else "")
                cols = (("Previous Outstanding", inv["previous_due"]), ("This Dispatch", f"{now:.2f}"), ("To Collect From Shop", inv["shop_to_collect"]))
                line = [[_p(a, s["labelr"]) for a, _ in cols], [_p(money(v), s["money"]) for _, v in cols]]
                if named:
                    line.append([_p(f"Older unpaid bills: {named}", s["small"]), "", ""])
                collect = _table(line, [CONTENT_W / 3] * 3, [("SPAN", (0, 2), (-1, 2))] * bool(named) + [("BOX", (0, 0), (-1, -1), 0.8, GREEN), ("BACKGROUND", (0, 0), (-1, -1), GREEN_BG)])
                tail = [collect]
                height += collect.wrap(CONTENT_W, frame_h)[1]
            else:
                tail = []
            # a block that fits on a page is never split; only a longer one splits, between product rows, repeating its shop, invoice and column headings
            if height + (heading_h if first else 0) <= frame_h:
                story.append(KeepTogether([heading, block, *tail] if first else [block, *tail]))
            else:
                story += ([CondPageBreak(60 * mm), heading] if first else [CondPageBreak(60 * mm)]) + [block, *tail]
            story.append(Spacer(1, 6))

    # ---- totals and notes ----
    # five figures to a row, label above value: short enough to share the last invoice page whenever there is room
    goods = (("Total cases", cases), ("Total loose pieces", loose), ("Total pieces", totals["ordered_pieces"]), ("Complimentary pcs", totals["complementary_pieces"]),
             ("Pieces incl. compl.", totals["total_pieces"]))
    money_row = (("Total invoices", totals["invoice_count"]), ("Total shops", totals["shop_count"]), ("Invoiced amount", money(totals["invoice_total"])),
                 ("Paid amount", money(totals["paid"])), ("Outstanding balance", money(totals["due"])))
    summary = _table([[_p(a, s["label"]) for a, _ in goods], [_p(b, s["money_l"]) for _, b in goods],
                      [_p(a, s["label"]) for a, _ in money_row], [_p(b, s["money_l"]) for _, b in money_row]],
                     [CONTENT_W / 5] * 5,
                     [("BOX", (0, 0), (-1, -1), 0.8, GREEN), ("LINEBELOW", (0, 1), (-1, 1), 0.5, RULE), ("BACKGROUND", (0, 0), (-1, -1), ZEBRA),
                      ("TOPPADDING", (0, 0), (-1, -1), 0.5), ("BOTTOMPADDING", (0, 0), (-1, -1), 0.5), ("TOPPADDING", (0, 0), (-1, 0), 2), ("BOTTOMPADDING", (0, 3), (-1, 3), 2)])
    extra = []
    if "to_collect" in totals:
        cols = (("This dispatch bills (unpaid)", totals["due"]), ("Previous outstanding", totals["previous_due"]), ("TOTAL AMOUNT TO COLLECT", totals["to_collect"]))
        extra = [Spacer(1, 4), _table([[_p(a, s["label"]) for a, _ in cols], [_p(money(b), s["agency"]) for _, b in cols]], [CONTENT_W / 3] * 3,
                                      [("BOX", (0, 0), (-1, -1), 1.4, GREEN), ("BACKGROUND", (0, 0), (-1, -1), GREEN_BG)])]
    notes = [_p("Complimentary items are not payable. This sheet is for dispatch only; each original invoice remains a separate document.", s["note"])]
    if d.get("notes"):
        notes.append(_p(f"Dispatch notes: {d['notes']}", s["note"]))
    story.append(KeepTogether([_p("TOTALS", ParagraphStyle("totals", parent=s["section"], spaceAfter=2)), summary, *extra, Spacer(1, 3), *notes]))

    doc.build(story, canvasmaker=lambda *a, **k: _Numbered(*a, label=_t(f"{number}  |  {day}"), font=reg, **k))
    return buf.getvalue()
