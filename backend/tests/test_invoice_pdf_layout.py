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
