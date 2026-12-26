import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/shell/app_shell.dart';

import 'create_bill_common_test.dart' show BillServer, chooseCustomer, open;
import 'place_order_for_customer_test.dart' show officeWithCreate, product, salesWithCreate, submitIsOff;
import 'role_parity_test.dart' show adminUser, customerUser;

/// The multi-product workflow on Flutter: select SEVERAL products first, then enter cases and loose pieces for all of them together, review the server's amounts, Submit Order.
/// Creating an order never invoices, takes a payment, picks a vehicle, or reserves or deducts stock.

Map<String, dynamic> mango() => {
  'productId': 'p2', 'productCode': 'MNG-2', 'name': 'Mango Juice', 'brand': 'Acme', 'priced': true, 'availability': 'AVAILABLE', 'casePieces': 24, 'caseLabel': 'Case', 'orderablePieces': 900,
  'units': [{'id': 'u2-case', 'unitCode': 'CASE', 'displayName': 'Case', 'pieceQuantity': 24, 'unitPrice': '480.00'}, {'id': 'u2-piece', 'unitCode': 'PIECE', 'displayName': 'Piece', 'pieceQuantity': 1, 'unitPrice': '20.00'}],
};
final adminWithCreate = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [...adminUser.permissions, 'order:create']);
BillServer twoProducts() => BillServer()..routes['/orders/catalogue'] = [product(), mango()];
Finder cartBoxes() => find.descendant(of: find.byKey(const Key('cart-table')), matching: find.byType(TextField));
Future<void> pick(WidgetTester t, String id) async { await t.tap(find.byKey(Key('select-$id'))); await t.pumpAndSettle(); }

