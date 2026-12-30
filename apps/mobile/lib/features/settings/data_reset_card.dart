import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// Administrator only, at the very end of Settings: clear the business records and start again. The server checks the password and does the work.
final dataResetProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/settings/data-reset'));

/// What can be reset, each on its own. Products, prices, people, vehicles and settings are never in this list.
class _Part {
  final String code, title, group;
  final IconData icon;
  final String Function(Map<String, dynamic>) detail;
  const _Part(this.group, this.code, this.title, this.icon, this.detail);
}

String _c(Map<String, dynamic> c, String k) => '${c[k] ?? 0}';

final _parts = <_Part>[
  _Part('Sales and money', 'SALES', 'Orders and bills', Icons.receipt_long_outlined,
      (c) => '${_c(c, 'orders')} orders, ${_c(c, 'invoices')} bills, ${_c(c, 'deliveries')} deliveries, ${_c(c, 'dispatches')} dispatches. Payments go with them.'),
  _Part('Sales and money', 'PAYMENTS', 'Payments only', Icons.payments_outlined, (c) => '${_c(c, 'payments')} payments. Bills stay and become unpaid.'),
  _Part('Stock', 'GODOWN', 'Godown stock count', Icons.warehouse_outlined, (c) => '${_c(c, 'godownPieces')} pieces become zero.'),
  _Part('Stock', 'VEHICLE', 'Vehicle stock and loads', Icons.local_shipping_outlined, (c) => '${_c(c, 'vehiclePieces')} pieces in vehicles, ${_c(c, 'vehicleLoads')} loads.'),
  _Part('Stock', 'INWARD', 'Stock inward entries', Icons.move_to_inbox_outlined, (c) => '${_c(c, 'stockInwards')} entries and purchase orders. Godown count stays.'),
  _Part('Stock', 'HISTORY', 'Stock history', Icons.history_outlined, (c) => '${_c(c, 'stockHistory')} lines. Stock counts stay.'),
  _Part('Other', 'CLOSINGS', 'Daily closings', Icons.event_available_outlined, (c) => '${_c(c, 'vehicleClosings')} closings.'),
  _Part('Other', 'NOTIFICATIONS', 'Notifications', Icons.notifications_none_outlined, (c) => '${_c(c, 'notifications')} notifications.'),
];

String _names(Object? codes) {
  if (codes is! List || codes.isEmpty) return '';
  return '${_parts.where((p) => codes.contains(p.code)).map((p) => p.title).join(', ')}\n';
}

class DataResetCard extends ConsumerWidget {
  const DataResetCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(dataResetProvider);
    return q.when(
      loading: () => const SizedBox.shrink(),
      error: (e, _) => SectionCard(child: ErrorPanel(e, onRetry: () => ref.invalidate(dataResetProvider))),
      data: (d) {
        final history = rows(d['history']);
        return SectionCard(
          key: const Key('data-reset-card'),
          title: 'Reset records',
          subtitle: 'Choose what to clear: bills, payments, stock counts, history and more. Products, prices, customers, users and vehicles stay.',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton.icon(
              key: const Key('data-reset-open'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: InaivoColors.brick),
              onPressed: d['partial'] != true ? null : () async {
                final done = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _ResetDialog(counts: Map<String, dynamic>.from(d['counts'] as Map)));
                if (done == true && context.mounted) { ref.invalidate(dataResetProvider); context.go('/'); }
              },
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Reset records'),
            ),
            if (history.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Reset history', style: TextStyle(fontWeight: FontWeight.w700)),
              for (final h in history)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text('${dateText(h['at'], time: true)} · ${s(h['by'])}\n${_names(h['parts'])}${s(h['reason'])}', style: const TextStyle(fontSize: 13.5))),
            ],
          ]),
        );
      },
    );
  }
}

