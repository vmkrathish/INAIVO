import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/dispatch/dispatch_screens.dart';
import 'package:inaivo/features/payments/day_sheet.dart';
import 'package:inaivo/features/payments/payment_screens.dart';

import 'dispatch_test.dart' show detail;
import 'role_parity_test.dart' show Server, host, size;

const salesman = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3', permissions: ['dispatch:read', 'delivery:read', 'delivery:record', 'payment:read', 'payment:collect', 'invoice:read']);

void main() {
  testWidgets('each bill in a dispatch shows delivered / paid state with Deliver or Add money', (t) async {
    size(t, 420, 5000);
    final d = {...detail, 'deliveries': [
      {'invoiceId': 'inv1', 'deliveryId': 'x1', 'status': 'OUT_FOR_DELIVERY', 'invoiceTotal': '1000.00', 'cash': '0.00', 'upi': '0.00'},
      {'invoiceId': 'inv2', 'deliveryId': 'x2', 'status': 'DELIVERED', 'invoiceTotal': '1000.00', 'cash': '600.00', 'upi': '400.00'},
      {'invoiceId': 'inv3', 'deliveryId': 'x3', 'status': 'DELIVERED', 'invoiceTotal': '1000.00', 'cash': '200.00', 'upi': '0.00', 'waiting': '200.00'},
    ]};
    await t.pumpWidget(host(const DispatchDetailScreen(id: 'd1'), salesman, Server({'GET /dispatches/d1': d}))); await t.pumpAndSettle();
    expect(find.text('Bills in this dispatch'), findsOneWidget);
    expect(find.textContaining('Not delivered yet · Unpaid'), findsOneWidget);
    expect(find.textContaining('Delivered · Paid · Cash'), findsOneWidget);
    expect(find.textContaining('Money entered, waiting for office check'), findsOneWidget);
    expect(find.text('Deliver'), findsOneWidget); expect(find.text('Add money'), findsNothing);   // not on the paid bill, not on the waiting bill
    final part = {...d, 'deliveries': [{'invoiceId': 'inv3', 'deliveryId': 'x3', 'status': 'DELIVERED', 'invoiceTotal': '1000.00', 'cash': '300.00', 'upi': '0.00', 'waiting': '0.00'}]};
    await t.pumpWidget(const SizedBox()); await t.pumpWidget(host(const DispatchDetailScreen(id: 'd1'), salesman, Server({'GET /dispatches/d1': part}))); await t.pumpAndSettle();
    expect(find.text('Add money'), findsOneWidget);                                              // part paid and checked: the rest can be taken
    expect(t.takeException(), isNull);
  });

  testWidgets('the daily report lists cash and UPI with the transaction ID', (t) async {
    size(t, 420, 2000);
    final r = {'date': '2026-12-26', 'totals': {'cash': '100.00', 'upi': '40.50', 'other': '0.00', 'total': '140.50', 'waiting': '140.50'}, 'collectors': [
      {'name': 'Ravi', 'totals': {'cash': '100.00', 'upi': '40.50', 'other': '0.00', 'total': '140.50', 'waiting': '140.50'}, 'payments': [
        {'shopName': 'Alpha Stores', 'invoiceNumber': 'SRS-01', 'method': 'UPI', 'amount': '40.50', 'reference': 'UPI5555555555', 'status': 'PENDING'}]}]};
    await t.pumpWidget(host(const Dialog.fullscreen(child: DailyMoneyReport()), salesman, Server({'GET /payments/daily': r}))); await t.pumpAndSettle();
    expect(find.textContaining('ID UPI5555555555'), findsOneWidget);
    expect(find.textContaining('Waiting for office check'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the office day sheet shows previous, bill, received, balance and the bills not sent', (t) async {
    size(t, 360, 2000);
    const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['payment:read', 'payment:verify']);
    const m = {'previous': '500.00', 'bill': '1511.00', 'cash': '1000.00', 'upi': '200.00', 'other': '0.00', 'received': '1200.00', 'waiting': '200.00', 'balance': '811.00'};
    final r = {'date': '2026-12-27', 'totals': m, 'shops': [{...m, 'shopName': 'Alpha Stores', 'invoiceNumbers': 'SRS-27-12-2026-001'}],
      'notSent': [{'invoiceNumber': 'SRS-27-12-2026-002', 'shopName': 'Beta Mart', 'amount': '871.00', 'date': '2026-12-27'}]};
    await t.pumpWidget(host(const Dialog.fullscreen(child: DaySheet()), office, Server({'GET /payments/day-sheet': r}))); await t.pumpAndSettle();
    expect(find.text('Alpha Stores'), findsOneWidget); expect(find.text('Previous'), findsWidgets); expect(find.textContaining('To check'), findsWidgets);
    expect(find.text('Bills not sent on a vehicle (1)'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
