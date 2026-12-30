import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/push.dart';
import 'package:inaivo/features/queries/queries_screen.dart';

import 'role_parity_test.dart';

const shop = AuthUser(id: '4', fullName: 'Shop', role: 'CUSTOMER', phone: '4', permissions: ['catalogue:read', 'query:read', 'query:raise']);
const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['query:read', 'query:manage']);

Map<String, dynamic> row({String state = 'NEW'}) => {'id': 'q1', 'number': 'CMP-20261230-00001', 'subject': 'Damaged product', 'description': 'Two bottles leaking', 'shopName': 'Corner Store',
  'productName': 'Cola 1L', 'state': state, 'lastAt': '2026-12-30T05:00:00Z', 'photoCount': 1};
Map<String, dynamic> thread({String state = 'NEW'}) => {...row(state: state), 'messages': [
  {'id': 'm1', 'message': 'Two bottles leaking', 'photoIds': <String>[], 'fromOffice': false, 'createdAt': '2026-12-30T05:00:00Z'},
  {'id': 'm2', 'message': 'We will replace them', 'photoIds': <String>[], 'fromOffice': true, 'createdAt': '2026-12-30T05:10:00Z'}]};

void main() {
  testWidgets('a shop sees Help Desk, can start a query, and sends what was typed', (t) async {
    size(t, 390, 1800);
    final server = Server({'/queries': {'waiting': 1, 'items': [row()]}, 'POST /queries': {'id': 'q1'}, '/queries/q1': thread(), '/products': <Object>[]});
    await t.pumpWidget(host(const NewQueryScreen(), shop, server));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('query-send')));
    await t.pumpAndSettle();
    expect(server.posts('/queries'), isEmpty, reason: 'nothing is sent without words');
    await t.pump(const Duration(seconds: 6));
    await t.enterText(find.byKey(const Key('query-text')), 'Two bottles leaking');
    await t.ensureVisible(find.byKey(const Key('query-send')));
    await t.tap(find.byKey(const Key('query-send')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(server.posts('/queries').single.data, {'category': 'DAMAGED', 'message': 'Two bottles leaking', 'photoIds': <String>[]});
  });

  testWidgets('no product box; the chosen subject is what gets sent', (t) async {
    size(t, 390, 1800);
    final server = Server({'POST /queries': {'id': 'q1'}, '/queries/q1': thread(), '/queries': {'waiting': 0, 'items': []}});
    await t.pumpWidget(host(const NewQueryScreen(), shop, server));
    await t.pumpAndSettle();
    expect(find.textContaining('Product (optional)'), findsNothing);
    await t.tap(find.byKey(const ValueKey('topic-CANCEL')));
    await t.pumpAndSettle();
    expect(find.text('Which order should be cancelled, and why?'), findsOneWidget);
    await t.enterText(find.byKey(const Key('query-text')), 'Please cancel my order');
    await t.ensureVisible(find.byKey(const Key('query-send')));
    await t.tap(find.byKey(const Key('query-send')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(server.posts('/queries').single.data, {'category': 'CANCEL', 'message': 'Please cancel my order', 'photoIds': <String>[]});
    expect(server.calls.where((c) => c.path.endsWith('/products')), isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
  });

  testWidgets('the shop list has New query and no office words', (t) async {
    size(t, 390, 1800);
    await t.pumpWidget(host(const QueriesScreen(), shop, Server({'/queries': {'waiting': 1, 'items': [row()]}})));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('query-new')), findsOneWidget);
    expect(find.text('Waiting'), findsWidgets);
    expect(find.text('Corner Store'), findsNothing);
  });

  testWidgets('the office inbox shows the shop, and the thread can be answered and closed', (t) async {
    size(t, 390, 1800);
    final server = Server({'/queries': {'waiting': 1, 'items': [row()]}, '/queries/q1': thread(), 'POST /queries/q1/messages': thread(), 'POST /queries/q1/close': thread(state: 'CLOSED')});
    await t.pumpWidget(host(const QueriesScreen(), office, server));
    await t.pumpAndSettle();
    expect(find.text('Corner Store'), findsOneWidget);
    expect(find.byKey(const Key('query-new')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(host(const QueryDetailScreen(id: 'q1'), office, server));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('query-text')), 'On the way');
    await t.tap(find.byKey(const Key('query-send')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(server.posts('/queries/q1/messages').single.data, {'message': 'On the way', 'photoIds': <String>[]});
    await t.pump(const Duration(seconds: 6));
    await t.ensureVisible(find.byKey(const Key('query-close')));
    await t.tap(find.byKey(const Key('query-close')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(server.posts('/queries/q1/close'), hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));   // lets the request and message timers finish
  });

  testWidgets('a closed query has no reply box', (t) async {
    size(t, 390, 1800);
    await t.pumpWidget(host(const QueryDetailScreen(id: 'q1'), shop, Server({'/queries/q1': thread(state: 'CLOSED')})));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('query-send')), findsNothing);
    expect(find.text('This query is closed'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('a notification about a query opens that query', () {
    expect(pushPath({'referenceType': 'query', 'referenceId': '00000000-0000-0000-0000-000000000001'}), '/queries/00000000-0000-0000-0000-000000000001');
  });
}
