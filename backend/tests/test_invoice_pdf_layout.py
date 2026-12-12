"""Layout of the generated invoice PDF (pure renderer, no database): logo, QR, bottom block, pagination."""
import datetime as dt
import pathlib
import re
import shutil
import subprocess
import tempfile
from decimal import Decimal

import pytest

from app.services import invoice_pdf
from app.services.invoice_pdf import render_invoice_pdf

AG = {"display_name": "SRS Agency", "legal_name": "", "address_line1": "Vayakkadhu, Mavelipalayam, Sankagiri", "city": "Salem", "postal_code": "637301", "phone": "9865882977",
      "email": "srsagenciesandco@gmail.com", "gstin": "33BBUPK9981Q1ZC", "fssai_number": None, "upi_id": "kumarsrs2977@oksbi", "upi_payee_name": "Kumar",
      "invoice_footer": "Thank you for your business.", "invoice_declaration": "I/We certify that the goods mentioned above are warranted."}
BUY = {"shop_name": "Kongu Mahal", "address": "Attur", "city": "Salem", "postal_code": None, "owner_name": "SSS", "customer_code": "CUS-100000000003", "phone": "9442655108", "route": "Attur"}


def ctx(rows, status="ISSUED", logo=None):
    lines, sub = [], Decimal(0)
    for i in range(rows):
        amt = Decimal("150.00") * 24 * (i + 1)
        sub += amt
        lines.append({"line_no": i + 1, "description": f"Item {i + 1}", "pieces": 24 * (i + 1), "ppc": 24, "line_type": "ORDERED", "rate": "150.00", "amount": str(amt), "hsn": ""})
    t = {"subtotal": str(sub), "cgst": "0", "sgst": "0", "igst": "0", "round_off": "0", "gross": str(sub), "credit_available": "0", "balance_payable": "0", "amount_payable": str(sub)}
    return {"status": status, "invoice_number": "INV-05-07-2025-001" if status != "DRAFT" else None, "invoice_date": dt.datetime(2025, 7, 5, 1, 4, 15, tzinfo=dt.timezone.utc),
            "agency": AG, "buyer": BUY, "vehicle_number": None, "tax_enabled": False, "lines": lines, "totals": t, "logo": logo}


def pages(pdf: bytes) -> int:
    return len(re.findall(rb"/Type\s*/Page\b", pdf))


def text(pdf: bytes, page: int) -> str:
    if not shutil.which("pdftotext"):
        pytest.skip("pdftotext not installed")
    with tempfile.NamedTemporaryFile(suffix=".pdf") as f:
        f.write(pdf); f.flush()
        return subprocess.run(["pdftotext", "-f", str(page), "-l", str(page), "-layout", f.name, "-"], capture_output=True, text=True, check=True).stdout


def png(color=(200, 10, 10)) -> bytes:
    from io import BytesIO
    from PIL import Image
    buf = BytesIO(); Image.new("RGB", (40, 40), color).save(buf, "PNG")
    return buf.getvalue()


def test_no_logo_leaves_the_logo_area_blank_no_picture_no_initials_no_placeholder():
    pdf = render_invoice_pdf(ctx(1))
    assert b"/Subtype /Image" not in pdf                     # no image of any kind
    assert not (pathlib.Path(invoice_pdf.__file__).resolve().parent.parent / "assets" / "srs_logo.png").exists()
    assert not re.search(r"^\s*SA\s", text(pdf, 1), re.M) and not hasattr(invoice_pdf, "_logo_placeholder")


def test_the_saved_agency_logo_is_the_only_logo_drawn():
    assert b"/Subtype /Image" in render_invoice_pdf(ctx(1, logo=png()))


def test_an_unreadable_saved_logo_leaves_the_area_blank_not_a_false_logo_and_never_fails():
    pdf = render_invoice_pdf(ctx(1, logo=b"this is not an image"))
    assert pdf.startswith(b"%PDF") and b"/Subtype /Image" not in pdf


def test_every_agency_detail_comes_from_the_profile_and_nothing_from_old_invoices():
    other = {**AG, "display_name": "Acme Traders", "owner_name": "Priya N", "address_line1": "12 Market Road", "city": "Madurai", "postal_code": "625001", "phone": "9000000001",
             "email": "hello@acme.example", "gstin": "33AAAAA0000A1Z5", "fssai_number": "10000000000001", "upi_id": "acme@okhdfc", "upi_payee_name": "Acme"}
    c = ctx(1); c["agency"] = other
    t = text(render_invoice_pdf(c), 1)
    for shown in ("Acme Traders", "12 Market Road, Madurai -625001", "PINCODE: 625001", "Contact: 9000000001", "hello@acme.example", "33AAAAA0000A1Z5",
                  "10000000000001", "acme@okhdfc"):
        assert shown in t, shown
    for old in ("SRS", "Vayakkadhu", "Sankagiri", "9865882977", "srsagenciesandco", "33BBUPK9981Q1ZC", "kumarsrs2977", "M Kumar"):
        assert old not in t, old
    assert "Proprietor" not in t and "Priya N" not in t   # the proprietor stays in the Agency Profile and is never printed on an invoice


