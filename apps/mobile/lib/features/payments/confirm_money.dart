import 'package:flutter/material.dart';
import '../../data/api_client.dart';
import '../../widgets/kit.dart';

/// Asked once before money is saved, because it cannot be entered a second time.
Future<bool> confirmMoney(BuildContext context, {required String amount, required String method, required String shop}) async =>
    await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Check before saving'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(amount, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        Text('$method · $shop', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text('You can enter this only once.'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Change')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(110, 44)), onPressed: () => Navigator.pop(c, true), child: const Text('Yes, save')),
      ])) ?? false;

/// The office says a UPI payment really reached the bank. Always asked twice; true when it was saved.
Future<bool> acknowledgeUpi(BuildContext context, Api api, {required String paymentId, required String amount, required String shop, String? reference}) async {
  final yes = await confirmDialog(context, title: 'Did this UPI money arrive?', confirm: 'Yes, acknowledge',
      body: '$amount from $shop${reference == null || reference.isEmpty ? '' : ' (ID $reference)'}. Open your bank or UPI app and see it there first. It then reduces what the shop owes.');
  if (yes != true || !context.mounted) return false;
  try {
    await api.post('/payments/$paymentId/verify', {});
    if (context.mounted) notify(context, 'UPI payment acknowledged.');
    return true;
  } catch (e) {
    if (context.mounted) notify(context, failureText(e), error: true);
    return false;
  }
}
