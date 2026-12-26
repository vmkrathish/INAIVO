import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/dispatch/dispatch_screens.dart';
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
    ]};
    await t.pumpWidget(host(const DispatchDetailScreen(id: 'd1'), salesman, Server({'GET /dispatches/d1': d}))); await t.pumpAndSettle();
    expect(find.text('Bills in this dispatch'), findsOneWidget);
    expect(find.textContaining('Not delivered yet · Unpaid'), findsOneWidget);
    expect(find.textContaining('Delivered · Paid · Cash'), findsOneWidget);
    expect(find.text('Deliver'), findsOneWidget); expect(find.text('Add money'), findsOneWidget);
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
}