def test_empty_profile_fields_print_a_dash_or_disappear_and_never_none_or_invented_text():
    bare = {"display_name": "Acme Traders", "legal_name": "", "address_line1": None, "address_line2": None, "locality": None, "city": None, "postal_code": None, "phone": "",
            "email": None, "gstin": "", "fssai_number": None, "upi_id": None, "upi_payee_name": None, "owner_name": None, "invoice_footer": None, "invoice_declaration": None}
    c = ctx(1); c["agency"] = bare
    pdf = render_invoice_pdf(c)
    t = text(pdf, 1)
    assert "Contact: \u2014" in t and "E-mail : \u2014" in t and "GSTIN NO: \u2014" in t and "FSSAI NO: \u2014" in t
    assert "None" not in t and "Proprietor" not in t and "PINCODE" not in t and "Declaration" not in t and "UPI ID" not in t
    nameless = ctx(1); nameless["agency"] = {}
    assert render_invoice_pdf(nameless).startswith(b"%PDF")        # an empty profile never breaks the invoice


@pytest.mark.parametrize("rows", [1, 5, 12])
def test_up_to_twelve_rows_fit_one_page_with_the_whole_bottom_block(rows):
    pdf = render_invoice_pdf(ctx(rows))
    assert pages(pdf) == 1
    t = text(pdf, 1)
    for needle in ("For SRS Agency", "Authorized Signatory", "Recipient's Signature", "Gross Product Amount", "Round Off", "Current Invoice Amount", "Previous Outstanding", "Payment Received", "Remaining Balance",
                   "Total Payable", "Amount in words", "Declaration", "Thank you for your business", "This is a Computer generated document"):
        assert needle in t, needle


@pytest.mark.parametrize("rows", [13, 20, 45])
def test_longer_invoices_carry_the_bottom_block_only_on_the_last_page_together_with_a_product_row(rows):
    pdf = render_invoice_pdf(ctx(rows))
    n = pages(pdf)
    assert n >= 2
    for p in range(1, n):
        assert "Total Payable" not in text(pdf, p) and "Recipient's Signature" not in text(pdf, p)
    last = text(pdf, n)
    assert "Total Payable" in last and "Recipient's Signature" in last
    assert re.search(r"^\s*\d+\.\s+Item", last, re.M), "the totals page must not be a page without product rows"
    assert sum(len(re.findall(r"^\s*\d+\.\s+Item", text(pdf, p), re.M)) for p in range(1, n + 1)) == rows


def test_the_draft_status_label_stays_inside_the_header_box():
    pdf = render_invoice_pdf(ctx(2, "DRAFT"))
    assert pages(pdf) == 1 and "NOT A TAX INVOICE" in text(pdf, 1)


def test_a_draft_and_an_issued_invoice_never_show_the_proprietor_and_keep_every_other_detail():
    for status in ("DRAFT", "ISSUED"):
        c = ctx(1); c["status"] = status; c["agency"] = {**AG, "owner_name": "M Kumar"}
        t = text(render_invoice_pdf(c), 1)
        assert "Proprietor" not in t and "M Kumar" not in t, status
        for kept in ("SRS Agency", "PINCODE: 637301", "Contact: 9865882977", "srsagenciesandco@gmail.com", "33BBUPK9981Q1ZC", "FSSAI NO", "kumarsrs2977@oksbi"):
            assert kept in t, (status, kept)


# ---- GST-inclusive wording, bank details and the restructured bottom block -------------------------------------------------------------------------------------
def test_prices_inclusive_of_gst_is_printed_with_the_totals_for_issued_and_draft_invoices():
    for status in ("ISSUED", "DRAFT"):
        t = text(render_invoice_pdf(ctx(2, status)), 1)
        assert "Prices Inclusive of GST" in t
        assert t.index("Prices Inclusive of GST") < t.index("Gross Product Amount")      # headed above the totals
    assert "NOT A TAX INVOICE" in text(render_invoice_pdf(ctx(1, "DRAFT")), 1)               # a draft is never labelled a tax invoice


