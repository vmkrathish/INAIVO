"""Writes the SAME fictional invoice as (a) the PDF the server renders and (b) the JSON the web app shows, so the four invoice views can be compared.
Output: <out>/<scenario>.pdf and <out>/<scenario>.json. Nothing touches a database; every value is made up.
Run from backend/:  python scripts/make_invoice_view_samples.py /tmp/inv_views"""
import datetime as dt
import json
import pathlib
import sys
from decimal import Decimal

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from app.services.invoice_pdf import render_invoice_pdf  # noqa: E402

AG = {"display_name": "SRS Agencies", "legal_name": "SRS Agencies", "address_line1": "Vayakkadhu, Mavelipalayam, Sankagiri", "city": "Salem", "postal_code": "637301", "phone": "9865882977",
      "email": "srs@example.test", "gstin": "33BBUPK9981Q1ZC", "fssai_number": None, "upi_id": "agency@example", "upi_payee_name": "Agency", "invoice_footer": "Thank you for your business.",
      "invoice_declaration": "I/We certify that the goods mentioned above are warranted."}
BANK = {"bank_name": "Sample Test Bank", "bank_account_number": "000012345678", "bank_ifsc": "TEST0000001"}
BUY = {"shop_name": "Kongu Mahal", "address": "Attur", "city": "Salem", "postal_code": "636102", "owner_name": "Owner", "customer_code": "CUS-100000000003", "phone": "9442655108", "route": "Attur", "gstin": None}
LONG = "Coca-Cola Original Taste 250 ml Returnable Glass Bottle Extra Long Description For Wrapping"
# (name, pieces per case, pieces, case rate, amount)
ITEMS = [("Bisleri 1L", 12, 62, "150.00", "775.00"), (LONG, 24, 48, "480.00", "960.00"), ("Kinley Club Soda 750 ml", 24, 12, "300.00", "150.00")]
SUB, CG, SG = Decimal("1885.00"), Decimal("44.88"), Decimal("44.88")  # prices include 5% GST: 1885 * 5 / 105 = 89.76 (CGST + SGST, shown inside the price)
ID = lambda n: f"00000000-0000-4000-8000-{n:012d}"


def scenario(name: str, status: str, bank: dict, tax: bool = True):
    when = dt.datetime(2026, 11, 29, 8, 30, 15, tzinfo=dt.timezone.utc)
    cg, sg = (CG, SG) if tax else (Decimal(0), Decimal(0))
    lines = [{"line_no": i + 1, "description": n, "pieces": p, "ppc": ppc, "line_type": "ORDERED", "rate": r, "amount": a, "hsn": "", "piece_mrp": "20.00", "piece_rate": str((Decimal(r) / ppc).quantize(Decimal("0.01")))}
             for i, (n, ppc, p, r, a) in enumerate(ITEMS)]
    t = {"subtotal": str(SUB), "cgst": str(cg), "sgst": str(sg), "igst": "0", "round_off": "0.00", "gross": str(SUB), "credit_available": "0", "balance_payable": "0",
         "amount_payable": str(SUB), "received": "0"}
    ctx = {"status": status, "invoice_number": None if status == "DRAFT" else "INV-29-11-2026-001", "invoice_date": when, "agency": {**AG, **bank}, "buyer": BUY,
           "vehicle_number": None, "tax_enabled": tax, "lines": lines, "totals": t, "logo": None}
    ag_json = {"displayName": AG["display_name"], "legalName": AG["legal_name"], "addressLine1": AG["address_line1"], "city": AG["city"], "state": "Tamil Nadu", "postalCode": AG["postal_code"], "phone": AG["phone"],
               "email": AG["email"], "gstin": AG["gstin"], "upiId": AG["upi_id"], "invoiceFooter": AG["invoice_footer"], "invoiceDeclaration": AG["invoice_declaration"],
               "bankName": bank.get("bank_name"), "bankAccountNumber": bank.get("bank_account_number"), "bankIfsc": bank.get("bank_ifsc")}
    buy_json = {"shopName": BUY["shop_name"], "address": BUY["address"], "city": BUY["city"], "postalCode": BUY["postal_code"], "ownerName": BUY["owner_name"], "customerCode": BUY["customer_code"], "phone": BUY["phone"], "route": BUY["route"]}
    iso = when.isoformat().replace("+00:00", "Z")
    d = {"id": ID(50), "invoiceNumber": ctx["invoice_number"], "status": status, "displayStatus": status, "customerId": ID(20), "shopName": BUY["shop_name"], "ownerName": "Owner", "customerCode": BUY["customer_code"],
         "orderId": None, "orderNumber": None, "sourceType": "MANUAL", "invoiceDate": "2026-11-29", "issuedAt": None if status == "DRAFT" else iso, "createdAt": iso, "updatedAt": iso, "vehicleNumber": None, "notes": None,
         "cancelledAt": None, "cancelReason": None, "replacesInvoiceId": None, "replacesNumber": None, "replacedById": None, "versionId": ID(60), "versionNumber": 1, "subtotal": str(SUB), "cgstTotal": str(cg),
         "sgstTotal": str(sg), "igstTotal": "0", "roundOff": "0.00", "grandTotal": str(SUB), "balancePayable": "0.00", "creditAvailable": "0.00", "amountPayable": str(SUB), "paymentStatus": "UNPAID", "paidTotal": "0.00",
         "outstanding": str(SUB), "lines": [{"lineNo": i + 1, "productId": ID(10 + i), "productCode": f"P{i}", "productName": n, "hsnCode": None, "quantityPieces": p, "piecesPerCase": ppc, "ratePerCase": r, "unitPrice": "0",
                                              "lineTotal": a, "taxRate": "0", "cgstAmount": "0", "sgstAmount": "0", "igstAmount": "0", "lineType": "ORDERED", "orderItemId": None, "pieceMrp": "20.00",
                                              "pieceRate": str((Decimal(r) / ppc).quantize(Decimal("0.01")))} for i, (n, ppc, p, r, a) in enumerate(ITEMS)],
         "payments": [], "amountInWords": "One Thousand Eight Hundred And Eighty Five Rupees Only", "isSnapshot": status != "DRAFT", "agency": ag_json, "buyer": buy_json, "taxEnabled": tax,
         "receivedOnInvoice": "0.00", "previousOutstanding": "0.00", "totalPayable": str(SUB), "remainingBalance": str(SUB), "canIssue": status == "DRAFT", "blockers": []}
    return render_invoice_pdf(ctx), d


if __name__ == "__main__":
    out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/inv_views"); out.mkdir(parents=True, exist_ok=True)
    for name, status, bank in [("issued_bank", "ISSUED", BANK), ("draft_nobank", "DRAFT", {}), ("issued_partialbank", "ISSUED", {"bank_name": "Sample Test Bank", "bank_account_number": "000012345678"})]:
        pdf, js = scenario(name, status, bank)
        (out / f"{name}.pdf").write_bytes(pdf); (out / f"{name}.json").write_text(json.dumps(js))
        print(name, len(pdf))
