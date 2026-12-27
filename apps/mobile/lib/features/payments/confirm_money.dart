import 'package:flutter/material.dart';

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
