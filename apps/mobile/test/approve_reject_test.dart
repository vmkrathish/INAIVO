import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';
import 'package:inaivo/widgets/kit.dart';

import 'role_parity_test.dart' show Server, host, size;

const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['inventory:read', 'inventory:approve']);
const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['inventory:read']);
const officeWrite = AuthUser(id: '3', fullName: 'Office', role: 'OFFICE_STAFF', phone: '3', permissions: ['inventory:read', 'inventory:write']);
final inward = {
  'id': 'i1', 'inwardNumber': 'GRN-0001', 'inwardDate': '2026-11-17', 'godown': 'Main godown', 'status': 'PENDING', 'supplier': 'Bisleri', 'supplierInvoiceNumber': 'B-1', 'submittedByName': 'Admin', 'submittedBy': '1',
  'items': [{'productName': 'Bisleri 1L', 'totalPieces': 24, 'piecesPerCase': 12, 'unitCost': '100.00'}],
};
Server server() => Server({'GET /inventory/inwards/i1': inward, 'POST /inventory/inwards/i1/decision': {'ok': true}});

void main() {
  testWidgets('the inward has two separate actions, Approve and Reject, and no combined "Approve or reject" button', (t) async {
    size(t, 420, 2400); final srv = server();
    await t.pumpWidget(host(const InwardDetailScreen(id: 'i1'), admin, srv)); await t.pumpAndSettle();
    expect(find.text('Approve'), findsOneWidget); expect(find.text('Reject'), findsOneWidget); expect(find.textContaining('Approve or reject'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Approve asks first, says what happens, and posts nothing until confirmed', (t) async {
    size(t, 420, 2400); final srv = server();
    await t.pumpWidget(host(const InwardDetailScreen(id: 'i1'), admin, srv)); await t.pumpAndSettle();
    await t.tap(find.text('Approve')); await t.pumpAndSettle();
    expect(find.textContaining('adds 24 pieces (1 products) to the godown stock now'), findsOneWidget);
    expect(srv.posts('/decision'), isEmpty);
    await t.tap(find.text('Cancel')); await t.pumpAndSettle();
    expect(srv.posts('/decision'), isEmpty);                       // cancelling changes nothing
    await t.tap(find.text('Approve')); await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Approve'))); await t.pumpAndSettle();
    final p = srv.posts('/decision').single; expect((p.data as Map)['approve'], true);
  });

  testWidgets('Reject needs a reason, shows its own consequence, and sends approve=false with the reason', (t) async {
    size(t, 420, 2400); final srv = server();
    await t.pumpWidget(host(const InwardDetailScreen(id: 'i1'), admin, srv)); await t.pumpAndSettle();
    await t.tap(find.text('Reject')); await t.pumpAndSettle();
    expect(find.textContaining('Reason for rejecting'), findsWidgets);
    expect(srv.posts('/decision'), isEmpty);
    await t.enterText(find.byType(TextField).last, 'Damaged goods'); await t.pump();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Reject'))); await t.pumpAndSettle();
    final d = srv.posts('/decision').single.data as Map; expect(d['approve'], false); expect(d['note'], 'Damaged goods');
  });

  testWidgets('staff without approval permission see neither action', (t) async {
    size(t, 420, 2400); final srv = server();
    await t.pumpWidget(host(const InwardDetailScreen(id: 'i1'), office, srv)); await t.pumpAndSettle();
    expect(find.text('Approve'), findsNothing); expect(find.text('Reject'), findsNothing);
  });

  testWidgets('a long validation message is shown in full under its field (wraps instead of being cut off)', (t) async {
    size(t, 320, 800);
    const msg = 'Retailer price cannot be higher than the case MRP';
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: TextField(decoration: deco('Retailer price per case', prefix: '₹ ').copyWith(errorText: msg))))));
    await t.pump();
    expect(find.text(msg), findsOneWidget);
    expect(t.takeException(), isNull);                              // no overflow
    final err = t.widget<InputDecorator>(find.byType(InputDecorator)).decoration; expect(err.errorMaxLines, greaterThanOrEqualTo(3));
    expect(t.getSize(find.text(msg)).width, lessThanOrEqualTo(320 - 32));
  });

  testWidgets('Godown Stock explains Physical, Reserved and Available under the heading, with a key, and shows damaged apart', (t) async {
    size(t, 420, 3000);
    final srv = Server({'GET /inventory/stock': {'items': [{'productId': 'p1', 'productName': 'Bisleri 1L', 'productCode': 'B1', 'piecesPerCase': 12, 'totalPieces': 100, 'reservedPieces': 10, 'availablePieces': 90, 'damagedPieces': 4, 'lowStockAt': 12, 'pendingInwardPieces': 0, 'status': 'IN_STOCK', 'location': 'Main godown'}],
      'summary': {'products': 1, 'totalPieces': 100, 'low': 0, 'outOfStock': 0}, 'categories': [], 'total': 1}});
    await t.pumpWidget(host(const GodownStockScreen(), admin, srv)); await t.pumpAndSettle();
    expect(find.textContaining('Physical Stock is the total quantity present, Reserved Stock is held for confirmed customer orders'), findsOneWidget);
    expect(find.byKey(const Key('stock-legend')), findsOneWidget);
    Finder inTile(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.text(text));
    expect(inTile('tile-physical', '8 cases'), findsOneWidget); expect(inTile('tile-physical', '100 pieces'), findsOneWidget);   // 100 pieces at 12 per case
    expect(inTile('tile-reserved', '10 pieces'), findsOneWidget);
    expect(inTile('tile-available', '7 cases'), findsOneWidget); expect(inTile('tile-available', '90 pieces'), findsOneWidget);
    expect(find.textContaining('Damaged (kept apart, not sellable): 4 pieces'), findsOneWidget);
  });

  testWidgets('Add supplier on the inward form saves the name and selects the new supplier; staff without write permission do not see it', (t) async {
    size(t, 420, 3000);
    final srv = Server({'GET /inventory/suppliers': [{'id': 's1', 'name': 'Real Beverages Ltd'}], 'POST /inventory/suppliers': {'id': 's2', 'name': 'Fresh Cola Traders'}});
    await t.pumpWidget(host(const InwardFormScreen(), officeWrite, srv)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('add-supplier'))); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save supplier')).onPressed, isNull);          // a name is needed
    await t.enterText(find.byKey(const Key('supplier-name')), '  Fresh Cola Traders '); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Save supplier')); await t.pumpAndSettle();
    expect((srv.posts('/inventory/suppliers').single.data as Map)['name'], 'Fresh Cola Traders');
    expect(find.text('Fresh Cola Traders added and selected'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); await t.pumpWidget(host(const InwardFormScreen(), office, server())); await t.pumpAndSettle();
    expect(find.byKey(const Key('add-supplier')), findsNothing);
  });
}