class _ResetDialog extends ConsumerStatefulWidget {
  final Map<String, dynamic> counts;
  const _ResetDialog({required this.counts});
  @override
  ConsumerState<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends ConsumerState<_ResetDialog> {
  final _password = TextEditingController(), _reason = TextEditingController();
  final _picked = <String>{};          // nothing is chosen until the administrator chooses it
  bool _confirming = false, _understood = false, _busy = false, _hide = true;
  String? _error;

  @override
  void dispose() { _password.dispose(); _reason.dispose(); super.dispose(); }

  bool get _ready => _picked.isNotEmpty && _understood && !_busy && _password.text.isNotEmpty && _reason.text.trim().length >= 10;
  bool _locked(String code) => code == 'PAYMENTS' && _picked.contains('SALES');   // a bill cannot go while its money stays
  bool _on(String code) => _picked.contains(code) || _locked(code);
  List<_Part> get _chosen => _parts.where((p) => _on(p.code)).toList();

  Future<void> _reset() async {
    setState(() { _busy = true; _error = null; });
    try {
      final codes = _chosen.map((p) => p.code).toList();
      await ref.read(apiProvider).post('/settings/data-reset', {'password': _password.text, 'reason': _reason.text.trim(), 'godownStock': codes.contains('GODOWN') ? 'ZERO' : 'KEEP', 'parts': codes});
      if (mounted) { notify(context, 'The chosen records were reset.'); Navigator.pop(context, true); }
    } catch (e) {
      if (mounted) setState(() { _error = failureText(e); _busy = false; _password.clear(); });
    }
  }

  Widget _note(String text) => Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFBE9E5), borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w700)));

  Widget _tile(_Part p) {
    final on = _on(p.code), locked = _locked(p.code);
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Material(
      color: on ? const Color(0xFFFBE9E5) : Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: on ? InaivoColors.brick : InaivoColors.line)),
      child: InkWell(key: Key('reset-part-${p.code}'), borderRadius: BorderRadius.circular(12),
        onTap: locked ? null : () => setState(() => _picked.contains(p.code) ? _picked.remove(p.code) : _picked.add(p.code)),
        child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 8, 10), child: Row(children: [
          Icon(p.icon, size: 22, color: on ? InaivoColors.brick : InaivoColors.inkMuted), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.title, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(locked ? 'Included with orders and bills.' : p.detail(widget.counts), style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
          ])),
          Icon(on ? Icons.check_box : Icons.check_box_outline_blank, color: on ? InaivoColors.brick : InaivoColors.inkMuted),
        ])),
      ),
    ));
  }

  List<Widget> _choose() {
    final all = _picked.length == _parts.length;
    return [
      Row(children: [
        Expanded(child: Text('${_chosen.length} of ${_parts.length} chosen', style: const TextStyle(fontWeight: FontWeight.w700))),
        TextButton(key: const Key('reset-all'), onPressed: () => setState(() => all ? _picked.clear() : _picked.addAll(_parts.map((p) => p.code))), child: Text(all ? 'Clear' : 'Select all')),
      ]),
      for (final group in const ['Sales and money', 'Stock', 'Other']) ...[
        Padding(padding: const EdgeInsets.only(top: 4, bottom: 6), child: Text(group, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: InaivoColors.forest))),
        for (final p in _parts.where((p) => p.group == group)) _tile(p),
      ],
      const Text('Always stays: products, categories, brands, manufacturers, prices, users, customers, routes, vehicles, agency profile and settings.', style: TextStyle(fontSize: 12.5)),
    ];
  }

  List<Widget> _confirm() => [
        _note('This removes the chosen records for good. It cannot be undone. Take a backup first.'),
        const SizedBox(height: 12),
        for (final p in _chosen) Text('• ${p.title}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (_on('GODOWN') && !_on('SALES')) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Open orders will have no godown stock until you add stock again.', style: TextStyle(fontSize: 12.5))),
        const SizedBox(height: 14),
        TextField(key: const Key('data-reset-reason'), controller: _reason, maxLength: 500, maxLines: 2, onChanged: (_) => setState(() {}),
            decoration: deco('Reason', help: 'At least 10 letters. It is saved permanently.')),
        TextField(key: const Key('data-reset-password'), controller: _password, obscureText: _hide, enableSuggestions: false, autocorrect: false, onChanged: (_) => setState(() {}),
            decoration: deco('Your password', help: 'The password you sign in with').copyWith(suffixIcon: IconButton(tooltip: _hide ? 'Show' : 'Hide', icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined), onPressed: () => setState(() => _hide = !_hide)))),
        CheckboxListTile(key: const Key('data-reset-understand'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _understood,
            onChanged: _busy ? null : (v) => setState(() => _understood = v == true), title: const Text('I understand these records will be gone')),
        if (_error != null) Text(_error!, style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600)),
      ];

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_confirming ? 'Confirm reset' : 'What to reset?'),
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
        content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: _confirming ? _confirm() : _choose())),
        actions: [
          TextButton(onPressed: _busy ? null : () => _confirming ? setState(() { _confirming = false; _understood = false; _password.clear(); }) : Navigator.pop(context, false),
              child: Text(_confirming ? 'Back' : 'Cancel')),
          FilledButton(key: Key(_confirming ? 'data-reset-confirm' : 'data-reset-next'), style: FilledButton.styleFrom(minimumSize: const Size(150, 44), backgroundColor: InaivoColors.brick),
              onPressed: _confirming ? (_ready ? _reset : null) : (_picked.isEmpty ? null : () => setState(() => _confirming = true)),
              child: Text(_busy ? 'Removing…' : _confirming ? 'Remove records' : 'Next')),
        ],
      );
}
