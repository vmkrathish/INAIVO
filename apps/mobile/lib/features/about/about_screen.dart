import 'package:flutter/material.dart';

import '../../design/brand.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../customers/phone_dial.dart';

/// Shown at the bottom of the About page. A test keeps these equal to `version:` in pubspec.yaml.
const kAppVersion = '0.3.0';
const kAppBuild = '3';

const kDeveloperName = '@vmk_rathish';
const kDeveloperPhone = '8778175453';
const kDeveloperEmail = 'mkrathish221311@gmail.com';

/// What INAIVO is, who made it and how to reach them. The same page for every role; it reads nothing from the server.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _does = [
    (Icons.shopping_cart_outlined, 'Orders', 'Shops and staff place and track orders'),
    (Icons.description_outlined, 'Billing', 'Invoices, PDF sharing and UPI QR'),
    (Icons.inventory_2_outlined, 'Stock', 'Warehouse and vehicle stock in cases'),
    (Icons.local_shipping_outlined, 'Delivery', 'Loading, routes, delivery and returns'),
    (Icons.account_balance_wallet_outlined, 'Payments', 'Cash, UPI, balances and day closing'),
  ];

  static const _muted = TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5);

  Widget _card({required Widget child}) => Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: InaivoColors.line)), child: child);

  Widget _heading(String text) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)));

  Widget _contact(IconData icon, String value) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10), decoration: const BoxDecoration(border: Border(top: BorderSide(color: InaivoColors.line))),
    child: Row(children: [Icon(icon, size: 19, color: InaivoColors.forest), const SizedBox(width: 10), Expanded(child: SelectableText(value, style: const TextStyle(fontSize: 14)))]));

  Future<void> _open(BuildContext context, Uri uri, String failed) async {
    var ok = false;
    try { ok = await dialLauncher(uri); } on Object { ok = false; }
    if (!ok && context.mounted) notify(context, failed, error: true);
  }

  @override
  Widget build(BuildContext context) => PageScaffold(
    title: 'About', refreshable: false, header: const SizedBox.shrink(),
    child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(children: [
      _card(child: Column(children: [
        Image.asset(Brand.logoAsset, height: 72, semanticLabel: 'INAIVO logo'),
        const SizedBox(height: 8),
        const Text('INAIVO', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: InaivoColors.forest)),
        const SizedBox(height: 4),
        const Text('One app to run a distribution agency, from the order to the payment.', textAlign: TextAlign.center, style: TextStyle(color: InaivoColors.inkMuted)),
      ])),
      _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _heading('What it does'),
        for (final (icon, title, text) in _does) Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(10)), child: Icon(icon, size: 19, color: InaivoColors.forest)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), Text(text, style: _muted)])),
        ])),
      ])),
      _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _heading('Made for'),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final role in const ['Admin', 'Office staff', 'Salesman', 'Customer'])
          Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(9)),
            child: Text(role, style: const TextStyle(fontSize: 12.5, color: InaivoColors.forest, fontWeight: FontWeight.w600)))]),
      ])),
      _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Developed by', style: _muted),
        const Text(kDeveloperName, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        _contact(Icons.call_outlined, kDeveloperPhone),
        _contact(Icons.mail_outline, kDeveloperEmail),
        Container(width: double.infinity, margin: const EdgeInsets.only(top: 6, bottom: 12), padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: InaivoColors.forestTint.withValues(alpha: .45), borderRadius: BorderRadius.circular(10)),
          child: const Text('Need an app like this for your business? Get in touch.', style: TextStyle(fontSize: 13))),
        Row(children: [
          Expanded(child: FilledButton.icon(key: const Key('about-call'), icon: const Icon(Icons.call_outlined, size: 18), label: const Text('Call'),
            onPressed: () => _open(context, dialUri(kDeveloperPhone)!, 'Could not open the dialler. The number is $kDeveloperPhone.'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(key: const Key('about-email'), icon: const Icon(Icons.mail_outline, size: 18), label: const Text('Email'),
            onPressed: () => _open(context, Uri(scheme: 'mailto', path: kDeveloperEmail), 'Could not open a mail app. The address is $kDeveloperEmail.'))),
        ]),
      ])),
      const Padding(padding: EdgeInsets.only(top: 6), child: Text('Version $kAppVersion (build $kAppBuild)', style: _muted)),
    ]))),
  );
}
