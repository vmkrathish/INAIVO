"""Server-side A4 invoice PDF in the SRS Agencies layout (reportlab, no system libraries). Pure rendering: takes a context dict, returns bytes.

Layout follows the reference invoice: a boxed header (logo, agency, invoice id and date), contact / GSTIN / FSSAI, a UPI QR box, the buyer block, the item table
(Sno., Product Description, Qty, Piece MRP, Piece Rate, Case Rate, Amount), the totals block, signature lines, amount in words and the agency's own declaration.
Nothing is invented: the declaration prints only when the agency has configured one, the QR only when it has a UPI id.
"""
import logging
from datetime import datetime
from decimal import Decimal
from io import BytesIO
from pathlib import Path
from zoneinfo import ZoneInfo

from reportlab.graphics import renderPDF
from reportlab.graphics.barcode import qr
from reportlab.graphics.shapes import Drawing
from reportlab.lib.pagesizes import A4
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas

from app.domain.invoice_calc import amount_in_words, format_qty, money, piece_rate

W, H = A4
LEFT, RIGHT = 20.0, W - 20.0
IST = ZoneInfo("Asia/Kolkata")
ROW = 22.0
QR_SIZE = 104.0
LOGO_W, LOGO_H = 120.0, 80.0   # the logo box in the invoice header (was 96 x 66): wider than tall; the picture is fitted inside it with its own proportions, never stretched
HEADER_H = 88.0              # the header box grows with the logo so the logo keeps a margin and the agency name stays the larger element
BOTTOM_BLOCK_TOP = 268.0   # the totals block (signature, totals, words, declaration) occupies everything below this on the last page
LABELS = {"ORDERED": "Ordered", "COMPLEMENTARY": "Complementary"}


_ASSETS = Path(__file__).resolve().parent.parent / "assets"
_FONT_DIR = _ASSETS / "fonts"
_UNI, _UNI_BOLD = "InvDejaVu", "InvDejaVu-Bold"
_unicode_cmap: set[int] | None = None


def _load_unicode_font() -> set[int] | None:
    """The bundled DejaVu Sans (Latin extended, Greek, Cyrillic, symbols such as the rupee sign). None when the files are missing: the standard Latin-1 fonts are then used alone."""
    global _unicode_cmap
    if _unicode_cmap is None:
        try:
            pdfmetrics.registerFont(TTFont(_UNI, str(_FONT_DIR / "DejaVuSans.ttf")))
            pdfmetrics.registerFont(TTFont(_UNI_BOLD, str(_FONT_DIR / "DejaVuSans-Bold.ttf")))
            _unicode_cmap = set(pdfmetrics.getFont(_UNI).face.charToGlyph)
        except Exception:
            logging.getLogger("inaivo.invoice_pdf").warning("bundled Unicode font could not be loaded; invoices use Latin-1 only", exc_info=True)
            _unicode_cmap = set()
    return _unicode_cmap or None


def _t(value) -> str:
    """Latin-1 text prints in the standard fonts. Other characters print in the bundled DejaVu Sans when it has them; a character no font here has (for example Tamil, which
    needs a text-shaping engine) becomes '?', never an exception."""
    text = "" if value is None else str(value)
    cmap = _load_unicode_font()
    if cmap is None:
        return text.encode("latin-1", "replace").decode("latin-1")
    return "".join(ch if (ord(ch) < 256 or ord(ch) in cmap) else "?" for ch in text)


class _Canvas(canvas.Canvas):
    """Draws a string that is not Latin-1 in DejaVu Sans (bold when the current font is bold) at the same size; everything else is untouched."""

    def _fallback(self, text, font):
        if text and any(ord(ch) > 255 for ch in text) and _load_unicode_font():
            return _UNI_BOLD if "bold" in font.lower() else _UNI
        return font

    def drawString(self, x, y, text, *a, **k):
        f = self._fontname
        if self._fallback(text, f) != f:
            self.setFont(self._fallback(text, f), self._fontsize); super().drawString(x, y, text, *a, **k); self.setFont(f, self._fontsize); return
        super().drawString(x, y, text, *a, **k)

    def drawRightString(self, x, y, text, *a, **k):
        f = self._fontname
        if self._fallback(text, f) != f:
            self.setFont(self._fallback(text, f), self._fontsize); super().drawRightString(x, y, text, *a, **k); self.setFont(f, self._fontsize); return
        super().drawRightString(x, y, text, *a, **k)

    def drawCentredString(self, x, y, text, *a, **k):
        f = self._fontname
        if self._fallback(text, f) != f:
            self.setFont(self._fallback(text, f), self._fontsize); super().drawCentredString(x, y, text, *a, **k); self.setFont(f, self._fontsize); return
        super().drawCentredString(x, y, text, *a, **k)

    def stringWidth(self, text, fontName, fontSize, *a, **k):
        return super().stringWidth(text, self._fallback(text, fontName), fontSize, *a, **k)


