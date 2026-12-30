import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../customers/phone_dial.dart';
import '../shell/app_shell.dart' show agencyProvider;
import 'upi_qr.dart';

/// The agency's identity as everyone but the administrator sees it: read only. Empty details are left out, nothing is made up.
class AgencyCardScreen extends ConsumerWidget {
  const AgencyCardScreen({super.key});

  static String _v(Map p, String k) => '${p[k] ?? ''}'.trim();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(agencyProvider);
    return PageScaffold(
      title: 'Agency', actions: [IconButton(icon: const Icon(Icons.refresh), tooltip: 'Refresh', onPressed: () => ref.invalidate(agencyProvider))],
      child: q.isLoading && !q.hasValue ? const LoadingPanel() : q.hasError ? ErrorPanel(q.error!, onRetry: () => ref.invalidate(agencyProvider)) : _body(context, q.requireValue),
    );
  }

  Widget _body(BuildContext context, Map<String, dynamic> p) {
    final name = _v(p, 'displayName'), upi = _v(p, 'upiId'), payee = _v(p, 'upiPayeeName').isEmpty ? name : _v(p, 'upiPayeeName');
    final address = _v(p, 'addressBlock');
    Widget? card(String title, IconData icon, List<(String, String)> rows, {Widget? footer, bool copy = false, bool dial = false}) {
      final filled = rows.where((r) => r.$2.isNotEmpty).toList();
      if (filled.isEmpty && footer == null) return null;
      return Container(width: double.infinity, padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: InaivoColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 18, color: InaivoColors.forest), const SizedBox(width: 8), Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))]),
          const SizedBox(height: 6),
          for (final (label, value) in filled) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            SizedBox(width: 108, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
            Expanded(child: SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
            if (dial && label == 'Phone' && dialUri(value) != null) _small(Icons.call_outlined, 'Call', () => dialLauncher(dialUri(value)!)),
            if (copy) _small(Icons.copy_outlined, 'Copy $label', () async { await Clipboard.setData(ClipboardData(text: value)); if (context.mounted) notify(context, '$label copied.'); }),
          ])),
          if (footer != null) footer,
        ]));
    }

    final cards = [
      card('Registration', Icons.verified_outlined, [('GSTIN', _v(p, 'gstin')), ('FSSAI', _v(p, 'fssaiNumber'))]),
      card('Contact', Icons.call_outlined, [('Phone', _v(p, 'phone')), ('Email', _v(p, 'email'))], dial: true),
      card('UPI payment', Icons.qr_code_2, [('UPI ID', upi), ('Payee name', upi.isEmpty ? '' : payee)],
          footer: upi.isEmpty ? null : Padding(padding: const EdgeInsets.only(top: 8), child: SizedBox(width: double.infinity, child: FilledButton.icon(key: const Key('view-qr'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), icon: const Icon(Icons.qr_code_scanner), label: const Text('View QR'), onPressed: () => showUpiQr(context, upiId: upi, name: payee))))),
      card('Bank account', Icons.account_balance_outlined, [('Bank', _v(p, 'bankName')), ('Account no.', _v(p, 'bankAccountNumber')), ('IFSC', _v(p, 'bankIfsc'))], copy: true),
    ].whereType<Widget>().toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(key: const Key('agency-head'), padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: InaivoColors.forest, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 72, height: 72, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: StoredImage(fileId: p['logoFileId'] as String?, name: name, size: 72)),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 20)),
              if (_v(p, 'legalName').isNotEmpty) Text(_v(p, 'legalName'), style: const TextStyle(color: Colors.white70, fontSize: 13)),
              if (_v(p, 'ownerName').isNotEmpty) Text('Proprietor: ${_v(p, 'ownerName')}', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
            ])),
          ]),
          if (address.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.location_on_outlined, size: 17, color: Colors.white70), const SizedBox(width: 6),
              Expanded(child: SelectableText(address, style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.35)))]),
          ],
        ])),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (_, box) {
        final two = box.maxWidth >= 720, width = two ? (box.maxWidth - 12) / 2 : box.maxWidth;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final c in cards) SizedBox(width: width, child: c)]);
      }),
    ]);
  }

  Widget _small(IconData icon, String tip, VoidCallback onTap) => IconButton(icon: Icon(icon, size: 18, color: InaivoColors.forest), tooltip: tip, visualDensity: VisualDensity.compact, onPressed: onTap);
}
