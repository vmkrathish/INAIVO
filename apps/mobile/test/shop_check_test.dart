import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/widgets/shop_check.dart';

import 'role_parity_test.dart' show Server, host, officeUser, size;

/// Suggestions appear from the first letter or digit typed. MOCKED API, fictional shops.
Server _server() => Server({
  '/customers': {'items': [{'shopName': 'Indian Bakes', 'phone': '9876511111', 'city': 'Attur'}, {'shopName': 'Corner Store', 'phone': '9000022222', 'city': 'Salem'}], 'total': 2},
  '/customers/name-check': {'nameTaken': false, 'phoneTaken': false, 'matches': <dynamic>[]},
});

Future<void> _wait(WidgetTester t) async { for (var i = 0; i < 4; i++) { await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle(); } }

void main() {
  testWidgets('one digit of a phone number lists the shops whose number starts with it', (t) async {
    size(t, 420, 900); final s = _server();
    await t.pumpWidget(host(const Scaffold(body: ShopCheckHint(phone: '98')), officeUser, s)); await _wait(t);
    expect(find.text('1 shop number starts with 98.'), findsOneWidget); expect(find.text('Indian Bakes'), findsOneWidget); expect(find.text('Corner Store'), findsNothing);
    expect(s.calls.where((c) => c.path == '/customers/name-check'), isEmpty, reason: 'the exact check needs all 10 digits');
  });
  testWidgets('one letter of a shop name says whether it is used and lists similar shops', (t) async {
    size(t, 420, 900);
    await t.pumpWidget(host(const Scaffold(body: ShopCheckHint(shopName: 'I')), officeUser, _server())); await _wait(t);
    expect(find.text('Name is not used. You can create.'), findsOneWidget); expect(find.text('Indian Bakes'), findsOneWidget);
  });
}
