import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/orders/cart_store.dart';

import 'create_bill_common_test.dart' show BillServer, add, chooseCustomer, quote;
import 'customers_module_test.dart' show detail, fin, invoicesPage;
import 'order_workspace_test.dart' show adminWithCreate;
import 'place_order_for_customer_test.dart' show officeWithCreate, routedHost, salesWithCreate, submitIsOff;
import 'role_parity_test.dart' show adminUser, customerUser, size;

/// Customer profile → Create Bill preselection, and the Flutter cart: a sticky summary on phones, the customer's cart kept between visits, and each row's server-calculated total.

class MemoryCart implements CartStore {
  final saved = <String, List<Map<String, dynamic>>>{};
  @override Future<List<Map<String, dynamic>>> read(String userId) async => saved[userId] ?? const [];
  @override Future<void> write(String userId, List<Map<String, dynamic>> rows) async { if (rows.isEmpty) { saved.remove(userId); } else { saved[userId] = rows; } }
}

BillServer withProfile() {
  final s = BillServer();
  s.routes['/customers/c2'] = {...detail, 'id': 'c2', 'customerCode': 'CUS-0002', 'shopName': 'Hill Shop', 'ownerName': 'Mani'};
  s.routes['/customers/c2/financial-summary'] = fin;
  s.routes['/customers/c2/invoices'] = invoicesPage;
  s.routes['/customers/c2/orders'] = {'items': [], 'total': 0};
  return s;
}
Future<void> open(WidgetTester t, AuthUser u, BillServer s, String start, {CartStore? cart, double w = 900}) async {
  size(t, w, 3000);
  await t.pumpWidget(routedHost(u, s, start: start, cart: cart));
  await t.pumpAndSettle();
}
Finder pickedCustomer(String shop) => find.textContaining(shop);

