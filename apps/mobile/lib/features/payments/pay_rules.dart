import 'package:flutter/material.dart';

import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart' show money;

/// What may be taken for a bill's shop, in paise.
class Payable {
  final int thisDue, older, waiting;
  const Payable({required this.thisDue, this.older = 0, this.waiting = 0});
  /// Everything still to be paid. Money already waiting for the office is not asked for twice.
  int get total {
    final v = thisDue + older - waiting;
    return v < 0 ? 0 : v;
  }
}

int toPaise(Object? v) => ((double.tryParse('${v ?? ''}'.trim()) ?? 0) * 100).round();
String plainAmount(int p) => '${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';
String _rs(int p) => money(plainAmount(p));

/// UPI (and any non-cash money) is exact: more than what is to be paid is changed to the most allowed. Returns the line to show, or null.
String? capNonCash(TextEditingController amount, String? method, Payable? p) {
  if (p == null || method == null || method == 'CASH' || method == 'CREDIT' || toPaise(amount.text) <= p.total) return null;
  final text = plainAmount(p.total);
  amount.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  final how = method == 'UPI' ? 'UPI' : 'This payment';
  return p.total == 0 ? 'Nothing is left to pay, so $how cannot be taken.' : '$how cannot be more than ${_rs(p.total)}. Changed to ${_rs(p.total)}.';
}

/// Where money above this bill goes: older bills first, then the shop's wallet. Null when nothing is extra.
String? extraNote(int paid, Payable? p) {
  if (p == null || paid <= p.thisDue) return null;
  final extra = paid - p.thisDue, olderLeft = p.total - p.thisDue < 0 ? 0 : p.total - p.thisDue;
  final old = extra < olderLeft ? extra : olderLeft, wallet = extra - old;
  return extraWords(old, wallet);
}

/// "₹50 extra: old bills ₹30 · wallet ₹20". Empty when nothing is extra.
String extraWords(int older, int wallet) {
  if (older <= 0 && wallet <= 0) return '';
  final to = [if (older > 0) 'old bills ${_rs(older)}', if (wallet > 0) 'shop wallet ${_rs(wallet)}'].join(' · ');
  return '${_rs(older + wallet)} extra: $to';
}

/// The same, read from a report row.
String extraOf(Map x) => extraWords(toPaise(x['extraOlder']), toPaise(x['extraWallet']));

Future<Payable?> fetchPayable(Api api, String invoiceId) async {
  try {
    final r = await api.map('/invoices/$invoiceId/payable');
    if (r['thisDue'] == null) return null;
    return Payable(thisDue: toPaise(r['thisDue']), older: toPaise(r['olderDue']), waiting: toPaise(r['awaitingOffice']));
  } catch (_) {
    return null;   // an older server has no such answer: the screen then keeps to the bill balance it already knows
  }
}

/// The one small line under an amount box.
class PayNote extends StatelessWidget {
  final String text;
  final bool warn;
  const PayNote(this.text, {super.key, this.warn = false});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, key: const Key('pay-note'),
      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: warn ? InaivoColors.brick : InaivoColors.forest)));
}