def _fit(c: canvas.Canvas, text: str, font: str, size: float, width: float) -> str:
    text = _t(text)
    if c.stringWidth(text, font, size) <= width:
        return text
    while len(text) > 1 and c.stringWidth(text + "...", font, size) > width:
        text = text[:-1]
    return text + "..."


def _draw_fitted(c: canvas.Canvas, x: float, y: float, text: str, font: str, size: float, width: float, floor: float) -> None:
    """Draws a name at the given size, shrinking it (down to `floor`) before ever cutting it with an ellipsis, so a long shop name stays complete."""
    text = _t(text)
    while size > floor and c.stringWidth(text, font, size) > width:
        size -= 0.5
    c.setFont(font, size)
    c.drawString(x, y, _fit(c, text, font, size, width))


def _wrap(c: canvas.Canvas, text: str, font: str, size: float, width: float, max_lines: int = 2) -> list[str]:
    words, lines, cur = _t(text).split(), [], ""
    for w in words:
        trial = (cur + " " + w).strip()
        if c.stringWidth(trial, font, size) <= width:
            cur = trial
        else:
            if cur:
                lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    if len(lines) > max_lines:
        lines = lines[:max_lines]
        lines[-1] = _fit(c, lines[-1] + " " + words[-1] + "...", font, size, width) if False else _fit(c, lines[-1].rstrip(".") + "...", font, size, width)
    return lines or [""]


def _address(a: dict) -> str:
    parts = [a.get("address_line1"), a.get("address_line2"), a.get("locality"), a.get("city")]
    s = ", ".join(p for p in parts if p)
    if a.get("postal_code"):
        s += f" -{a['postal_code']}"
    return s


def _watermark(c: canvas.Canvas, label: str) -> None:
    c.saveState()
    c.setFillColorRGB(0.88, 0.88, 0.88)
    c.setFont("Helvetica-Bold", 90)
    c.translate(W / 2, H / 2)
    c.rotate(35)
    c.drawCentredString(0, 0, label)
    c.restoreState()


def _qr(c: canvas.Canvas, upi: str, name: str, number: str | None, x: float, y: float, size: float) -> None:
    from urllib.parse import quote
    data = f"upi://pay?pa={quote(upi, safe='@.-_')}&pn={quote(_t(name))}&cu=INR" + (f"&tn={quote(number)}" if number else "")
    widget = qr.QrCodeWidget(data)
    b = widget.getBounds()
    d = Drawing(size, size, transform=[size / (b[2] - b[0]), 0, 0, size / (b[3] - b[1]), 0, 0])
    d.add(widget)
    renderPDF.draw(d, c, x, y)


def _logo_ok(data: bytes | None) -> bool:
    """True only for bytes that are a readable image. The logo always comes from the saved Agency Profile; there is no bundled or fallback logo."""
    if not data:
        return False
    try:
        ImageReader(BytesIO(data)).getSize()
        return True
    except Exception:
        logging.getLogger("inaivo.invoice_pdf").warning("the saved agency logo could not be read; the logo area is left blank")
        return False


def _dash(value) -> str:
    """An empty profile field prints as an em dash, never as a made-up value."""
    v = "" if value is None else str(value).strip()
    return _t(v) if v else "\u2014"


