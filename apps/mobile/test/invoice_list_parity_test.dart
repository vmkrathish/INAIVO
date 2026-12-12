import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/common.dart' show TableHead;
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';

import 'role_parity_test.dart' show Server, customerUser, host, invoice, officeUser, size;

/// The Invoices list mirrors the web list: same status labels, Gross and Payable columns, Order column,
/// "Issued in this view" footer, and a customer sees "My invoices" with no Drafts, Source or Shop. MOCKED API.
Server _server() => Server({'/invoices': {'items': [invoice(), {...invoice(status: 'DRAFT'), 'id': 'i2'}], 'total': 2, 'issuedTotal': '960.00'}});

void main() {
  staleDraftTests();
  editorGuardTests();
  testWidgets('staff: web status labels, columns, source filter and the issued-in-view footer', (t) async {
    size(t, 1280, 1200);
    await t.pumpWidget(host(const InvoicesScreen(), officeUser, _server())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    for (final l in ['All', 'Drafts', 'Unpaid', 'Part paid', 'Paid', 'Cancelled', 'Any source', 'From an order', 'Manual']) { expect(find.text(l), findsWidgets, reason: l); }
    expect(find.text('Invoices'), findsWidgets);
    expect(find.textContaining('Issued in this view'), findsOneWidget);
    expect(find.textContaining('2 invoices'), findsOneWidget);
  });
  testWidgets('customer: My invoices, no Drafts filter, no Source filter, no Shop column', (t) async {
    size(t, 1280, 1200);
    await t.pumpWidget(host(const InvoicesScreen(), customerUser, _server())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('My invoices'), findsWidgets);
    expect(find.text('Drafts'), findsNothing); expect(find.text('Any source'), findsNothing); expect(find.descendant(of: find.byType(TableHead), matching: find.text('Shop')), findsNothing);
    expect(find.text('Gross'), findsOneWidget); expect(find.text('Payable'), findsOneWidget);
  });
}

void editorGuardTests() {
  testWidgets('editing an issued invoice shows "no longer a draft" instead of the editor', (t) async {
    size(t, 1280, 1000);
    await t.pumpWidget(host(const InvoiceEditorScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice()}))); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('This invoice is no longer a draft'), findsOneWidget); expect(find.text('View invoice'), findsOneWidget);
    expect(find.text('Issue invoice now'), findsNothing);
  });
  testWidgets('a draft still opens in the editor with its lines loaded once', (t) async {
    size(t, 1280, 1000);
    final d = {...invoice(status: 'DRAFT'), 'lines': [{'productId': 'p1', 'productName': 'Test Cola', 'productCode': 'TC1', 'piecesPerCase': 12, 'quantityPieces': 12, 'lineType': 'ORDERED', 'ratePerCase': '120.00'}]};
    await t.pumpWidget(host(const InvoiceEditorScreen(id: 'i1'), officeUser, Server({'/invoices/i1': d}))); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('This invoice is no longer a draft'), findsNothing);
    expect(find.textContaining('Test Cola'), findsOneWidget);   // exactly one line: a reload must not duplicate lines
  });
}

/// A server that refuses the first save of the draft as stale (HTTP 409, code STALE_DRAFT), like the real API after someone else changed it.
class _StaleServer extends Server {
  _StaleServer(super.routes);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'PUT' && o.path == '/invoices/i1') {
      calls.add(o);
      return ResponseBody.fromString(jsonEncode({'code': 'STALE_DRAFT', 'message': 'This draft was changed by someone else.'}), 409, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return super.fetch(o, body, cancel);
  }
}

void staleDraftTests() {
  testWidgets('a stale-draft refusal reloads the draft once, without duplicating its lines', (t) async {
    size(t, 1280, 1600);
    final d = {...invoice(status: 'DRAFT'), 'lines': [{'productId': 'p1', 'productName': 'Test Cola', 'productCode': 'TC1', 'piecesPerCase': 12, 'quantityPieces': 12, 'lineType': 'ORDERED', 'ratePerCase': '120.00'}]};
    final s = _StaleServer({'/invoices/i1': d});
    await t.pumpWidget(host(const InvoiceEditorScreen(id: 'i1'), officeUser, s)); await t.pumpAndSettle();
    expect(s.calls.where((c) => c.method == 'GET' && c.path == '/invoices/i1').length, 1);
    final save = find.text('Save draft and preview');
    await t.ensureVisible(save); await t.tap(save); await t.pumpAndSettle();
    expect(s.calls.where((c) => c.method == 'PUT').length, 1);
    expect(s.calls.where((c) => c.method == 'GET' && c.path == '/invoices/i1').length, 2, reason: 'the editor must load the current draft again');
    expect(find.textContaining('Test Cola'), findsOneWidget, reason: 'a reload must not duplicate lines');
    expect(find.text('This invoice is no longer a draft'), findsNothing);
  });
}