void main() {
  group('customer profile → Create Bill', () {
    for (final user in [officeWithCreate, adminWithCreate]) {
      testWidgets('${user.role}: the profile offers Create Bill and it opens with that customer already chosen', (t) async {
        final s = withProfile();
        await open(t, user, s, '/customers/c2', w: 1280);
        expect(find.byKey(const Key('profile-create-bill')), findsOneWidget);
        await t.tap(find.byKey(const Key('profile-create-bill'))); await t.pumpAndSettle();
        expect(s.searches.single.queryParameters['search'], 'CUS-0002');
        expect(find.byKey(const Key('customer-search')), findsNothing);          // already chosen: the search box is replaced by the chosen customer
        expect(pickedCustomer('Hill Shop'), findsWidgets);
        expect(find.text('Change'), findsOneWidget);
        expect(s.orderPosts, isEmpty);                                           // choosing a customer sends nothing
      });
    }

    testWidgets('a person without order:create is not offered Create Bill on the profile', (t) async {
      final noCreate = AuthUser(id: adminUser.id, fullName: adminUser.fullName, role: adminUser.role, phone: adminUser.phone, permissions: [for (final p in adminUser.permissions) if (p != 'order:create') p]);
      await open(t, noCreate, withProfile(), '/customers/c2', w: 1280);
      expect(find.byKey(const Key('profile-create-bill')), findsNothing);
    });

    testWidgets('an inactive customer is not offered Create Bill', (t) async {
      final s = withProfile(); s.routes['/customers/c2'] = {...(s.routes['/customers/c2'] as Map<String, dynamic>), 'status': 'INACTIVE'};
      await open(t, officeWithCreate, s, '/customers/c2', w: 1280);
      expect(find.byKey(const Key('profile-create-bill')), findsNothing);
    });

    testWidgets('a salesman whose picker does not offer the customer (not on his routes) gets a message and no preselection', (t) async {
      final s = withProfile();
      s.customersOverride = const [];                                                    // what the server's picker returns for an off-route shop
      await open(t, salesWithCreate, s, '/create-bill?customer=c2&q=CUS-0002');
      expect(find.byKey(const Key('preselect-notice')), findsOneWidget);
      expect(find.text('Change'), findsNothing);
      expect(find.byKey(const Key('customer-search')), findsOneWidget);          // he can still search for someone else
    });

    testWidgets('a preselected customer is only a starting point: the order still goes out with that customerId, and an address with no customer preselects nobody', (t) async {
      final s = withProfile();
      await open(t, officeWithCreate, s, '/create-bill?customer=c2&q=CUS-0002');
      await add(t, cases: '1');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(s.orderPosts.single.data['customerId'], 'c2');
      final s2 = withProfile();
      await open(t, officeWithCreate, s2, '/create-bill');
      expect(s2.searches, isEmpty);
      expect(find.text('Change'), findsNothing);
    });
  });

  group('Flutter cart', () {
    testWidgets('phone width: a sticky cart bar shows the count and the server amount, and is absent on a wide screen and when nothing is selected', (t) async {
      final s = BillServer()..quoteBody = quote(subtotal: '480.00', finalAmount: '480.00');
      await open(t, customerUser, s, '/shop', w: 390);
      expect(find.byKey(const Key('sticky-cart')), findsNothing);
      await add(t, cases: '2');
      expect(find.byKey(const Key('sticky-cart')), findsOneWidget);
      expect(find.text('1 product in cart'), findsOneWidget);
      expect(find.textContaining('Amount'), findsOneWidget);
      expect(find.textContaining('480'), findsWidgets);
      await t.tap(find.byKey(const Key('sticky-review'))); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(s.orderPosts, isEmpty);                                             // the bar only scrolls to the review: it never submits
      await open(t, customerUser, BillServer(), '/shop', w: 1100);
      await add(t, cases: '2');
      expect(find.byKey(const Key('sticky-cart')), findsNothing);
    });

    testWidgets("each cart row shows the server's total for that product, taken from the quote and never computed on the device", (t) async {
      final s = BillServer()..quoteBody = {...quote(), 'lines': [
        {'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2, 'pieces': 24, 'unitPrice': '240.00', 'lineTotal': '480.00', 'name': 'Club Soda', 'code': 'SODA-1'},
        {'productId': 'p1', 'packagingOptionId': 'u-piece', 'quantity': 3, 'pieces': 3, 'unitPrice': '20.00', 'lineTotal': '60.00', 'name': 'Club Soda', 'code': 'SODA-1'}]};
      await open(t, customerUser, s, '/shop');
      await open(t, customerUser, BillServer(), '/shop');                        // (a fresh page: nothing selected, so nothing priced)
      expect(find.byKey(const Key('row-total-p1')), findsNothing);
      await open(t, customerUser, s, '/shop');
      await add(t, cases: '2', loose: '3');
      expect(t.widget<Text>(find.byKey(const Key('row-total-p1'))).data, contains('540'));   // 480 + 60 from the server's two lines
    });

    testWidgets('a salesman, who is not sent money, sees no row total', (t) async {
      final s = BillServer()..quoteBody = quote(money: false);
      await open(t, salesWithCreate, s, '/create-bill');
      await chooseCustomer(t, 'hill', 'Hill Shop');
      await add(t, cases: '1');
      expect(find.byKey(const Key('row-total-p1')), findsNothing);
    });

    testWidgets("the customer's unsent cart is kept: leave the Shop, come back and the products and quantities are there; submitting empties it", (t) async {
      final cart = MemoryCart(), s = BillServer();
      await open(t, customerUser, s, '/shop', cart: cart);
      await add(t, cases: '2', loose: '3');
      expect(cart.saved[customerUser.id]!.single['cases'], '2');
      await t.pumpWidget(const SizedBox()); await t.pumpAndSettle();           // the screen goes away (the app is closed, or the person navigates elsewhere)
      final s2 = BillServer();
      await open(t, customerUser, s2, '/shop', cart: cart);
      expect(find.byKey(const Key('cart-table')), findsOneWidget);
      final boxes = t.widgetList<TextField>(find.descendant(of: find.byKey(const Key('cart-table')), matching: find.byType(TextField))).toList();
      expect([boxes.first.controller!.text, boxes.last.controller!.text], ['2', '3']);
      expect(submitIsOff(t), isFalse);
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(s2.orderPosts.length, 1);
      expect(cart.saved, isEmpty);                                               // an order that was sent is not kept as a cart
    });

    testWidgets("one person's saved cart is not shown to another", (t) async {
      final cart = MemoryCart()..saved['someone-else'] = [{'product': {'productId': 'p1', 'name': 'Club Soda', 'units': []}, 'cases': '9', 'loose': ''}];
      await open(t, customerUser, BillServer(), '/shop', cart: cart);
      expect(find.byKey(const Key('cart-table')), findsNothing);
    });

    testWidgets('staff Create Bill does not keep a cart: it is for one customer at a time', (t) async {
      final cart = MemoryCart();
      await open(t, officeWithCreate, BillServer(), '/create-bill', cart: cart);
      await add(t, cases: '1');
      expect(cart.saved, isEmpty);
    });
  });
}