def _header(c: canvas.Canvas, ctx: dict, first: bool) -> float:
    """Draws the boxed header and buyer block; returns the y of the table's top edge."""
    ag, by = ctx["agency"], ctx["buyer"]
    when = ctx["invoice_date"].astimezone(IST)
    c.setFont("Helvetica", 9)
    c.drawString(LEFT, H - 22, "Time: " + when.strftime("%I-%M-%S %p"))
    c.drawRightString(RIGHT, H - 22, "Date: " + when.strftime("%d/%m/%Y"))
    top = H - 30
    c.setLineWidth(1.2)
    if not first:
        c.rect(LEFT, top - 40, RIGHT - LEFT, 40)
        c.setFont("Times-Roman", 16)
        c.drawString(LEFT + 10, top - 20, _fit(c, ag.get("display_name") or ag.get("legal_name") or "", "Times-Roman", 16, 300))
        c.setFont("Helvetica", 9)
        c.drawRightString(RIGHT - 10, top - 18, "Invoice ID : " + _t(ctx.get("invoice_number") or "DRAFT"))
        c.drawRightString(RIGHT - 10, top - 31, "(continued)")
        return top - 52
    # header box
    hb = HEADER_H
    dy = (hb - 78) / 2                                  # the text block was laid out for a 78 pt header; it is centred in the taller one
    c.rect(LEFT, top - hb, RIGHT - LEFT, hb)
    tx = LEFT + 10
    if _logo_ok(ctx.get("logo")):
        try:
            c.drawImage(ImageReader(BytesIO(ctx["logo"])), LEFT + 6, top - hb + (hb - LOGO_H) / 2, LOGO_W, LOGO_H, preserveAspectRatio=True, anchor="c", mask="auto")   # fitted inside the box, never stretched
        except Exception:  # an unreadable logo never blocks an invoice
            logging.getLogger("inaivo.invoice_pdf").warning("the saved agency logo could not be drawn", exc_info=True)
    tx = LEFT + 6 + LOGO_W + 12                      # the logo area stays blank when the profile has no (readable) logo: no picture, initials or placeholder
    _draw_fitted(c, tx, top - dy - 32, _dash(ag.get("display_name") or ag.get("legal_name")), "Times-Roman", 26, 365 - (tx - LEFT), 12)
    c.setFont("Helvetica", 8)
    addr = _address(ag)
    if addr:
        c.drawString(tx, top - dy - 44, _fit(c, addr, "Helvetica", 8, 365 - (tx - LEFT)))
    # The proprietor's name is deliberately not printed on an invoice (it stays in the Agency Profile).
    if ag.get("postal_code"):
        c.drawString(tx, top - dy - 58, "PINCODE: " + _t(ag["postal_code"]))
    if ctx.get("vehicle_number"):
        c.drawString(tx + 120, top - dy - 58, "Vehicle no.: " + _t(ctx["vehicle_number"]))
    c.setFont("Helvetica", 9)
    c.drawString(RIGHT - 170, top - dy - 30, "Invoice ID : " + _t(ctx.get("invoice_number") or "DRAFT (not numbered yet)"))
    c.drawString(RIGHT - 170, top - dy - 52, "Invoice Date: " + when.strftime("%d/%m/%Y"))
    if ctx.get("status") in ("DRAFT", "CANCELLED"):
        c.setFillColorRGB(0.75, 0.1, 0.1)
        c.setFont("Helvetica-Bold", 8)
        c.drawString(RIGHT - 170, top - dy - 68, "STATUS: " + ctx["status"] + (" - NOT A TAX INVOICE" if ctx["status"] == "DRAFT" else ""))
        c.setFillColorRGB(0, 0, 0)
        c.setFont("Helvetica", 9)
    elif ctx.get("tax_enabled"):                                  # an issued invoice with GST is marked as the tax invoice; a draft never is
        c.setFont("Helvetica-Bold", 8)
        c.drawString(RIGHT - 170, top - dy - 68, "TAX INVOICE")
        c.setFont("Helvetica", 9)
    # contact row
    y2 = top - hb
    ch = 46                                              # 4 pt tighter than before, which (with the 10 pt taller header) keeps twelve rows on one page
    c.rect(LEFT, y2 - ch, 240, ch)
    c.rect(LEFT + 240, y2 - ch, 150, ch)
    c.setFont("Helvetica", 9)
    c.drawString(LEFT + 8, y2 - 19, "Contact: " + _dash(ag.get("phone")))
    c.drawString(LEFT + 8, y2 - 38, "E-mail : " + _fit(c, _dash(ag.get("email")), "Helvetica", 9, 170))
    c.drawString(LEFT + 248, y2 - 19, "GSTIN NO: " + _dash(ag.get("gstin")))
    c.drawString(LEFT + 248, y2 - 38, "FSSAI NO: " + _dash(ag.get("fssai_number")))
    # QR / UPI box, spanning the contact row and the buyer block
    qh = ch + 24 + 74
    c.rect(LEFT + 390, y2 - qh, RIGHT - LEFT - 390, qh)
    if ag.get("upi_id"):
        _qr(c, ag["upi_id"], ag.get("upi_payee_name") or ag.get("display_name") or ag.get("legal_name") or "", ctx.get("invoice_number"), LEFT + 390 + (RIGHT - LEFT - 390 - QR_SIZE) / 2, y2 - qh + 32, QR_SIZE)
        c.setFont("Courier-Bold", 8)
        c.drawCentredString(LEFT + 390 + (RIGHT - LEFT - 390) / 2, y2 - qh + 21, "UPI ID:")
        c.setFont("Courier", 7)
        c.drawCentredString(LEFT + 390 + (RIGHT - LEFT - 390) / 2, y2 - qh + 10, _t(ag["upi_id"]))
    # buyer block
    y3 = y2 - ch
    c.rect(LEFT, y3 - 24, 390, 24)
    c.setFont("Helvetica-Bold", 9)
    c.drawString(LEFT + 8, y3 - 16, "Buyer info:")
    bh = 74
    c.rect(LEFT, y3 - 24 - bh, 390, bh)
    c.line(LEFT + 235, y3 - 24, LEFT + 235, y3 - 24 - bh)
    _draw_fitted(c, LEFT + 8, y3 - 24 - 22, (by.get("shop_name") or "").upper(), "Times-Bold", 15, 220, 9)
    c.setFont("Helvetica", 8)
    c.drawString(LEFT + 8, y3 - 24 - 40, "Address:")
    addr = ", ".join(p for p in (by.get("address"), by.get("city"), by.get("postal_code")) if p)
    for i, line in enumerate(_wrap(c, addr, "Helvetica", 8, 215, 2)):
        c.drawString(LEFT + 14, y3 - 24 - 52 - i * 10, line)
    c.setFont("Helvetica", 8)
    rows = [("Owner", by.get("owner_name")), ("Retailer ID", by.get("customer_code")), ("Contact", by.get("phone")), ("Route", by.get("route")), ("GSTIN", by.get("gstin"))]
    for i, (k, v) in enumerate(rows):   # the buyer's own GST number (from their profile / the issued snapshot); blank when they have none
        c.drawString(LEFT + 243, y3 - 24 - 13 - i * 12, f"{k:<11} : {_t(v or '')}")
    return y3 - 24 - bh - 8