def test_bank_details_print_only_what_the_agency_saved_and_never_a_made_up_value():
    c = ctx(2); c["agency"] = {**AG, "bank_name": "Test Bank", "bank_account_number": "100200300400", "bank_ifsc": "TEST0ABC123"}
    t = text(render_invoice_pdf(c), 1)
    for needle in ("Bank Details", "Bank Name", "Test Bank", "Account Number", "100200300400", "IFSC Code", "TEST0ABC123"):
        assert needle in t, needle
    none = text(render_invoice_pdf(ctx(2)), 1)
    assert "Bank Details" not in none and "Account Number" not in none and "IFSC" not in none          # no bank saved: no block, no placeholder
    part = ctx(2); part["agency"] = {**AG, "bank_name": "Some Bank"}
    p = text(render_invoice_pdf(part), 1)
    assert "Some Bank" in p and "Account Number" not in p and "IFSC" not in p


def test_signatures_sit_left_and_lower_middle_and_the_bank_block_does_not_overlap_the_totals():
    c = ctx(3); c["agency"] = {**AG, "bank_name": "Test Bank", "bank_account_number": "100200300400", "bank_ifsc": "TEST0ABC123"}
    t = text(render_invoice_pdf(c), 1)
    lines = t.splitlines()
    fr = next(i for i, l in enumerate(lines) if "For SRS Agency" in l)
    assert "Recipient's Signature" in lines[fr] and lines[fr].index("For SRS Agency") < lines[fr].index("Recipient's Signature")   # the recipient's label sits beside "For <agency>", to its right
    auth = next(i for i, l in enumerate(lines) if "Authorized Signatory" in l)
    assert auth > fr                                                                          # "( Authorized Signatory )" is below "For <agency>", which is below the signature line
    assert t.index("Prices Inclusive of GST") < t.index("Gross Product Amount") < t.index("For SRS Agency")
    for l in t.splitlines():
        assert not ("Bank Details" in l and "Gross Product Amount" in l and l.index("Bank Details") > l.index("Gross Product Amount"))


def test_gst_inside_the_price_shows_taxable_value_and_the_included_gst_and_the_total_is_not_increased():
    c = ctx(1)
    c["tax_enabled"] = True
    c["totals"].update({"subtotal": "1820.00", "cgst": "43.34", "sgst": "43.33", "igst": "0.00", "round_off": "0.00", "gross": "1820.00", "amount_payable": "1820.00"})
    t = text(render_invoice_pdf(c), 1)
    assert "Taxable Value" in t and "1,733.33" in t.replace("Rs.", "") or "1733.33" in t
    assert "CGST (incl.)" in t and "SGST (incl.)" in t and "IGST" not in t
    assert t.count("1820.00") + t.count("1,820.00") >= 2                                    # gross amount and current invoice amount are the same figure
    inter = ctx(1); inter["tax_enabled"] = True
    inter["totals"].update({"subtotal": "1820.00", "cgst": "0.00", "sgst": "0.00", "igst": "86.67", "gross": "1820.00", "amount_payable": "1820.00"})
    ti = text(render_invoice_pdf(inter), 1)
    assert "IGST (incl.)" in ti and "CGST" not in ti


def test_an_issued_gst_invoice_is_marked_tax_invoice_and_a_draft_never_is():
    issued = {**ctx(1), "tax_enabled": True}
    assert "TAX INVOICE" in text(render_invoice_pdf(issued), 1) and "NOT A TAX INVOICE" not in text(render_invoice_pdf(issued), 1)
    draft = {**ctx(1, status="DRAFT"), "tax_enabled": True}
    t = text(render_invoice_pdf(draft), 1)
    assert "NOT A TAX INVOICE" in t and len(re.findall(r"TAX INVOICE", t)) == 1          # only inside "NOT A TAX INVOICE"
    assert "TAX INVOICE" not in text(render_invoice_pdf(ctx(1)), 1)                       # no GST on the invoice: no tax-invoice label


def test_a_long_product_description_wraps_onto_a_second_line_instead_of_being_cut_off():
    c = ctx(2)
    c["lines"][0]["description"] = "Coca-Cola Original Taste 250 ml Returnable Glass Bottle Extra Long Description For Wrapping"
    t = text(render_invoice_pdf(c), 1)
    assert "Extra Long Description For Wrapping" in t and "..." not in t


def _mediabox(pdf: bytes) -> list[float]:
    m = re.search(rb"/MediaBox\s*\[\s*([\d.\s-]+?)\s*\]", pdf)
    return [float(x) for x in m.group(1).split()]


