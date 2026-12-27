import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/deliveries/delivery_screens.dart';

import 'deliveries_test.dart' show dl, srv;
import 'role_parity_test.dart' show Server, host, size;

const collector = AuthUser(id: 's1', fullName: 'Ravi', role: 'SALESMAN', phone: '3', permissions: ['delivery:read', 'delivery:record', 'dispatch:read', 'payment:collect']);
const salesmanNoMoney = AuthUser(id: 's1', fullName: 'Ravi', role: 'SALESMAN', phone: '3', permissions: ['delivery:read', 'delivery:record', 'dispatch:read']);
const officeUser = AuthUser(id: 'o1', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['delivery:read', 'delivery:record', 'delivery:review', 'dispatch:read', 'payment:read']);

Map<String, dynamic> col({String total = '10000.00', String paid = '0.00', String pending = '0.00', String owed = '12000.00', List<Map<String, dynamic>> payments = const []}) => {
  'invoiceTotal': total, 'paidTotal': paid, 'pendingTotal': pending, 'invoiceRemaining': (double.parse(total) - double.parse(paid)).toStringAsFixed(2),
  'paymentStatus': double.parse(paid) <= 0 ? 'UNPAID' : (double.parse(paid) >= double.parse(total) ? 'PAID' : 'PARTIALLY_PAID'), 'customerOutstanding': owed, 'payments': payments,
};
Map<String, dynamic> withCol(Map<String, dynamic> collection, {String status = 'OUT_FOR_DELIVERY', String? closedAt}) => {...dl(status: status, closedAt: closedAt), 'collection': collection};

/// Fails the first answer to /complete (a network drop), then behaves normally, so a retry can be observed.
class Flaky extends Server {
  bool failNext = true;
  Flaky(super.routes);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'POST' && o.path.endsWith('/complete') && failNext) {
      failNext = false; calls.add(o);
      throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    }
    return super.fetch(o, body, cancel);
  }
}

Future<void> openDialog(WidgetTester t, AuthUser u, Server s) async {
  size(t, 420, 3400);
  await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), u, s)); await t.pumpAndSettle();
  await t.tap(find.text('Record outcome')); await t.pumpAndSettle();
}
Finder submit([String label = 'Delivered Successfully']) => find.widgetWithText(FilledButton, label).last;
/// money is asked for once more before it is saved
Future<void> save(WidgetTester t) async { await t.tap(submit()); await t.pumpAndSettle(); final yes = find.text('Yes, save'); if (yes.evaluate().isNotEmpty) { await t.tap(yes); await t.pumpAndSettle(); } }
Future<void> amount(WidgetTester t, String v) async { await t.enterText(find.byKey(const Key('amount')), v); await t.pumpAndSettle(); }

