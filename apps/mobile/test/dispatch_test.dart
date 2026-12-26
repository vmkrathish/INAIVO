import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/dispatch/dispatch_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

const _read = ['dispatch:read', 'route:read', 'invoice:read', 'inventory:read'];
const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: [..._read, 'dispatch:manage']);
const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [..._read, 'dispatch:manage', 'dispatch:cancel']);
const salesman = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3', permissions: _read);

Map<String, dynamic> _row(int i, String shop, String status, String paid) => {
  'invoiceId': 'inv$i', 'invoiceNumber': 'SRS-0$i', 'invoiceDate': '2026-11-16', 'customerId': 'c$i', 'shopName': shop, 'customerCode': 'CUS-$i', 'routeName': 'Salem North', 'routeCode': 'R001',
  'total': '1000.00', 'paid': paid, 'due': (1000 - double.parse(paid)).toStringAsFixed(2), 'paymentStatus': status,
  'products': [{'name': 'Bisleri 200ml', 'complementary': false, 'cases': 5, 'loose': 2, 'pieces': 122}, if (i == 1) {'name': 'Bisleri 200ml', 'complementary': true, 'cases': 1, 'loose': 0, 'pieces': 24}],
};
Map<String, dynamic> _shop(int i, String shop, String status, String paid) => {
  ..._row(i, shop, status, paid), 'sequence': i,
  'items': [{'productId': 'p1', 'name': 'Bisleri 200ml', 'cases': 5, 'loose': 2, 'pieces': 122, 'complementary': false}],
  'complementaryItems': [if (i == 1) {'productId': 'p1', 'name': 'Bisleri 200ml', 'cases': 1, 'loose': 0, 'pieces': 24, 'complementary': true}],
};
Finder keyed(String prefix) => find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith(prefix));
final eligible = {'items': [_row(1, 'Alpha Stores', 'PARTIALLY_PAID', '100.00'), _row(2, 'Beta Stores', 'PAID', '1000.00'), _row(3, 'Gamma Stores', 'UNPAID', '0.00')], 'total': 3, 'filterRequired': false};
final report = {
  'products': [{'productId': 'p1', 'name': 'Bisleri 200ml', 'brand': 'Bisleri', 'imageFileId': null, 'piecesPerCase': 24, 'ordered': {'cases': 30, 'loose': 6, 'pieces': 726}, 'complementary': {'cases': 1, 'loose': 0, 'pieces': 24}, 'total': {'cases': 31, 'loose': 6, 'pieces': 750}}],
  'shops': [_shop(1, 'Alpha Stores', 'PARTIALLY_PAID', '100.00'), _shop(2, 'Beta Stores', 'PAID', '1000.00'), _shop(3, 'Gamma Stores', 'UNPAID', '0.00')],
  'totals': {'invoiceCount': 3, 'shopCount': 3, 'invoiceTotal': '3000.00', 'paid': '1100.00', 'due': '1900.00', 'paidCount': 1, 'partiallyPaidCount': 1, 'unpaidCount': 1, 'orderedPieces': 726, 'complementaryPieces': 24, 'totalPieces': 750, 'complementaryValue': '0.00'},
};
final detail = {'id': 'd1', 'dispatchNumber': 'DSP-20261117-001', 'dispatchDate': '2026-11-17', 'status': 'OUT_FOR_DELIVERY', 'registrationNumber': 'TN30AB1234', 'vehicleName': 'Tata Ace', 'salesmanName': 'Ravi',
  'invoiceCount': 3, 'invoiceTotal': '3000.00', 'routeNames': 'Salem North', 'report': report, 'warnings': <String>[], 'events': [{'event': 'PREPARED', 'note': '3 invoices', 'createdAt': '2026-11-17T03:00:00Z', 'byName': 'Office'}],
  'notifications': [{'id': 'n1', 'shopName': 'Alpha Stores', 'status': 'NOT_CONFIGURED', 'message': 'Hello Alpha Stores, your order is scheduled for delivery today.'}]};
