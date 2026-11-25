import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/admin/approvals_screen.dart';
import 'package:inaivo/features/catalogue/product_form_screen.dart' show kPendingApprovalMessage;
import 'package:inaivo/features/dashboard/dashboard_screen.dart' show godownSplitLines;

import 'role_parity_test.dart' show Server, host, size;

const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['product:write', 'product:approve']);
const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['product:write']);

final change = {
  'id': 'c1', 'productId': 'p1', 'productCode': 'BIS-2L', 'productName': 'Bisleri 2L', 'requestType': 'Product Modification', 'requestedByName': 'Office One',
  'createdAt': '2026-11-25T09:00:00Z', 'status': 'PENDING', 'conflict': true, 'proposedData': {'description': 'New'},
  'changes': [{'field': 'description', 'label': 'Description', 'current': 'Old text', 'requested': 'New', 'conflict': true}],
};
final approvals = {'products': [], 'prices': [], 'changeRequests': [change], 'stockInwards': 0, 'total': 1};

/// Answers the first approve with 409 STALE_REQUEST, as the API does when the product moved on after the request was made.
class StaleServer extends Server {
  StaleServer(super.routes);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) {
    if (o.method == 'POST' && o.path.endsWith('/approve') && !(o.data is Map && (o.data as Map)['acknowledgeConflict'] == true)) {
      calls.add(o);
      return Future.value(ResponseBody.fromString(jsonEncode({'code': 'STALE_REQUEST', 'message': 'The product changed after this request was made.'}), 409, headers: {Headers.contentTypeHeader: ['application/json']}));
    }
    return super.fetch(o, body, cancel);
  }
}

Widget app(Server s, AuthUser u) => host(const ApprovalsScreen(), u, s, approvals: approvals);

void main() {
  testWidgets('a product modification shows type, requester, status and a current → requested comparison, flagging a conflict', (t) async {
    size(t, 420, 2400); final srv = Server({'GET /approvals': approvals});
    await t.pumpWidget(app(srv, admin)); await t.pumpAndSettle();
    expect(find.textContaining('Product Modification'), findsWidgets);
    expect(find.textContaining('Office One'), findsWidgets);
    expect(find.textContaining('Old text'), findsOneWidget);
    expect(find.textContaining('changed after the request was made'), findsOneWidget);
    expect(find.byKey(const ValueKey('field-comparison')), findsOneWidget);
  });

  testWidgets('Approve asks first and sends nothing until confirmed; Cancel changes nothing', (t) async {
    size(t, 420, 2400); final srv = Server({'GET /approvals': approvals});
    await t.pumpWidget(app(srv, admin)); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Approve').first); await t.pumpAndSettle();
    expect(find.textContaining('Only the requested fields are applied'), findsOneWidget);
    expect(srv.posts('/approve'), isEmpty);
    await t.tap(find.text('Cancel')); await t.pumpAndSettle();
    expect(srv.posts('/approve'), isEmpty);
  });

  testWidgets('a stale request needs a second explicit Approve anyway, which sends acknowledgeConflict', (t) async {
    size(t, 420, 2400); final srv = StaleServer({'GET /approvals': approvals});
    await t.pumpWidget(app(srv, admin)); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Approve').first); await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Approve'))); await t.pumpAndSettle();
    expect(find.text('Product changed since this request'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Approve anyway')); await t.pumpAndSettle();
    final sent = srv.posts('/approve').toList();
    expect(sent.length, 2);
    expect((sent.last.data as Map)['acknowledgeConflict'], true);
  });

  testWidgets('Reject on a product modification works with no reason, and sends it as a normal reject', (t) async {
    size(t, 420, 2400); final srv = Server({'GET /approvals': approvals});
    await t.pumpWidget(app(srv, admin)); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(OutlinedButton, 'Reject').first); await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Reject'))); await t.pumpAndSettle();
    expect(srv.posts('/reject').length, 1);
  });

  testWidgets('office staff see the request but no Approve or Reject', (t) async {
    size(t, 420, 2400); final srv = Server({'GET /approvals': approvals});
    await t.pumpWidget(app(srv, office)); await t.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Approve'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Reject'), findsNothing);
  });

  test('the submitted message is exactly the brief text', () {
    expect(kPendingApprovalMessage, 'Your product changes have been submitted for Admin approval. The existing approved product information will remain active until the changes are approved.');
  });

  test('godown card lines: cases (mixed packs) and loose pieces, zeros when empty or missing', () {
    expect(godownSplitLines({'godownCases': 4120, 'godownLoosePieces': 215}), ['4,120 Cases (mixed packs)', '215 Loose Pieces']);
    expect(godownSplitLines({}), ['0 Cases (mixed packs)', '0 Loose Pieces']);
  });
}