def _columns(tax: bool) -> list[tuple[str, float, str]]:
    """(title, width, align) summing to the table width."""
    full = RIGHT - LEFT
    # Sno | Product Description | Qty | Piece MRP | Piece Rate | Case Rate | Amount (the same on every invoice, with or without GST; tax is shown in the totals block)
    cols = [("Sno.", 32, "c"), ("Product Description", 0, "l"), ("Qty", 50, "r"), ("Piece MRP", 62, "r"), ("Piece Rate", 62, "r"), ("Case Rate", 68, "r"), ("Amount", 76, "r")]
    used = sum(w for _, w, _ in cols)
    return [(t, (full - used) if w == 0 else w, a) for t, w, a in cols]


def _table_header(c: canvas.Canvas, y: float, tax: bool) -> float:
    cols = _columns(tax)
    c.setLineWidth(1)
    c.rect(LEFT, y - 30, RIGHT - LEFT, 30)
    x = LEFT
    c.setFont("Helvetica-Bold", 9)
    for title, w, a in cols:
        if x > LEFT:
            c.line(x, y, x, y - 30)
        c.drawCentredString(x + w / 2, y - 19, title)
        x += w
    return y - 30


def _fill_table(c: canvas.Canvas, y_from: float, y_to: float, tax: bool) -> None:
    """Continues the table's column lines (and closes it) from the last product row down to the totals block, like a printed invoice form."""
    if y_from <= y_to:
        return
    c.setLineWidth(0.8)
    x = LEFT
    for i, (_, w, _a) in enumerate(_columns(tax)):
        if i:
            c.line(x, y_from, x, y_to)
        x += w
    c.line(LEFT, y_from, LEFT, y_to)
    c.line(RIGHT, y_from, RIGHT, y_to)
    c.line(LEFT, y_to, RIGHT, y_to)


