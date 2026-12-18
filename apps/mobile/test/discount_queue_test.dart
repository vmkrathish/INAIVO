import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/orders/discount_requests_screen.dart';
import 'package:inaivo/widgets/kit.dart' show ErrorPanel;

import 'role_parity_test.dart' show Server, host, officeUser, salesUser, size;

// Phase D: the administrator's discount-request queue on mobile. The screen shows what the server returns and posts the decision; it never calculates an amount.
final adminD = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [...officeUser.permissions, 'discount:approve']);

Map<String, dynamic> req(int n, {String status = 'PENDING', Map<String, dynamic> over = const {}}) => {
  'id': 'r$n', 'orderId': 'o$n', 'orderNumber': 'ORD-$n', 'requestedByName': 'Office One', 'discountType': 'PERCENT', 'discountValue': '10.00', 'requestedAmount': '24.00', 'reason': 'bulk buyer',
  'status': status, 'decisionNote': null, 'decidedAt': null, 'appliedAmount': null, 'createdAt': '2026-12-16T05:00:00Z', ...over};

class QueueServer extends Server {
  final Map<String, List<Map<String, dynamic>>> byStatus; bool fail; Map<String, dynamic> decideReply;
  QueueServer(this.byStatus, {bool flow = true, this.fail = false, this.decideReply = const {'result': 'APPROVED'}}) : super({'/orders/flow': {'enabled': flow}});
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody j(Object d, [int c = 200]) => ResponseBody.fromString(jsonEncode(d), c, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.method == 'GET' && o.path == '/orders/discount-requests') {
      calls.add(o);
      return fail ? j({'detail': 'The server could not list requests.'}, 500) : j(byStatus['${o.queryParameters['status']}'] ?? []);
    }
    if (o.method == 'POST' && o.path.endsWith('/decide')) { calls.add(o); return j(decideReply); }
    return super.fetch(o, body, cancel);
  }
}

void main() {
  testWidgets('lists the waiting requests with who asked, why and the server amount', (t) async {
    size(t, 900, 2400);
    final server = QueueServer({'PENDING': [req(1), req(2, over: {'discountType': 'FIXED', 'discountValue': '30.00', 'requestedAmount': '30.00', 'reason': null})]});
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, server));
    await t.pumpAndSettle();
    expect(find.text('ORD-1'), findsOneWidget);
    expect(find.text('ORD-2'), findsOneWidget);
    expect(find.textContaining('10% · ₹24.00 off the bill · asked by Office One'), findsOneWidget);
    expect(find.text('“bulk buyer”'), findsOneWidget);
    expect(find.text('2 waiting for your decision.'), findsOneWidget);
    expect(server.calls.where((c) => c.path == '/orders/discount-requests').single.queryParameters['status'], 'PENDING');
  });

  testWidgets('approving posts only the decision for that request', (t) async {
    size(t, 900, 2400);
    final server = QueueServer({'PENDING': [req(1)]});
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, server));
    await t.pumpAndSettle();
    await t.tap(find.text('Approve discount'));
    await t.pumpAndSettle();
    final call = server.posts('/orders/discount-requests/r1/decide').single;
    expect(call.data, {'approve': true});
  });

  testWidgets('rejecting needs a reason first, then sends it', (t) async {
    size(t, 900, 2400);
    final server = QueueServer({'PENDING': [req(1)]}, decideReply: {'result': 'REJECTED'});
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, server));
    await t.pumpAndSettle();
    expect(t.widget<ButtonStyleButton>(find.ancestor(of: find.text('Reject discount'), matching: find.bySubtype<ButtonStyleButton>()).first).onPressed, isNull);
    await t.enterText(find.byType(TextField).first, 'margin too thin');
    await t.pump();
    await t.tap(find.text('Reject discount'));
    await t.pumpAndSettle();
    expect(server.posts('/orders/discount-requests/r1/decide').single.data, {'approve': false, 'note': 'margin too thin'});
  });

  testWidgets('a stale request is explained, not treated as an approval', (t) async {
    size(t, 900, 2400);
    final server = QueueServer({'PENDING': [req(1)]}, decideReply: {'result': 'STALE'});
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, server));
    await t.pumpAndSettle();
    await t.tap(find.text('Approve discount'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('order changed after this request'), findsOneWidget);
    expect(find.text('Discount approved.'), findsNothing);
    await t.pumpAndSettle(const Duration(seconds: 6));
  });

  testWidgets('decided tabs are read-only and show the note', (t) async {
    size(t, 900, 2400);
    final server = QueueServer({'PENDING': [req(1)], 'REJECTED': [req(3, status: 'REJECTED', over: {'decisionNote': 'margin too thin', 'decidedAt': '2026-12-16T07:00:00Z'})]});
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, server));
    await t.pumpAndSettle();
    await t.tap(find.text('Rejected'));
    await t.pumpAndSettle();
    expect(find.text('ORD-3'), findsOneWidget);
    expect(find.textContaining('Note: margin too thin'), findsOneWidget);
    expect(find.text('Approve discount'), findsNothing);
    expect(find.text('Reject discount'), findsNothing);
  });

  testWidgets('empty, error and switched-off states', (t) async {
    size(t, 900, 2400);
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, QueueServer({})));
    await t.pumpAndSettle();
    expect(find.text('Nothing is waiting'), findsOneWidget);
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, QueueServer({}, fail: true)));
    await t.pumpAndSettle();
    expect(find.byType(ErrorPanel), findsOneWidget);
  });

  testWidgets('while the feature is switched off nothing is asked of the server', (t) async {
    size(t, 900, 2400);
    final off = QueueServer({}, flow: false);
    await t.pumpWidget(host(const DiscountRequestsScreen(), adminD, off));
    await t.pumpAndSettle();
    expect(find.text('Not switched on yet'), findsOneWidget);
    expect(off.calls.where((c) => c.path == '/orders/discount-requests'), isEmpty);
  });

  for (final (name, user) in [('office staff', officeUser), ('a salesman', salesUser)]) {
    testWidgets('$name cannot open the queue and the API is never called', (t) async {
      size(t, 900, 2400);
      final server = QueueServer({'PENDING': [req(1)]});
      await t.pumpWidget(host(const DiscountRequestsScreen(), user, server));
      await t.pumpAndSettle();
      expect(find.text('Not allowed'), findsOneWidget);
      expect(find.text('Approve discount'), findsNothing);
      expect(server.calls.where((c) => c.path == '/orders/discount-requests'), isEmpty);
    });
  }

  testWidgets('the sidebar lists Discount Requests for the administrator only', (t) async {
    size(t, 1200, 2400);
    await t.pumpWidget(host(const SizedBox.shrink(), adminD, QueueServer({})));
    await t.pumpAndSettle();
    expect(find.text('Discount Requests'), findsWidgets);
    await t.pumpWidget(host(const SizedBox.shrink(), officeUser, QueueServer({})));
    await t.pumpAndSettle();
    expect(find.text('Discount Requests'), findsNothing);
  });
}