def _words(pdf: bytes, page: int) -> list[tuple[float, float, float, float, str]]:
    if not shutil.which("pdftotext"):
        pytest.skip("pdftotext not installed")
    with tempfile.NamedTemporaryFile(suffix=".pdf") as f:
        f.write(pdf); f.flush()
        html = subprocess.run(["pdftotext", "-bbox", "-f", str(page), "-l", str(page), f.name, "-"], capture_output=True, text=True, check=True).stdout
    import html as _html
    return [(float(a), float(b), float(c), float(d), _html.unescape(w)) for a, b, c, d, w in re.findall(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">([^<]*)</word>', html)]


@pytest.mark.parametrize("rows, expected_pages", [(1, 1), (3, 1), (12, 1), (60, 2)])
def test_every_invoice_is_a_true_a4_portrait_page_and_one_page_when_the_content_fits(rows, expected_pages):
    pdf = render_invoice_pdf(ctx(rows))
    box = _mediabox(pdf)
    assert box[:2] == [0.0, 0.0] and abs(box[2] - 595.28) < 0.05 and abs(box[3] - 841.89) < 0.05           # A4 portrait: 210 x 297 mm
    assert b"/CropBox" not in pdf or re.search(rb"/CropBox\s*\[\s*0\s+0\s+595\.2", pdf)                       # no smaller crop box
    assert pages(pdf) >= expected_pages and (expected_pages > 1 or pages(pdf) == 1)
    assert b"/PrintScaling /None" in pdf                                                                       # a print dialog must not shrink the page


def test_content_stays_inside_the_page_margins_and_the_frame_covers_the_whole_page():
    c = ctx(1); c["agency"] = {**AG, "bank_name": "Test Bank", "bank_account_number": "000012345678", "bank_ifsc": "TEST0ABC123"}
    pdf = render_invoice_pdf(c)
    words = _words(pdf, 1)
    assert words and all(x0 >= 8 and x1 <= 595.28 - 8 and y1 <= 841.89 - 8 for x0, _, x1, y1, _w in words)    # nothing clipped at the paper edge
    page_no = next(w for w in words if w[4] == "Page:")
    assert page_no[1] > 780                                                                                    # the footer line sits at the bottom of the A4 page: the invoice uses the whole sheet
    prices = next(w for w in words if w[4] == "Prices")
    assert 560 < prices[1] < 640                                                                               # the totals block is pinned in the lower part of the page, even for one product


def test_signature_lines_are_two_distinct_areas_on_one_baseline():
    pdf = render_invoice_pdf(ctx(2))
    words = {w[4]: w for w in _words(pdf, 1)}
    recipient = next(w for w in _words(pdf, 1) if w[4] == "Recipient's")
    for_word = next(w for w in _words(pdf, 1) if w[4] == "For")
    assert abs(recipient[1] - for_word[1]) < 3                                                                 # "For <agency>" and the recipient label share one baseline
    assert recipient[0] > for_word[2] + 40                                                                     # clearly separate columns
    assert "Authorized" in words


def test_a_multi_page_invoice_keeps_totals_and_signatures_on_the_last_page_only():
    pdf = render_invoice_pdf(ctx(60))
    n = pages(pdf)
    assert n >= 2
    assert "Prices Inclusive of GST" in text(pdf, n) and "Recipient's Signature" in text(pdf, n)
    for p in range(1, n):
        assert "Prices Inclusive of GST" not in text(pdf, p)


def test_bank_details_read_account_number_then_bank_name_then_ifsc_and_the_account_number_is_never_masked():
    c = ctx(2); c["agency"] = {**AG, "bank_name": "Test Bank", "bank_account_number": "1684135000009216", "bank_ifsc": "TEST0ABC123"}
    t = text(render_invoice_pdf(c), 1)
    assert "1684135000009216" in t                                                              # the whole number, no X / * masking
    assert t.index("Account Number") < t.index("Bank Name") < t.index("IFSC Code")


def test_a_saved_logo_is_drawn_in_the_header_at_the_larger_size_with_its_own_proportions():
    from io import BytesIO
    from PIL import Image
    from app.services import invoice_pdf as ip
    assert (ip.LOGO_W, ip.LOGO_H) == (120.0, 80.0) and ip.LOGO_W / ip.LOGO_H == 1.5           # moderately larger than the old 96 x 66 box, same 3:2 shape as the real logo
    assert ip.LOGO_H + 8 <= ip.HEADER_H                                                         # the header grows with the logo: it keeps a margin and is never clipped
    buf = BytesIO(); Image.new("RGB", (300, 200), (20, 90, 40)).save(buf, "PNG")
    c = ctx(1); c["logo"] = buf.getvalue()
    with_logo, without = render_invoice_pdf(c), render_invoice_pdf(ctx(1))
    assert b"/Subtype /Image" in with_logo and b"/Subtype /Image" not in without                # no logo saved: nothing is drawn, no placeholder