def _rows(c: canvas.Canvas, y: float, lines: list[dict], start: int, floor: float, tax: bool, end: int | None = None) -> tuple[int, float]:
    cols = _columns(tax)
    n = start
    c.setLineWidth(0.8)
    stop = len(lines) if end is None else end
    while n < stop and y - ROW >= floor:
        ln = lines[n]
        c.rect(LEFT, y - ROW, RIGHT - LEFT, ROW)
        x = LEFT
        c.setFont("Times-Roman", 9)
        mrp = ln.get("piece_mrp")
        cells = [f"{ln['line_no']}.", ln["description"], format_qty(ln["pieces"], ln["ppc"]), "-" if mrp is None else f"{Decimal(mrp):.2f}", f"{(Decimal(ln['piece_rate']) if ln.get('piece_rate') is not None else piece_rate(Decimal(ln['rate']), ln['ppc'])):.2f}",
                 f"{Decimal(ln['rate']):.2f}", f"{Decimal(ln['amount']):.2f}"]
        for (title, w, a), cell in zip(cols, cells):
            if x > LEFT:
                c.line(x, y, x, y - ROW)
            if a == "l" and c.stringWidth(_t(cell), "Times-Roman", 9) > w - 8:      # a long product description wraps onto a second line instead of being cut off
                c.setFont("Times-Roman", 8)
                for k, part in enumerate(_wrap(c, cell, "Times-Roman", 8, w - 10, 2)):
                    c.drawString(x + 6, y - 10 - k * 9, part)
                c.setFont("Times-Roman", 9)
                x += w
                continue
            cell = _fit(c, cell, "Times-Roman", 9, w - 8)
            if a == "l":
                c.drawString(x + 6, y - 14, cell)
            elif a == "r":
                c.drawRightString(x + w - 6, y - 14, cell)
            else:
                c.drawCentredString(x + w / 2, y - 14, cell)
            x += w
        y -= ROW
        n += 1
    return n, y


def _bank_lines(ag: dict) -> list[tuple[str, str]]:
    """(label, value) for each bank detail the agency has saved. Nothing is invented: an unset field is not printed, and the block is omitted when all three are empty."""
    rows = [("Account Number", ag.get("bank_account_number")), ("Bank Name", ag.get("bank_name")), ("IFSC Code", ag.get("bank_ifsc"))]   # the order a payer reads: account, bank, IFSC
    return [(k, _t(str(v).strip())) for k, v in rows if v is not None and str(v).strip()]