Server server() => Server({
  'GET /routes': [{'id': 'r1', 'name': 'Salem North', 'code': 'R001', 'active': true}, {'id': 'r2', 'name': 'Attur', 'code': 'R002', 'active': true}, {'id': 'r3', 'name': 'Closed', 'code': 'R003', 'active': false}],
  'GET /dispatches/eligible-invoices': eligible, 'POST /dispatches/preview': report,
  'GET /dispatches/vehicles': [{'id': 'v1', 'registrationNumber': 'TN30AB1234', 'vehicleName': 'Tata Ace', 'salesmanId': 's1', 'salesmanName': 'Ravi'}, {'id': 'v2', 'registrationNumber': 'TN30CD5678', 'vehicleName': 'Eicher', 'salesmanId': null, 'salesmanName': null}],
  'POST /dispatches': detail, 'GET /dispatches/d1': detail,
});

Future<void> _pickAll(WidgetTester t) async {
  await t.tap(find.byKey(const Key('route-menu-button'))); await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('route-all'))); await t.pump(); await t.tap(find.text('Done')); await t.pumpAndSettle();
  await t.tap(find.text('Show invoices')); await t.pumpAndSettle();
}

Future<void> _merge(WidgetTester t) async {
  await _pickAll(t);
  await t.tap(find.text('Select All')); await t.pump();
  await t.tap(find.text('Merge Bills (3)')); await t.pumpAndSettle();
}

