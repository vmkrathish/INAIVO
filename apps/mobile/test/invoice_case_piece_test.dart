import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/common.dart' show qtyText;
import 'package:inaivo/features/common/qty.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';
import 'role_parity_test.dart' show Server, adminUser, host, size;

/// The same vectors drive the Python backend test and the React test: Flutter, React and the server must agree on every row.
Map<String, dynamic> vectors() => jsonDecode(File('../../packages/contracts/qty-vectors.json').readAsStringSync()) as Map<String, dynamic>;
int paise(String v) { final p = v.split('.'); return int.parse(p[0]) * 100 + int.parse((p.length > 1 ? p[1] : '').padRight(2, '0')); }

/// Types a quantity in the cases.pieces notation into the two separate boxes.
Future<void> enterQty(WidgetTester t, String v) async {
  final parts = v.split('.');
  await t.enterText(find.byKey(const Key('cases-field')), parts[0]); await t.pump();
  await t.enterText(find.byKey(const Key('loose-field')), parts.length > 1 ? parts[1] : ''); await t.pumpAndSettle();
}

void main() {
  final v = vectors();
  group('Qty notation: the digits after the point are loose pieces, not a fraction of a case', () {
    for (final r in (v['parse'] as List).cast<Map<String, dynamic>>()) {
      test('${r['text']} at ${r['perCase']} per case', () {
        expect(parseQty(r['text'] as String, r['perCase'] as int), QtyParse.ok(r['cases'] as int, r['loose'] as int, r['total'] as int));
      });
    }
    test('5.02 at 12 is 62 pieces and 3.05 at 9 is 32 pieces', () { expect(parseQty('5.02', 12).total, 62); expect(parseQty('3.05', 9).total, 32); });
    for (final r in (v['reject'] as List).cast<Map<String, dynamic>>()) {
      test('rejects "${r['text']}" at ${r['perCase']}', () {
        final q = parseQty(r['text'] as String, r['perCase'] as int);
        expect(q.ok, isFalse); expect(q.message, contains(r['message'] as String));
      });
    }
    test('a product sold only in whole cases takes no loose pieces', () => expect(parseQty('0.01', 1).message, contains('whole cases')));
    for (final r in (v['format'] as List).cast<Map<String, dynamic>>()) {
      test('${r['total']} pieces at ${r['perCase']} prints ${r['text']}', () { expect(formatQty(r['total'] as int, r['perCase'] as int), r['text']); expect(qtyText(r['total'] as int, r['perCase'] as int), r['text']); });
    }
    test('round-trips every split exactly (reopening a draft rebuilds the same notation)', () {
      for (final per in [1, 6, 9, 12, 24, 40]) {
        for (final cases in [0, 1, 5, 10, 99]) {
          for (var loose = 0; loose < per; loose++) {
            final total = cases * per + loose; if (total == 0) continue;
            expect(parseQty(formatQty(total, per), per), QtyParse.ok(cases, loose, total));
          }
        }
      }
    });
  });

  group('price and amount', () {
    for (final r in (v['amount'] as List).cast<Map<String, dynamic>>()) {
      test('${r['text']} at ${r['perCase']} per case, case rate ${r['caseRate']} = ${r['amount']}', () {
        final q = parseQty(r['text'] as String, r['perCase'] as int), c = paise(r['caseRate'] as String);
        expect(paiseText(pieceRatePaise(c, r['perCase'] as int)), r['pieceRate']);
        expect(paiseText(lineAmountPaise(c, q.cases, q.loose, r['perCase'] as int)), r['amount']);
      });
    }
    test('loose pieces never cost more than one case, and the total never falls as pieces are added', () {
      for (final per in [3, 6, 9, 12, 24, 40]) {
        for (final rate in [60, 1000, 15000, 91000, 99999]) {
          var last = 0;
          for (var total = 1; total <= per * 3; total++) {
            final amount = lineAmountPaise(rate, total ~/ per, total % per, per);
            expect(amount, greaterThanOrEqualTo(last), reason: 'per=$per rate=$rate total=$total');
            if (total % per != 0) expect(amount - (total ~/ per) * rate, lessThanOrEqualTo(rate));
            last = amount;
          }
        }
      }
    });
  });

  test('Product Description is the catalogue name + pieces per case', () {
    expect(describeProduct('Bisleri 1L', 12), 'Bisleri 1L 12qty');
    expect(describeProduct('Coca-Cola Original 2.25L', 9), 'Coca-Cola Original 2.25L 9qty');
    expect(describeProduct('Tilo Citrus Lemon 200ml', 24), 'Tilo Citrus Lemon 200ml 24qty');
    expect(describeProduct('Bisleri Club Soda 300ml', 24), 'Bisleri Club Soda 300ml 24qty');
    expect(describeProduct('Bisleri 1L 12qty', 12), 'Bisleri 1L 12qty');
    expect(describeProduct('Bisleri 1L', 12, complementary: true), 'Bisleri 1L 12qty (Complementary)');
  });

  Map<String, dynamic> line(int no, String name, int pieces, int ppc, String rate, String total, {String? mrp, String? pr}) =>
      {'lineNo': no, 'productName': name, 'quantityPieces': pieces, 'piecesPerCase': ppc, 'ratePerCase': rate, 'lineTotal': total, 'pieceMrp': mrp, 'pieceRate': pr, 'lineType': 'ORDERED'};

  testWidgets('the invoice view prints the seven columns in order, with stored amounts and a derived piece rate for older lines', (t) async {
    size(t, 420, 1200);
    final lines = [line(1, 'Bisleri 1L', 62, 12, '150.00', '775.00', mrp: '20.00', pr: '12.50'), line(2, 'Coca-Cola Original 2.25L', 3, 9, '810.00', '270.00', mrp: '100.00', pr: '90.00'), line(3, 'Old line', 54, 24, '910.00', '2047.50')];
    await t.pumpWidget(MaterialApp(home: Scaffold(body: InvoiceLinesTable(lines: lines))));
    for (final h in InvoiceLinesTable.headers) { expect(find.text(h), findsOneWidget); }
    expect(InvoiceLinesTable.headers, ['Sno.', 'Product Description', 'Qty', 'Piece MRP', 'Piece Rate', 'Case Rate', 'Amount']);
    expect(InvoiceLinesTable.cells(lines[0], 0), ['1', 'Bisleri 1L 12qty', '5.02', 'Rs. 20.00', 'Rs. 12.50', 'Rs. 150.00', 'Rs. 775.00']);
    expect(InvoiceLinesTable.cells(lines[1], 1), ['2', 'Coca-Cola Original 2.25L 9qty', '0.03', 'Rs. 100.00', 'Rs. 90.00', 'Rs. 810.00', 'Rs. 270.00']);
    expect(InvoiceLinesTable.cells(lines[2], 2), ['3', 'Old line 24qty', '2.06', '—', 'Rs. 37.92', 'Rs. 910.00', 'Rs. 2,047.50']);   // an older issued line keeps its stored amount
    expect(find.byKey(const Key('invoice-lines-scroll')), findsOneWidget);   // narrow screens scroll sideways; columns stay aligned
    expect(t.takeException(), isNull);
  });

  const product = {'productId': 'p1', 'name': 'Bisleri 1L', 'productCode': 'BIS-1L', 'brand': 'Bisleri', 'piecesPerCase': 12, 'ratePerCase': '150.00', 'pieceMrp': '20.00', 'sellablePieces': 6000};
  testWidgets('one Qty field gives cases, loose pieces and the amount; bad input shows a message', (t) async {
    size(t, 420, 3000);
    final s = Server({'/invoices/lookup/products': [product], '/invoices/lookup/customers': [], '/routes': [], '/inventory/vehicles': []});
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).at(1), 'bis'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
    final qty = find.byKey(const Key('cases-field')); await t.ensureVisible(qty);
    expect(find.text('Bisleri 1L 12qty'), findsWidgets);
    String total() => t.widget<Text>(find.byKey(const Key('line-total'))).data!;
    await enterQty(t, '3'); expect(total(), 'Rs. 450.00');
    await enterQty(t, '0.03'); expect(total(), 'Rs. 37.50');
    await enterQty(t, '5.02'); expect(total(), 'Rs. 775.00'); expect(find.text('5 cases + 2 pieces = 62 pieces'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('piece-rate'))).data, 'Rs. 12.50');
    await enterQty(t, '10.11'); expect(total(), 'Rs. 1,637.50');
    await enterQty(t, '1.12'); expect(total(), 'Rs. 300.00'); expect(find.text('2 cases = 24 pieces'), findsOneWidget);       // 12 loose pieces became a case
    await enterQty(t, '0'); expect(find.textContaining('greater than zero'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('cases and loose pieces are two labelled boxes with their own placeholders, and the pack size is explained', (t) async {
    size(t, 420, 3000);
    final s = Server({'/invoices/lookup/products': [product], '/invoices/lookup/customers': [], '/routes': [], '/inventory/vehicles': []});
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).at(1), 'bis'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('cases-field')));
    expect(find.text('Cases'), findsOneWidget); expect(find.text('Loose Pieces'), findsOneWidget);
    expect(find.text('Enter number of cases'), findsOneWidget); expect(find.text('Enter number of pieces'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('pack-size'))).data, '1 case = 12 pieces. Extra loose pieces turn into cases automatically.');
    await t.enterText(find.byKey(const Key('cases-field')), '2a-'); await t.pump();
    expect(t.widget<TextField>(find.byKey(const Key('cases-field'))).controller!.text, '2');          // digits only
    String cs() => t.widget<TextField>(find.byKey(const Key('cases-field'))).controller!.text;
    String ls() => t.widget<TextField>(find.byKey(const Key('loose-field'))).controller!.text;
    Future<void> loose(String v) async { await t.enterText(find.byKey(const Key('cases-field')), ''); await t.pump(); await t.enterText(find.byKey(const Key('loose-field')), v); await t.pumpAndSettle(); }
    await loose('13'); expect([cs(), ls()], ['1', '1']); expect(find.text('1 case + 1 piece = 13 pieces'), findsOneWidget);
    await loose('25'); expect([cs(), ls()], ['2', '1']);
    await t.enterText(find.byKey(const Key('cases-field')), '5'); await t.pumpAndSettle(); expect([cs(), ls()], ['5', '1']);          // editing Cases keeps the loose pieces
    await t.enterText(find.byKey(const Key('loose-field')), '12'); await t.pumpAndSettle(); expect([cs(), ls()], ['6', '0']);          // the total is preserved
    expect(t.takeException(), isNull);
  });
}
