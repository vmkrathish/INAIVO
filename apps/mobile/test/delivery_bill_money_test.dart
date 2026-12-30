import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/delivery_bill.dart';

void main() {
  test('the delivery bill says the value, what was collected and what is left', () {
    final m = {for (final (label, value) in billMoney({'grandTotal': '1390.00', 'paidTotal': '500.00', 'returnCredit': '100.00', 'pendingOnInvoice': '390.00'})) label: value};
    expect(m['Bill value'], 'Rs 1,390.00');
    expect(m['Collected'], 'Rs 790.00');                              // 400 confirmed money + 390 still waiting
    expect(m['Of which waiting for office check'], 'Rs 390.00');
    expect(m['Return credit used'], 'Rs 100.00');
    expect(m['Balance to pay'], 'Rs 500.00');
  });
  test('a salesman is told a payment is waiting, without its amount', () {
    final labels = [for (final (label, _) in billMoney({'grandTotal': '100.00', 'paidTotal': '0', 'pendingOnInvoice': null, 'moneyWaiting': true})) label];
    expect(labels, contains('A payment is waiting for office check'));
  });
  test('no invoice, no money lines', () => expect(billMoney(null), isEmpty));
}
