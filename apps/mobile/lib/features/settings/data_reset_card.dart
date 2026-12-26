import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// Administrator only, at the very end of Settings: clear the business records and start again. The server checks the password and does the work.
final dataResetProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/settings/data-reset'));

const _counted = [('orders', 'Orders'), ('invoices', 'Bills (invoices)'), ('payments', 'Payments'), ('deliveries', 'Deliveries'), ('dispatches', 'Route dispatches'),
  ('vehicleLoads', 'Vehicle loads'), ('vehicleClosings', 'Daily closings'), ('stockInwards', 'Stock inward entries')];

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
          subtitle: 'Remove all orders, bills, payments, deliveries and stock history, and start again. Products, prices, customers, users and vehicles stay.',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton.icon(
              key: const Key('data-reset-open'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: InaivoColors.brick),
              onPressed: d['ready'] != true ? null : () async {
                final done = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _ResetDialog(counts: Map<String, dynamic>.from(d['counts'] as Map)));
                if (done == true && context.mounted) { ref.invalidate(dataResetProvider); context.go('/'); }
              },
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Reset all records'),
            ),
            if (history.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Reset history', style: TextStyle(fontWeight: FontWeight.w700)),
              for (final h in history)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text('${dateText(h['at'], time: true)} · ${s(h['by'])}\n${s(h['reason'])}', style: const TextStyle(fontSize: 13.5))),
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
  bool _zeroGodown = false, _understood = false, _busy = false, _hide = true;
  String? _error;

  @override
  void dispose() { _password.dispose(); _reason.dispose(); super.dispose(); }

  bool get _ready => _understood && !_busy && _password.text.isNotEmpty && _reason.text.trim().length >= 10;

  Future<void> _reset() async {
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/settings/data-reset', {'password': _password.text, 'reason': _reason.text.trim(), 'godownStock': _zeroGodown ? 'ZERO' : 'KEEP'});
      if (mounted) { notify(context, 'The records were reset.'); Navigator.pop(context, true); }
    } catch (e) {
      if (mounted) setState(() { _error = failureText(e); _busy = false; _password.clear(); });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Reset all records?'),
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
        content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFBE9E5), borderRadius: BorderRadius.circular(12)),
              child: const Text('This removes the records for good. It cannot be undone. Take a backup first.', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w700))),
          const SizedBox(height: 12),
          const Text('Will be removed', style: TextStyle(fontWeight: FontWeight.w700)),
          for (final (key, label) in _counted) Text('• $label: ${widget.counts[key] ?? 0}'),
          const Text('• Stock inside every vehicle, stock history, balances owed and notifications'),
          const SizedBox(height: 10),
          const Text('Will stay', style: TextStyle(fontWeight: FontWeight.w700)),
          const Text('• Products, categories, brands, manufacturers and prices\n• Users, customers, routes and vehicles\n• Agency profile and settings'),
          const SizedBox(height: 12),
          const Text('Godown stock count', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          ChoiceRow(options: const [('KEEP', 'Keep it'), ('ZERO', 'Make it zero')], value: _zeroGodown ? 'ZERO' : 'KEEP', onChanged: (v) => setState(() => _zeroGodown = v == 'ZERO')),
          const SizedBox(height: 12),
          TextField(key: const Key('data-reset-reason'), controller: _reason, maxLength: 500, maxLines: 2, onChanged: (_) => setState(() {}),
              decoration: deco('Reason', help: 'At least 10 letters. It is saved permanently.')),
          TextField(key: const Key('data-reset-password'), controller: _password, obscureText: _hide, enableSuggestions: false, autocorrect: false, onChanged: (_) => setState(() {}),
              decoration: deco('Your password', help: 'The password you sign in with').copyWith(suffixIcon: IconButton(tooltip: _hide ? 'Show' : 'Hide', icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined), onPressed: () => setState(() => _hide = !_hide)))),
          CheckboxListTile(key: const Key('data-reset-understand'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _understood,
              onChanged: _busy ? null : (v) => setState(() => _understood = v == true), title: const Text('I understand these records will be gone')),
          if (_error != null) Text(_error!, style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600)),
        ])),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(key: const Key('data-reset-confirm'), style: FilledButton.styleFrom(minimumSize: const Size(150, 44), backgroundColor: InaivoColors.brick),
              onPressed: _ready ? _reset : null, child: Text(_busy ? 'Removing…' : 'Remove records')),
        ],
      );
}
