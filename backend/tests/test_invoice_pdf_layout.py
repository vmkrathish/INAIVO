"""Layout of the generated invoice PDF (pure renderer, no database): logo, QR, bottom block, pagination."""
import datetime as dt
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


def test_the_srs_logo_is_drawn_when_no_logo_was_uploaded():
    pdf = render_invoice_pdf(ctx(1))
    assert invoice_pdf._DEFAULT_LOGO.is_file()
    assert b"/Subtype /Image" in pdf


def test_an_unreadable_uploaded_logo_falls_back_to_the_bundled_one_and_never_fails():
    pdf = render_invoice_pdf(ctx(1, logo=b"this is not an image"))
    assert pdf.startswith(b"%PDF") and b"/Subtype /Image" in pdf


def test_a_readable_uploaded_logo_wins_over_the_bundled_one():
    from PIL import Image
    from io import BytesIO
    buf = BytesIO(); Image.new("RGB", (30, 30), (200, 10, 10)).save(buf, "PNG")
    assert invoice_pdf._logo_bytes(ctx(1, logo=buf.getvalue())) == buf.getvalue()


@pytest.mark.parametrize("rows", [1, 5, 12])
def test_up_to_twelve_rows_fit_one_page_with_the_whole_bottom_block(rows):
    pdf = render_invoice_pdf(ctx(rows))
    assert pages(pdf) == 1
    t = text(pdf, 1)
    for needle in ("For SRS Agency", "Authorized Signatory", "Recipient's Signature", "Total Invoice", "Round Off", "Gross Amount", "Credit Available", "Balance Payable",
                   "Amount Payable", "Amount in words", "Declaration", "Thank you for your business", "This is a Computer generated document"):
        assert needle in t, needle


@pytest.mark.parametrize("rows", [13, 20, 45])
def test_longer_invoices_carry_the_bottom_block_only_on_the_last_page_together_with_a_product_row(rows):
    pdf = render_invoice_pdf(ctx(rows))
    n = pages(pdf)
    assert n >= 2
    for p in range(1, n):
        assert "Amount Payable" not in text(pdf, p) and "Recipient's Signature" not in text(pdf, p)
    last = text(pdf, n)
    assert "Amount Payable" in last and "Recipient's Signature" in last
    assert re.search(r"^\s*\d+\.\s+Item", last, re.M), "the totals page must not be a page without product rows"
    assert sum(len(re.findall(r"^\s*\d+\.\s+Item", text(pdf, p), re.M)) for p in range(1, n + 1)) == rows


def test_the_draft_status_label_stays_inside_the_header_box():
    pdf = render_invoice_pdf(ctx(2, "DRAFT"))
    assert pages(pdf) == 1 and "NOT A TAX INVOICE" in text(pdf, 1)
