import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/product_detail_screen.dart';

const _admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '9100000001', permissions: ['product:write', 'product:approve']);
const _office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '9100000002', permissions: ['product:write']);
const _salesman = AuthUser(id: '3', fullName: 'Sales', role: 'SALESMAN', phone: '9100000003', permissions: []);

Map<String, dynamic> _product({String status = 'APPROVED', String? retailer = '100.00', Map<String, dynamic>? pending, String name = 'Club Soda'}) => {
  'id': 'p1', 'productCode': 'BIS-CS', 'name': name, 'description': null, 'barcode': '8901234567890', 'status': status, 'brandId': 'b1', 'brand': 'Bovonto', 'categoryId': 'c1', 'category': 'Soft Drinks',
  'manufacturer': 'Kali Aerated Water Works Private Limited', 'hsnCode': '22021010', 'taxRate': '18.00', 'piecesPerCase': 24, 'pieceMrp': '10.00', 'caseMrp': '240.00', 'retailerCasePrice': retailer,
  'priceEffectiveFrom': '2026-12-01', 'pendingPrice': pending, 'pendingChangeRequests': 0, 'imageFileId': null,
};

final _history = [
  {'id': 'v3', 'pieceMrp': '11.00', 'caseMrp': '264.00', 'retailerCasePrice': null, 'effectiveFrom': '2026-12-10', 'effectiveTo': null, 'approvalStatus': 'PENDING', 'createdByName': 'Office'},
  {'id': 'v2', 'pieceMrp': '10.00', 'caseMrp': '240.00', 'retailerCasePrice': '100.00', 'effectiveFrom': '2026-12-01', 'effectiveTo': null, 'approvalStatus': 'APPROVED', 'createdByName': 'Office', 'approvedByName': 'Admin'},
  {'id': 'v1', 'pieceMrp': '9.00', 'caseMrp': '216.00', 'retailerCasePrice': '90.00', 'effectiveFrom': '2026-01-01', 'effectiveTo': '2026-11-30', 'approvalStatus': 'REJECTED', 'rejectionReason': 'Too low'},
];

Widget _page(AuthUser user, Map<String, dynamic> p) {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => const Scaffold(body: ProductDetailScreen(id: 'p1'))),
    GoRoute(path: '/products', builder: (_, __) => const Scaffold(body: Text('list'))),
  ]);
  return ProviderScope(
    overrides: [authUserProvider.overrideWithValue(user), productProvider.overrideWith((ref, id) async => p), pricesProvider.overrideWith((ref, id) async => _history)],
    child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)),
  );
}

void _big(WidgetTester t, [double w = 900]) { t.view.physicalSize = Size(w, 3600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); }

void main() {
  testWidgets('the header shows the name, code, status, category and brand', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product())); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('product-header')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('product-header')), matching: find.text('Club Soda')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('product-header')), matching: find.text('BIS-CS')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('chip-category')), matching: find.text('Soft Drinks')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('chip-brand')), matching: find.text('Bovonto')), findsOneWidget);
  });

  testWidgets('an administrator gets every action; Back to Products is always there', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product())); await t.pumpAndSettle();
    final actions = find.byKey(const ValueKey('product-actions'));
    for (final l in ['Back to Products', 'Edit', 'Add image', 'Propose price', 'Deactivate']) {
      expect(find.descendant(of: actions, matching: find.text(l)), findsOneWidget, reason: l);
    }
  });

  testWidgets('office staff keep their actions but cannot deactivate or approve', (t) async {
    _big(t);
    await t.pumpWidget(_page(_office, _product(status: 'PENDING'))); await t.pumpAndSettle();
    final actions = find.byKey(const ValueKey('product-actions'));
    for (final l in ['Back to Products', 'Edit', 'Add image', 'Propose price']) {
      expect(find.descendant(of: actions, matching: find.text(l)), findsOneWidget, reason: l);
    }
    for (final l in ['Deactivate', 'Activate', 'Approve', 'Reject']) {
      expect(find.descendant(of: actions, matching: find.text(l)), findsNothing, reason: l);
    }
  });

  testWidgets('a salesman can only go back: no edit, image, price, approval or deactivate actions, and no price history', (t) async {
    _big(t);
    await t.pumpWidget(_page(_salesman, _product())); await t.pumpAndSettle();
    final actions = find.byKey(const ValueKey('product-actions'));
    expect(find.descendant(of: actions, matching: find.text('Back to Products')), findsOneWidget);
    for (final l in ['Edit', 'Add image', 'Replace image', 'Propose price', 'Deactivate', 'Activate', 'Approve', 'Reject']) {
      expect(find.descendant(of: actions, matching: find.text(l)), findsNothing, reason: l);
    }
    expect(find.byKey(const ValueKey('price-history')), findsNothing);
  });

  testWidgets('the pricing overview shows the four figures in Indian currency, and no price is invented when none is approved', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product(retailer: '1234567.50'))); await t.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'^Pieces per case: 24')), findsOneWidget);
    expect(find.textContaining('₹10.00'), findsWidgets);
    expect(find.textContaining('₹240.00'), findsWidgets);
    expect(find.textContaining('₹12,34,567.50'), findsOneWidget);          // lakh grouping
  });

  testWidgets('with no approved retailer price the page says so instead of showing a made-up figure', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product(retailer: null))); await t.pumpAndSettle();
    expect(find.textContaining('No approved price yet'), findsOneWidget);
  });

  testWidgets('an inactive product shows its warning', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product(status: 'INACTIVE'))); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('inactive-pricing-warning')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('product-actions')), matching: find.text('Activate')), findsOneWidget);
  });

  testWidgets('the information groups carry the classification, HSN and tax', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product())); await t.pumpAndSettle();
    for (final l in ['Identification', 'Classification, brand and manufacturer', 'HSN and tax']) { expect(find.text(l), findsOneWidget, reason: l); }
    expect(find.text('22021010'), findsOneWidget);
    expect(find.text('18.00%'), findsOneWidget);
    expect(find.text('Kali Aerated Water Works Private Limited'), findsOneWidget);
  });

  testWidgets('the price history is a list of version cards: approved, pending and rejected are told apart, and nothing is invented', (t) async {
    _big(t);
    await t.pumpWidget(_page(_admin, _product())); await t.pumpAndSettle();
    final h = find.byKey(const ValueKey('price-history'));
    expect(h, findsOneWidget);
    expect(find.descendant(of: h, matching: find.text('In force')), findsOneWidget);   // only the approved, open-ended version
    expect(find.descendant(of: h, matching: find.textContaining('Approved by Admin')), findsOneWidget);
    expect(find.descendant(of: h, matching: find.textContaining('Rejected: Too low')), findsOneWidget);
    expect(find.descendant(of: h, matching: find.textContaining('Proposed by Office')), findsNWidgets(2));
  });

  testWidgets('a very long name and a narrow phone width do not overflow', (t) async {
    _big(t, 320);
    await t.pumpWidget(_page(_admin, _product(name: 'Bovonto Special Edition Sparkling Orange Flavoured Carbonated Soft Drink With Real Fruit Pulp 250 ml Returnable Glass Bottle Crate Of Twenty Four'))); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