void main() {
  for (final user in [adminWithCreate, officeWithCreate, salesWithCreate]) {
    testWidgets('${user.role}: more than the stock is kept as typed, explained, and neither a draft nor an order is sent', (t) async {
      t.view.physicalSize = const Size(1440, 3200); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      final s = twoProducts()..routes['/orders/catalogue'] = [{...product(), 'orderablePieces': 1}, mango()];
      await open(t, user, server: s); await chooseCustomer(t, 'hill', 'Hill Shop');
      await pick(t, '${product()['productId']}');
      await t.enterText(cartBoxes().last, '2'); await t.pumpAndSettle();
      expect(find.textContaining('Not enough stock.'), findsOneWidget);
      expect(find.byKey(const Key('quote-blocked')), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('save-draft'))); await t.tap(find.byKey(const Key('save-draft'))); await t.pumpAndSettle();
      await t.ensureVisible(find.text('Submit Order')); await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(find.byKey(const Key('order-error')), findsOneWidget);
      expect(s.calls.where((c) => c.method != 'GET' && (c.path == '/orders' || c.path.startsWith('/order-drafts'))), isEmpty);
      expect(t.widget<TextField>(cartBoxes().last).controller!.text, '2');
    });
  }

  for (final user in [adminWithCreate, officeWithCreate, salesWithCreate]) {
    testWidgets('${user.role}: two products are selected before any quantity is typed, then both go in ONE order as SUBMITTED', (t) async {
      final s = await open(t, user, server: twoProducts());
      await pick(t, 'p1'); await pick(t, 'p2');                                       // no quantity entered yet
      expect(find.byKey(const Key('cart-table')), findsOneWidget);
      expect(find.byKey(const Key('remove-p1')), findsOneWidget); expect(find.byKey(const Key('remove-p2')), findsOneWidget);
      expect(find.text('2 selected. Choose more, or enter quantities below.'), findsOneWidget);
      expect(submitIsOff(t), isFalse);
      // cart order: p1 cases, p1 loose, p2 cases, p2 loose
      await t.enterText(cartBoxes().at(0), '2'); await t.enterText(cartBoxes().at(1), '3'); await t.enterText(cartBoxes().at(2), '1'); await t.pumpAndSettle();
      await chooseCustomer(t, 'hill', 'Hill Shop');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final post = s.orderPosts.single;
      expect(post.data['customerId'], 'c2');
      expect(post.data['items'], [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2}, {'productId': 'p1', 'packagingOptionId': 'u-piece', 'quantity': 3}, {'productId': 'p2', 'packagingOptionId': 'u2-case', 'quantity': 1}]);
      expect(post.headers['Idempotency-Key'], isNotNull);
      expect(find.text('Status: SUBMITTED'), findsOneWidget);
      expect(s.calls.any((c) => RegExp('invoice|payment|vehicle|reserv|/sales').hasMatch(c.path)), isFalse);
    });
  }

  testWidgets('a selected product can be removed and selected again; a selection without a quantity is refused on screen and nothing is sent', (t) async {
    final s = await open(t, officeWithCreate, server: twoProducts());
    await pick(t, 'p1'); await pick(t, 'p2');
    await t.tap(find.byKey(const Key('remove-p2'))); await t.pumpAndSettle();
    expect(find.byKey(const Key('remove-p2')), findsNothing);
    expect(find.byKey(const Key('select-p2')), findsOneWidget);
    await chooseCustomer(t, 'hill', 'Hill Shop');
    final box = find.descendant(of: find.byKey(const Key('cart-row-p1')), matching: find.byKey(const Key('qty-cases')));
    await t.ensureVisible(box); expect(t.widget<TextField>(box).controller!.text, ''); // a selected product starts empty
    await t.ensureVisible(find.text('Submit Order')); await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
    expect(find.textContaining('Bisleri 1L'), findsWidgets);
    expect(find.byKey(const Key('order-error')), findsOneWidget);
    expect(s.orderPosts, isEmpty);
  });

  testWidgets('no invoice, payment or vehicle control exists anywhere in the ordering workflow (the only draft is an ORDER draft)', (t) async {
    await open(t, officeWithCreate, server: twoProducts());
    await pick(t, 'p1');
    for (final word in ['Payment received', 'Payment method', 'Issue invoice', 'Save as invoice draft', 'Vehicle']) { expect(find.textContaining(word), findsNothing, reason: word); }
    expect(find.text('Submit Order'), findsOneWidget);                                 // the one primary action
  });

  testWidgets('a customer shops in their own Shop: no customer step, no customer id, several products in one order', (t) async {
    final s = await open(t, customerUser, server: twoProducts(), start: '/shop');
    expect(find.byKey(const Key('customer-search')), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('order-steps')), matching: find.text('Customer')), findsNothing);   // the steps are Products, Quantities, Review
    await pick(t, 'p1'); await pick(t, 'p2');
    await t.enterText(cartBoxes().at(0), '1'); await t.enterText(cartBoxes().at(2), '2'); await t.pumpAndSettle();
    await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
    final post = s.orderPosts.single;
    expect(post.data.containsKey('customerId'), isFalse);
    expect((post.data['items'] as List), hasLength(2));
    expect(find.text('Status: SUBMITTED'), findsOneWidget);
    expect(find.text('My Orders'), findsWidgets);
  });

  test('navigation: Create Bill is the first Business Operations entry for staff and salesmen; customers get Shop and My Orders and never Create Bill', () {
    final ops = navGroups.firstWhere((g) => g.title == 'Business Operations').items;
    expect(ops.first.label, 'Create Bill');
    expect(ops[1].label, 'Shop');
    expect(ops.first.visibleTo(customerUser), isFalse);
    expect(ops[1].visibleTo(customerUser), isTrue);
    for (final u in [adminWithCreate, officeWithCreate, salesWithCreate]) { expect(ops.first.visibleTo(u), isTrue, reason: u.role); expect(ops[1].visibleTo(u), isFalse, reason: u.role); }
    expect(ops.firstWhere((i) => i.path == '/orders').labelFor(customerUser), 'My Orders');
  });
}
