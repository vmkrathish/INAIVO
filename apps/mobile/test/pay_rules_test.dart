import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/payments/day_report.dart';
import 'package:inaivo/features/payments/pay_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const shop = Payable(thisDue: 9000, older: 3000, waiting: 0);

  test('UPI is changed to the most that is owed, to the paisa; cash is left alone', () {
    final c = TextEditingController(text: '120.01');
    expect(capNonCash(c, 'CASH', shop), isNull);
    expect(c.text, '120.01');
    expect(capNonCash(c, 'UPI', shop), contains('cannot be more than'));
    expect(c.text, '120.00');
    expect(capNonCash(c, 'UPI', shop), isNull);
  });

  test('extra money says where it goes, in one short line', () {
    expect(extraNote(9000, shop), isNull);
    expect(extraNote(14000, shop), '₹50.00 extra: old bills ₹30.00 · shop wallet ₹20.00');
    expect(extraOf(const {'extraOlder': '0.00', 'extraWallet': '0.00'}), '');
    expect(extraOf(const {}), '');
  });

  test('the day report is made with an extra-paid line', () async {
    final bytes = await buildDayReport({'date': '2026-12-30', 'shops': [
      {'shopName': 'Hill Shop', 'invoiceNumbers': '', 'previous': '0.00', 'bill': '90.00', 'cash': '140.00', 'upi': '0.00', 'other': '0.00', 'received': '140.00', 'waiting': '0.00', 'balance': '-50.00',
        'extraOlder': '0.00', 'extraWallet': '50.00', 'bills': []}], 'notSent': []}, agency: 'Agency', compress: false);
    expect(bytes, isNotEmpty);
  });
}