def _bottom(c: canvas.Canvas, ctx: dict) -> None:
    """Totals, bank details, signatures, amount in words, declaration and footer: fixed positions measured from the page bottom, so they stay at the bottom whatever the row count.
    Left: bank details, then the authorised signature (with 'For <agency>' centred beneath its line). Lower middle: the recipient's signature. Right: the totals, headed by a centred 'Prices Inclusive of GST'."""
    ag, t = ctx["agency"], ctx["totals"]
    name = ag.get("display_name") or ag.get("legal_name") or ""
    top = 238                                                    # baseline of the first totals row
    # ---- totals (right) ----
    dt = Decimal(t.get("discount_total") or 0)
    gross_amt = Decimal(t["subtotal"])
    cg, sg, ig = Decimal(t["cgst"]), Decimal(t["sgst"]), Decimal(t["igst"])
    rows = [("Gross Product Amount", money(gross_amt))]
    if dt > 0:
        dl = "Discount" + (f" ({Decimal(t['discount_value']).normalize():f}%)" if t.get("discount_type") == "PERCENT" and t.get("discount_value") is not None else "")
        rows.append((dl, "- " + money(dt)))
    if ctx.get("tax_enabled") and (cg or sg or ig):                 # GST is INSIDE the price: the taxable value and the GST are shown, never added again
        rows.append(("Taxable Value", money(gross_amt - dt - cg - sg - ig)))
        if cg or sg:
            rows += [("CGST (incl.)", money(cg)), ("SGST (incl.)", money(sg))]
        if ig:
            rows.append(("IGST (incl.)", money(ig)))
    ro = Decimal(t["round_off"])
    prev = Decimal(t.get("balance_payable") or 0)
    got = Decimal(t.get("received") or 0)
    credit = Decimal(t.get("return_credit") or 0)
    rows += [("Round Off", f"({'-' if ro < 0 else '+'} {abs(ro):.2f})"), ("Current Invoice Amount", money(t["gross"])), ("Previous Outstanding", money(prev)),
             ("Total Payable", money(t["amount_payable"])), (f"Received ({t['paid_by']})" if t.get("paid_by") and got > 0 else "Payment Received", "- " + money(got))] + ([("Return Credit", "- " + money(credit))] if credit > 0 else []) + [
             ("Remaining Balance", money(Decimal(t["amount_payable"]) - got - credit))]
    c.setFont("Helvetica-BoldOblique", 9)
    c.drawCentredString(RIGHT - 120, top + 14, "Prices Inclusive of GST")           # centred over the totals block
    y = top
    for label, value in rows:
        bold = label in ("Current Invoice Amount", "Total Payable", "Remaining Balance")
        c.setFont("Helvetica-Bold" if bold else "Helvetica", 9)
        c.drawString(RIGHT - 215, y, label)
        c.drawString(RIGHT - 95, y, ": " + value)
        y -= 13
    # ---- bank details (left, under the notes) ----
    bank = _bank_lines(ag)
    if bank:
        # A wide, clearly framed box: a grey title band (the same grey as the table header), then one labelled row per saved detail. It starts level with the 'Prices Inclusive of GST'
        # heading of the totals block and ends well above the signature lines, so it never touches the signing space or the totals.
        bx, bw, title_h, row_h = LEFT + 10, 300.0, 20.0, 16.0
        bh = title_h + row_h * len(bank) + 6
        btop = top + 24
        c.setLineWidth(0.8)
        c.setFillColorRGB(0.91, 0.91, 0.91)
        c.rect(bx, btop - title_h, bw, title_h, stroke=0, fill=1)
        c.setFillColorRGB(0, 0, 0)
        c.rect(bx, btop - bh, bw, bh)
        c.setLineWidth(0.5)
        c.line(bx, btop - title_h, bx + bw, btop - title_h)
        c.setFont("Helvetica-Bold", 10)
        c.drawString(bx + 10, btop - 14, "Bank Details")
        for i, (k, v) in enumerate(bank):
            y = btop - title_h - 14 - i * row_h
            c.setFont("Helvetica-Bold", 9)
            c.drawString(bx + 10, y, k)
            c.drawString(bx + 88, y, ":")
            c.setFont("Helvetica-Bold" if k == "Account Number" else "Helvetica", 10)   # the account number is the detail a payer must copy exactly
            c.drawString(bx + 98, y, _fit(c, v, "Helvetica-Bold" if k == "Account Number" else "Helvetica", 10, bw - 98 - 10))
    # ---- signatures: each has its own centred line; "For <agency>" and "( Authorized Signatory )" sit centred beneath the authorized line ----
    sig_y, aw, ax, rx = 142, 130, LEFT + 10, LEFT + 175
    c.setLineWidth(0.8)
    c.line(ax, sig_y, ax + aw, sig_y)
    c.line(rx, sig_y, rx + aw, sig_y)
    c.setFont("Helvetica-Bold", 9.5)
    c.drawCentredString(ax + aw / 2, sig_y - 13, "For " + _fit(c, name, "Helvetica-Bold", 9.5, aw - 14))
    c.setFont("Helvetica", 9)
    c.drawCentredString(ax + aw / 2, sig_y - 25, "( Authorized Signatory )")
    c.drawCentredString(rx + aw / 2, sig_y - 13, "Recipient's Signature")
    c.setFont("Helvetica-Bold", 10)
    c.drawString(LEFT + 10, 92, "Amount in words: ")
    c.setFont("Helvetica", 9)
    c.drawString(LEFT + 10 + c.stringWidth("Amount in words: ", "Helvetica-Bold", 10), 92, _fit(c, amount_in_words(t["gross"]), "Helvetica", 9, RIGHT - LEFT - 130))
    decl = ag.get("invoice_declaration")
    if decl:
        c.setFont("Helvetica-Bold", 9)
        c.drawString(LEFT + 10, 76, "Declaration:")
        c.setFont("Helvetica", 8)
        for i, line in enumerate(_wrap(c, decl, "Helvetica", 8, RIGHT - LEFT - 90, 3)):
            c.drawString(LEFT + 72, 76 - i * 10, line)
    if ag.get("invoice_footer"):
        c.setFont("Helvetica-Oblique", 8)
        c.drawString(LEFT + 10, 46, _fit(c, ag["invoice_footer"], "Helvetica-Oblique", 8, RIGHT - LEFT - 20))


