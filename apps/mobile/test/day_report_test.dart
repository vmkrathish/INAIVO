import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/payments/day_report.dart';

Map<String, dynamic> shop(String name, String no, String bill, String paid, String due, String cash, String upi, String received, String balance) => {
  'shopName': name, 'invoiceNumbers': no, 'previous': '0.00', 'bill': bill, 'cash': cash, 'upi': upi, 'other': '0.00', 'received': received, 'waiting': '0.00', 'balance': balance,
  'bills': [{'number': no, 'amount': bill, 'paid': paid, 'due': due}]};

final sheet = <String, dynamic>{'date': '2026-12-26', 'notSent': <dynamic>[], 'shops': [
  shop('Indian Bakes', 'SRS-005', '871.00', '871.00', '0.00', '1771.00', '0.00', '1771.00', '-900.00'),
  shop('Kovai Bakery', 'SRS-002', '1190.00', '1190.00', '0.00', '1190.00', '1190.00', '2380.00', '-1190.00'),
  shop('Test Stores', 'SRS-009', '1000.10', '400.05', '600.05', '400.05', '0.00', '400.05', '600.05'),
]};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('totals are exact: cash, UPI, combined, bill balance, owed and advance', () {
    final t = reportTotals(sheet);
    expect([t.cash, t.upi, t.received], [336105, 119000, 455105]);
    expect([t.bill, t.billDue], [306110, 60005]);
    expect([t.owed, t.advance, t.net], [60005, 209000, -148995]);
    expect(t.received, t.cash + t.upi + t.other);
    expect(t.net, t.previous + t.bill - t.received);
    expect(balanceText(-90000), '900.00 Adv.');
  });

  test('the report is a real PDF, also for a long day', () async {
    final long = {...sheet, 'shops': [for (var i = 0; i < 60; i++) shop('Shop $i', 'B-$i', '100.00', '0.00', '100.00', '0.00', '0.00', '0.00', '100.00')]};
    for (final (name, data) in [('short', sheet), ('long', long)]) {
      final bytes = await buildDayReport(data, agency: 'SRS Agencies', now: DateTime(2026, 12, 29, 9));
      expect(ascii.decode(bytes.sublist(0, 4)), '%PDF');
      File('../../build/local_sheet_preview/day_report_$name.pdf')..createSync(recursive: true)..writeAsBytesSync(bytes);
    }
  });
}
