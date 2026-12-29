import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/inventory/line_receipt.dart';
import 'package:inaivo/features/inventory/line_sale.dart';

import 'role_parity_test.dart' show size;

final bill = <String, dynamic>{'saleNumber': 'LS-2612-00001', 'createdAt': '2026-12-29T08:30:00Z', 'shopName': 'Afshi Stores', 'buyer': {'phone': '9111111111'}, 'salesmanName': 'Gokul', 'registrationNumber': 'TN52L1392',
  'agency': {'display_name': 'SRS Agencies', 'address_line1': '12 Market Road', 'city': 'Kallakurichi', 'phone': '9000000000'},
  'items': [{'name': 'Bisleri 1L', 'pieces': 36, 'piecesPerCase': 12, 'casePrice': 150, 'amount': 450}, {'name': 'Bisleri 2L with a much longer product name', 'pieces': 18, 'piecesPerCase': 9, 'casePrice': 220, 'amount': 440}],
  'subtotal': 890, 'discount': 0, 'roundOff': 0, 'total': 890, 'paid': 890, 'credit': 0, 'method': 'CASH', 'paymentStatus': 'PENDING'};

void main() {
  test('a figure the server did not send is a dash, never zero', () {
    expect(receiptMoney(null), '-');
    expect(receiptItems([{'name': 'x', 'pieces': 12, 'piecesPerCase': 12, 'casePrice': 150}]).single.$3, '-');
  });

  testWidgets('the paper carries the agency address and phone, the shop phone and the closing line', (t) async {
    size(t, 390, 1500);
    await t.pumpWidget(MaterialApp(home: ReceiptPreviewScreen(savedReceipt(bill))));
    for (final x in ['12 Market Road', 'Kallakurichi', 'Phone: 9000000000', 'Phone: 9111111111', 'Thank you! Purchase again.']) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
  });

  for (final w in [320.0, 390.0]) {
    testWidgets('the receipt fits at $w px in both paper sizes; a bill not yet made cannot be printed', (t) async {
      size(t, w, 1500);
      await t.pumpWidget(MaterialApp(home: ReceiptPreviewScreen(savedReceipt(bill))));
      expect(find.text('SRS Agencies'), findsOneWidget);
      expect(find.byKey(const Key('receipt-print')), findsOneWidget);
      for (final mm in [58, 80]) {
        await t.tap(find.byKey(Key('paper-$mm')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(MaterialApp(home: ReceiptPreviewScreen(Receipt(agency: 'SRS', date: 'today', customer: 'Afshi Stores', items: const [('Bisleri 1L', '3 cases', '-')], total: '-'))));
      expect(find.text('PREVIEW - NOT A BILL'), findsOneWidget);
      expect(find.byKey(const Key('receipt-print')), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('roll PDFs are made for 58 and 80 mm', (t) async {
    await t.runAsync(() async {
      for (final mm in [58, 80]) {
        File('../../build/local_sheet_preview/receipt-$mm.pdf')..createSync(recursive: true)..writeAsBytesSync(await buildReceiptPdf(savedReceipt(bill), widthMm: mm));
      }
    });
  });
}