def _draw(ctx: dict, total_pages: int | None) -> tuple[bytes, int]:
    buf = BytesIO()
    c = _Canvas(buf, pagesize=A4, pageCompression=1, invariant=1)   # invariant: no run-dependent timestamp / id, so the same invoice version always renders to identical bytes
    title = ctx.get("invoice_number") or "Draft invoice"
    c.setTitle(_t(f"Invoice {title}"))
    c.setAuthor(_t(ctx["agency"].get("display_name") or ""))
    c.setCreator("INAIVO")
    c.setViewerPreference("PrintScaling", "None")                 # print at 100%: the A4 page is not shrunk to fit
    lines, tax = ctx["lines"], bool(ctx.get("tax_enabled"))
    mark = {"DRAFT": "DRAFT", "CANCELLED": "CANCELLED"}.get(ctx["status"])
    n, page, need_totals_page = 0, 0, False
    while True:
        page += 1
        if mark:
            _watermark(c, mark)                                   # behind the content
        top_y = _header(c, ctx, page == 1)
        y = _table_header(c, top_y, tax) if not need_totals_page else top_y
        end_y = y
        if not need_totals_page:
            remaining = len(lines) - n
            if remaining * ROW <= y - BOTTOM_BLOCK_TOP:
                floor, limit = BOTTOM_BLOCK_TOP, len(lines)             # everything left fits above the totals block: this is the last page
            elif remaining * ROW <= y - 70:
                floor, limit = 70, len(lines) - 1                       # would leave the totals alone on a page: hold one row back so the totals page still carries a product row
            else:
                floor, limit = 70, len(lines)
            n, end_y = _rows(c, y, lines, n, floor, tax, limit)
        done = n >= len(lines)
        last = done and (end_y >= BOTTOM_BLOCK_TOP or need_totals_page)   # otherwise the totals block gets a page of its own
        if done and not last:
            need_totals_page = True
        if last:
            if not need_totals_page:
                _fill_table(c, end_y, BOTTOM_BLOCK_TOP, tax)             # the table runs down to the totals block, so the page is used top to bottom (A4, no half-empty sheet)
            _bottom(c, ctx)
        frame_bottom = 40.0
        c.setLineWidth(1.4)
        c.rect(LEFT - 2, frame_bottom, RIGHT - LEFT + 4, H - 30 - frame_bottom)      # outer frame: always the full A4 page
        c.setFont("Times-Roman", 9)
        c.drawString(LEFT - 10, frame_bottom - 14, f"Page: {page} of {total_pages if total_pages else '?'}")
        c.setFont("Helvetica", 8)
        c.drawString(LEFT + 200, frame_bottom - 14, "This is a Computer generated document")
        c.showPage()
        if last:
            break
    c.save()
    return buf.getvalue(), page


def render_invoice_pdf(ctx: dict) -> bytes:
    """ctx keys: status, invoice_number, invoice_date (aware datetime), agency{}, buyer{}, vehicle_number, tax_enabled, lines[], totals{}, logo (bytes|None)."""
    _, pages = _draw(ctx, None)      # the first pass only counts pages, so every footer can say "Page x of y"
    return _draw(ctx, pages)[0]