void main() {
  test('paise parses rupees exactly and refuses anything that is not an amount', () {
    expect(paise('7000'), 700000); expect(paise('7000.5'), 700050); expect(paise('0.05'), 5); expect(paise('0'), 0);
    for (final bad in ['', ' ', '-5', '1.234', 'abc', '1,000', '1e3', '123456789']) { expect(paise(bad), isNull, reason: bad); }
  });

  testWidgets('salesman: Delivered Successfully with a partial UPI collection sends ONE request with the key, amount and mode', (t) async {
    final s = srv(withCol(col()));
    await openDialog(t, collector, s);
    expect(find.text('Amount Collected (₹)'), findsOneWidget); expect(find.text('Delivered Successfully'), findsOneWidget);
    expect(find.textContaining('this customer owes ₹12,000.00'), findsOneWidget);
    await amount(t, '7000');
    expect(find.byKey(const Key('method')), findsOneWidget);
    await t.tap(find.text('UPI')); await t.pumpAndSettle();
    expect(find.byKey(const Key('payref')), findsNothing);                                // UPI: no transaction ID is asked for
    expect(t.widget<FilledButton>(submit()).onPressed, isNotNull);
    await t.tap(submit()); await t.pumpAndSettle();
    expect(find.text('You can enter this only once.'), findsOneWidget); expect(s.posts('/deliveries/d1/complete'), isEmpty);   // nothing saved before the salesman says yes
    await t.tap(find.text('Yes, save')); await t.pumpAndSettle();
    final p = s.posts('/deliveries/d1/complete').toList(); expect(p, hasLength(1));
    expect(p.first.data, {'amount': '7000.00', 'method': 'UPI'});
    expect((p.first.headers['Idempotency-Key'] as String).length, greaterThan(8));
    expect(s.posts('/deliveries/d1/attempts'), isEmpty);                                 // never the old path for a salesman who collects
    expect(find.textContaining('sent to the office to verify'), findsOneWidget);
  });

  testWidgets('cash needs no reference and zero collection sends the delivery only', (t) async {
    final s = srv(withCol(col()));
    await openDialog(t, collector, s);
    await save(t);                                        // nothing typed = nothing was paid
    expect(s.posts('/deliveries/d1/complete').single.data, {'amount': '0.00'});
    expect(find.text('Delivery recorded.'), findsOneWidget);
    final s2 = srv(withCol(col()));
    await openDialog(t, collector, s2);
    await amount(t, '2500.50');
    expect(find.byKey(const Key('payref')), findsNothing);                                // cash: no reference field
    await save(t);
    expect(s2.posts('/deliveries/d1/complete').single.data, {'amount': '2500.50', 'method': 'CASH'});
  });

  testWidgets('bank transfer: the reference is optional', (t) async {
    final s = srv(withCol(col()));
    await openDialog(t, collector, s);
    await amount(t, '100'); await t.tap(find.text('Bank')); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(submit()).onPressed, isNotNull);
    await save(t);
    expect(s.posts('/deliveries/d1/complete').single.data, {'amount': '100.00', 'method': 'BANK_TRANSFER'});
  });

  testWidgets('an invalid, negative or too large amount cannot be submitted', (t) async {
    final s = srv(withCol(col(owed: '3000.00')));
    await openDialog(t, collector, s);
    await amount(t, '3000.01');
    expect(find.textContaining('kept as credit for the next bill'), findsOneWidget); expect(t.widget<FilledButton>(submit()).onPressed, isNotNull);
    await amount(t, '1.234');
    expect(find.textContaining('at most 2 decimals'), findsOneWidget); expect(t.widget<FilledButton>(submit()).onPressed, isNull);
    await amount(t, '-5');                                                                    // the minus sign is not even typeable
    expect((t.widget<TextField>(find.byKey(const Key('amount'))).controller!.text), '5');
    await amount(t, '3000');
    expect(t.widget<FilledButton>(submit()).onPressed, isNotNull);
    expect(s.posts('/deliveries/d1/complete'), isEmpty);
  });

  testWidgets('a failed request shows no success, keeps the dialog, and the retry reuses the SAME idempotency key', (t) async {
    final s = Flaky({'GET /deliveries/d1': withCol(col()), 'GET /deliveries/counts': {'active': 1, 'review': 0, 'delivered': 0, 'total': 1}});
    await openDialog(t, collector, s);
    await amount(t, '500');
    await save(t);
    expect(find.text('Delivery recorded.'), findsNothing); expect(find.textContaining('sent to the office'), findsNothing);
    expect(find.text('Amount Collected (₹)'), findsOneWidget);                              // still open: nothing was saved, nothing was claimed
    expect(find.textContaining('Unable to connect'), findsWidgets);
    await save(t);
    final p = s.posts('/deliveries/d1/complete').toList(); expect(p, hasLength(2));
    expect(p[0].headers['Idempotency-Key'], p[1].headers['Idempotency-Key']);               // the server then replays instead of recording twice
    expect(find.textContaining('sent to the office to verify'), findsOneWidget);
  });

  testWidgets('without the collect permission, or for the office, there is no money section and the old attempt path is used', (t) async {
    final s = srv(withCol(col()));
    await openDialog(t, salesmanNoMoney, s);
    expect(find.text('Amount Collected (₹)'), findsNothing);
    await t.tap(find.widgetWithText(FilledButton, 'Record outcome').last); await t.pumpAndSettle();
    expect(s.posts('/deliveries/d1/attempts'), hasLength(1)); expect(s.posts('/deliveries/d1/complete'), isEmpty);
    final o = srv(withCol(col()));
    await openDialog(t, officeUser, o);
    expect(find.text('Amount Collected (₹)'), findsNothing);
  });

  testWidgets('partly delivered and not delivered never ask for money', (t) async {
    final s = srv(withCol(col()));
    await openDialog(t, collector, s);
    await t.tap(find.byKey(const Key('outcome'))); await t.pumpAndSettle(); await t.tap(find.text('Not delivered').last); await t.pumpAndSettle();
    expect(find.text('Amount Collected (₹)'), findsNothing); expect(find.text('Delivered Successfully'), findsNothing);
  });

  testWidgets('the Money card shows pending money as awaiting verification and does not subtract it', (t) async {
    final pay = {'id': 'p1', 'amount': '7000.00', 'method': 'UPI', 'status': 'PENDING', 'reference': 'UTR778899', 'collectedByName': 'Ravi', 'recordedAt': '2026-12-09T05:00:00Z'};
    final s = srv(withCol(col(pending: '7000.00', owed: '12000.00', payments: [pay]), status: 'DELIVERED', closedAt: '2026-12-09T05:00:00Z'));
    size(t, 420, 3400);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.byKey(const Key('money')), findsOneWidget);
    expect(find.text('Collected, awaiting verification'), findsOneWidget);
    expect(find.text('Unpaid'), findsOneWidget);                                             // nothing is verified yet, so the invoice is still unpaid
    expect(find.text('Total to collect'), findsOneWidget); expect(find.text('Previous outstanding'), findsOneWidget); expect(find.text('₹2,000.00'), findsOneWidget); expect(find.text('₹5,000.00'), findsOneWidget);   // 12,000 owed, 7,000 already collected
    expect(find.text('₹7,000.00 · UPI · Awaiting verification'), findsOneWidget);
    expect(find.textContaining('ref UTR778899'), findsOneWidget);
    expect(find.text('Record outcome'), findsNothing);                                       // a delivered invoice cannot be completed again
  });

  testWidgets('after verification the card shows paid money and the reduced balance', (t) async {
    final pay = {'id': 'p1', 'amount': '10000.00', 'method': 'CASH', 'status': 'CONFIRMED', 'reference': null, 'collectedByName': 'Ravi', 'recordedAt': '2026-12-09T05:00:00Z'};
    final s = srv(withCol(col(paid: '10000.00', owed: '2000.00', payments: [pay]), status: 'DELIVERED', closedAt: '2026-12-09T05:00:00Z'));
    size(t, 420, 3400);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), collector, s)); await t.pumpAndSettle();
    expect(find.text('Paid'), findsOneWidget); expect(find.text('₹2,000.00'), findsNWidgets(2));   // previous outstanding and total to collect expect(find.text('Collected, awaiting verification'), findsNothing);
    expect(jsonEncode(s.calls.map((c) => c.path).toList()).contains('payments'), isFalse);   // Flutter reads the delivery only; no direct payment or database access
  });
}
