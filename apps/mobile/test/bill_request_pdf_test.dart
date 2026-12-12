import 'dart:convert';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/requests/bill_request_pdf.dart';
import 'package:inaivo/features/requests/requests_screens.dart';

import 'role_parity_test.dart' show FakePdf, Server, host, officeUser, size;

/// Bill request: "Print / save as PDF" on FULFILLED and APPROVED requests builds a real PDF from the API data and hands it to the print service; the page also shows the product code and the raised-again note. MOCKED API.
Map<String, dynamic> req(String status) => {'id': 'b1', 'requestNumber': 'BR-0007', 'status': status, 'shopName': 'Corner Store', 'salesmanName': 'Test Salesman', 'lineCount': 1, 'pieces': 24, 'editable': false,
  'notes': 'Deliver before noon', 'correctsRequestNumber': 'BR-0003', 'reviewedByName': 'Office', 'invoiceNumber': 'SRS/009', 'orderNumber': 'ORD-0011', 'events': <dynamic>[],
  'items': [{'id': 'x1', 'productId': 'p1', 'productName': 'Test Cola', 'productCode': 'TC1', 'unitName': 'Case', 'quantity': 2, 'pieces': 24}]};

void main() {
  for (final st in ['FULFILLED', 'APPROVED']) {
    testWidgets('$st: Print / save as PDF sends a PDF named after the request', (t) async {
      size(t, 1280, 1600); final pdf = FakePdf();
      await t.pumpWidget(host(const BillRequestDetailScreen(id: 'b1'), officeUser, Server({'/bill-requests/b1': req(st)}), pdf: pdf)); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('Test Cola (TC1)'), findsOneWidget); expect(find.byKey(const Key('raised-again')), findsOneWidget);
      await t.tap(find.text('Print / save as PDF')); await t.pumpAndSettle();
      expect(pdf.events, ['print:Bill-request-BR-0007.pdf']);
      expect(String.fromCharCodes(pdf.last!.take(5)), '%PDF-');
    });
  }
  for (final st in ['DRAFT', 'SUBMITTED', 'REJECTED', 'CANCELLED']) {
    testWidgets('$st: no print button (the web offers it only for approved or billed requests)', (t) async {
      size(t, 1280, 1600);
      await t.pumpWidget(host(const BillRequestDetailScreen(id: 'b1'), officeUser, Server({'/bill-requests/b1': req(st)}))); await t.pumpAndSettle();
      expect(find.text('Print / save as PDF'), findsNothing);
    });
  }
  test('the PDF builder uses only the data it is given and survives missing optional fields', () async {
    final bytes = await buildBillRequestPdf({'requestNumber': 'BR-1', 'status': 'APPROVED', 'items': <dynamic>[]});
    expect(utf8.decode(bytes.take(8).toList(), allowMalformed: true), startsWith('%PDF-'));
    expect(billRequestFileName('BR/1 x'), 'Bill-request-BR-1-x.pdf');
  });
}