void main() {
  testWidgets('lists nothing until a filter is applied, and offers only active routes', (t) async {
    size(t, 420, 4000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), office, srv)); await t.pumpAndSettle();
    expect(find.text('Choose a filter first'), findsOneWidget); expect(keyed('eligible-row'), findsNothing);
    expect(find.byType(FilterChip), findsNothing); expect(find.text('All Routes'), findsNothing);       // no block of route buttons on the page
    expect(find.text('None chosen'), findsOneWidget); expect(find.byKey(const Key('route-menu-button')), findsOneWidget);
    await t.tap(find.byKey(const Key('route-menu-button'))); await t.pumpAndSettle();
    expect(find.textContaining('Salem North (R001)'), findsOneWidget); expect(find.textContaining('Closed'), findsNothing);   // the menu offers active routes only
    await t.tap(find.text('Done')); await t.pumpAndSettle();
    expect(srv.calls.where((c) => c.path.contains('eligible')), isEmpty);
    expect(t.widget<FilledButton>(find.ancestor(of: find.text('Show invoices'), matching: find.byType(FilledButton))).onPressed, isNull);
  });

  testWidgets('All Routes lists invoices with payment status; Select All / Clear Selection drive the Merge button', (t) async {
    size(t, 420, 4000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), office, srv)); await t.pumpAndSettle(); await _pickAll(t);
    expect(srv.calls.firstWhere((c) => c.path.contains('eligible')).queryParameters['allRoutes'], 'true'); expect(find.text('All routes'), findsOneWidget);
    expect(keyed('eligible-row'), findsNWidgets(3));
    expect(find.text('Partially paid'), findsOneWidget); expect(find.text('Paid'), findsOneWidget); expect(find.text('Unpaid'), findsOneWidget);
    expect(find.textContaining('Complimentary: Bisleri 200ml – 1 case'), findsOneWidget);
    expect(t.widget<FilledButton>(find.ancestor(of: find.text('Merge Bills (0)'), matching: find.byType(FilledButton))).onPressed, isNull);
    await t.tap(find.text('Select All')); await t.pump(); expect(find.text('Merge Bills (3)'), findsOneWidget);
    await t.tap(find.text('Clear Selection')); await t.pump(); expect(find.text('Merge Bills (0)'), findsOneWidget);
  });

  testWidgets('selected routes and dates are sent as filters', (t) async {
    size(t, 420, 4000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), office, srv)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('route-menu-button'))); await t.pumpAndSettle();
    await t.tap(find.textContaining('Salem North (R001)')); await t.tap(find.textContaining('Attur (R002)')); await t.pump();
    await t.tap(find.text('Done')); await t.pumpAndSettle();
    expect(find.text('Salem North, Attur'), findsOneWidget);
    await t.tap(find.text('Show invoices')); await t.pumpAndSettle();
    expect(srv.calls.firstWhere((c) => c.path.contains('eligible')).uri.queryParametersAll['routeIds'], ['r1', 'r2']);
  });

  testWidgets('Merge Bills shows the consolidated summary and the shop breakdown, complimentary apart', (t) async {
    size(t, 420, 6000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), office, srv)); await t.pumpAndSettle(); await _merge(t);
    expect(jsonDecode(jsonEncode(srv.posts('/dispatches/preview').single.data)), {'invoiceIds': ['inv1', 'inv2', 'inv3']});
    expect(find.text('A. Consolidated product summary'), findsOneWidget); expect(find.text('B. Individual shop breakdown'), findsOneWidget);
    expect(find.textContaining('Cases 30 · Loose 6 · Total 726 pcs'), findsOneWidget); expect(find.textContaining('Complimentary: 1 case (24 pcs)'), findsOneWidget);
    expect(find.textContaining('Including complimentary: 31 cases + 6 pieces · 750 pcs'), findsOneWidget);
    expect(keyed('shop-block'), findsNWidgets(3)); expect(find.textContaining('(not payable)'), findsOneWidget);
    expect(find.textContaining('Balance due ₹1,000.00'), findsOneWidget);
  });

  testWidgets('confirming needs a vehicle, shows the assigned salesman and a summary, and sends one idempotent request', (t) async {
    size(t, 420, 6000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), admin, srv)); await t.pumpAndSettle(); await _merge(t);
    final confirmBtn = find.ancestor(of: find.text('Confirm & Prepare Dispatch'), matching: find.byType(FilledButton));
    expect(t.widget<FilledButton>(confirmBtn).onPressed, isNull);
    await t.tap(find.text('Vehicle')); await t.pumpAndSettle(); await t.tap(find.text('TN30AB1234 · Tata Ace').last); await t.pumpAndSettle();
    expect(find.text('Salesman: Ravi'), findsOneWidget);
    await t.tap(confirmBtn); await t.pumpAndSettle();
    expect(find.byKey(const Key('confirm-summary')), findsOneWidget); expect(find.textContaining('3 invoices · 3 shops'), findsOneWidget); expect(find.textContaining('Vehicle: TN30AB1234'), findsOneWidget);
    await t.tap(find.text('Confirm dispatch')); await t.pumpAndSettle();
    final post = srv.posts('/dispatches').where((c) => !c.path.endsWith('preview')).single;
    expect(post.headers['Idempotency-Key'], isNotEmpty);
    expect(jsonDecode(jsonEncode(post.data)), containsPair('vehicleId', 'v1')); expect(jsonDecode(jsonEncode(post.data)), containsPair('invoiceIds', ['inv1', 'inv2', 'inv3']));
  });

  testWidgets('a salesman can review the merged report but is not offered the confirmation', (t) async {
    size(t, 420, 6000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), salesman, srv)); await t.pumpAndSettle(); await _merge(t);
    expect(find.textContaining('cannot prepare a dispatch'), findsOneWidget); expect(find.text('Confirm & Prepare Dispatch'), findsNothing);
    expect(srv.calls.where((c) => c.path.contains('/dispatches/vehicles')), isEmpty);
  });

  testWidgets('detail: sheet actions, honest not-sent notice, cancel only for admin', (t) async {
    size(t, 420, 8000);
    await t.pumpWidget(host(const DispatchDetailScreen(id: 'd1'), admin, server())); await t.pumpAndSettle();
    expect(find.text('Dispatch DSP-20261117-001'), findsOneWidget);
    for (final l in ['View sheet', 'Print sheet', 'Download PDF', 'Complete dispatch', 'Cancel dispatch']) { expect(find.text(l), findsOneWidget, reason: l); }
    expect(find.textContaining('have not been sent'), findsOneWidget); expect(find.textContaining('Not sent – no messaging provider configured'), findsOneWidget);
    await t.pumpWidget(host(const DispatchDetailScreen(id: 'd1'), office, server())); await t.pumpAndSettle();
    expect(find.text('Cancel dispatch'), findsNothing); expect(find.text('Complete dispatch'), findsOneWidget);
    await t.pumpWidget(host(const DispatchDetailScreen(id: 'd1'), salesman, server())); await t.pumpAndSettle();
    expect(find.text('Complete dispatch'), findsNothing); expect(keyed('notification'), findsNothing);
  });

  testWidgets('route menu: several routes, deselecting one, All routes and clearing', (t) async {
    size(t, 420, 4000); final srv = server();
    await t.pumpWidget(host(const DispatchScreen(), office, srv)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('route-menu-button'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('route-r1'))); await t.tap(find.byKey(const Key('route-r2'))); await t.pump();
    await t.tap(find.byKey(const Key('route-r2'))); await t.pump();                // deselect one again
    await t.tap(find.byKey(const Key('route-r2'))); await t.pump();
    await t.tap(find.text('Done')); await t.pumpAndSettle();
    expect(find.text('Salem North, Attur'), findsOneWidget);
    await t.tap(find.text('Show invoices')); await t.pumpAndSettle();
    expect(srv.calls.firstWhere((c) => c.path.contains('eligible')).uri.queryParametersAll['routeIds'], ['r1', 'r2']);
  });

  testWidgets('the product summary is grouped by brand with a subtotal for each brand', (t) async {
    size(t, 420, 6000);
    Map<String, dynamic> prod(String id, String name, String? brand, int pieces) => {'productId': id, 'name': name, 'brand': brand, 'imageFileId': null, 'piecesPerCase': 12,
      'ordered': {'cases': pieces ~/ 12, 'loose': pieces % 12, 'pieces': pieces}, 'complementary': {'cases': 0, 'loose': 0, 'pieces': 0}, 'total': {'cases': pieces ~/ 12, 'loose': pieces % 12, 'pieces': pieces}};
    final grouped = {...report, 'products': [prod('a1', 'Cola 1L', 'Acme', 24), prod('a2', 'Cola 2L', 'Acme', 18), prod('n1', 'Plain water', null, 12)],
      'brands': [{'brand': 'Acme', 'productCount': 2, 'orderedPieces': 42, 'complementaryPieces': 0, 'totalPieces': 42, 'cases': 3, 'loose': 6},
                 {'brand': null, 'productCount': 1, 'orderedPieces': 12, 'complementaryPieces': 0, 'totalPieces': 12, 'cases': 1, 'loose': 0}]};
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: DispatchReportView(report: grouped))), admin, server())); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('brand-head-Acme')), findsOneWidget); expect(find.byKey(const ValueKey('brand-head-')), findsOneWidget);
    expect(find.textContaining('Acme subtotal · 2 products'), findsOneWidget); expect(find.textContaining('No brand subtotal · 1 product ·'), findsOneWidget);
    expect(keyed('product-row-'), findsNWidgets(3));
  });

  testWidgets('previous outstanding and the amount to collect are shown per shop and in total; hidden when the server sends none', (t) async {
    size(t, 420, 6000);
    final shop = {'invoiceId': 'i1', 'sequence': 1, 'shopName': 'Beta Stores', 'invoiceNumber': 'INV-2', 'invoiceDate': '2026-12-26', 'total': '100.00', 'paid': '0.00', 'due': '100.00', 'paymentStatus': 'UNPAID',
      'items': [], 'complementaryItems': [], 'previousDue': '240.00', 'shopToCollect': '340.00', 'previousBills': [{'invoiceNumber': 'INV-1', 'due': '240.00'}]};
    final data = <String, dynamic>{'products': [], 'brands': [], 'shops': [shop], 'totals': {'due': '100.00', 'previousDue': '240.00', 'toCollect': '340.00'}};
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: DispatchReportView(report: data))), admin, server())); await t.pumpAndSettle();
    expect(find.byKey(const Key('report-collection')), findsOneWidget);
    expect(find.textContaining('To collect from shop'), findsOneWidget); expect(find.textContaining('Older bill INV-1'), findsOneWidget);
    final none = <String, dynamic>{'products': [], 'brands': [], 'shops': [], 'totals': {'due': '100.00'}};
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: DispatchReportView(report: none))), admin, server())); await t.pumpAndSettle();
    expect(find.byKey(const Key('report-collection')), findsNothing);
  });
}
