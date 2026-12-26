import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../orders/discount_input.dart';

/// A shop's standing discount (admin / office staff), shown on the customer page. It is applied by default when an order for the shop is approved, and the administrator
/// can switch it off for one bill there. Read and saved through GET/PUT /customers/{userId}/discount-policy; nothing is stored on the device.
final discountPolicyProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, userId) => ref.watch(apiProvider).map('/customers/$userId/discount-policy'));

class DiscountPolicyCard extends ConsumerStatefulWidget {
  final String userId;
  const DiscountPolicyCard({super.key, required this.userId});
  @override
  ConsumerState<DiscountPolicyCard> createState() => _DiscountPolicyCardState();
}

class _DiscountPolicyCardState extends ConsumerState<DiscountPolicyCard> {
  String? _type;                 // null until the person changes it: then the saved value shows
  final _value = TextEditingController();
  bool _filled = false, _touched = false, _saving = false;
  @override void dispose() { _value.dispose(); super.dispose(); }

  Future<void> _save(String type) async {
    setState(() => _saving = true);
    try {
      await ref.read(apiProvider).put('/customers/${widget.userId}/discount-policy', {'type': type, 'value': type == 'NONE' ? '0' : _value.text.trim()});
      ref.invalidate(discountPolicyProvider(widget.userId));
      if (mounted) { setState(() { _type = null; _filled = false; _touched = false; }); notify(context, "The shop's discount policy was saved."); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _saving = false); }
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(discountPolicyProvider(widget.userId));
    return q.when(
      loading: () => const SizedBox.shrink(),
      error: (e, _) => SectionCard(child: ErrorPanel(e, onRetry: () => ref.invalidate(discountPolicyProvider(widget.userId)))),
      data: (d) {
        final saved = d['type'] as String? ?? 'NONE', t = _type ?? saved;
        if (!_filled) { _value.text = saved == 'PERCENT' ? '${d['value']}'.replaceFirst(RegExp(r'\.?0+$'), '') : ''; _filled = true; }
        final err = t == 'PERCENT' ? discountError('PERCENT', _value.text) : null;
        final dirty = _type != null || _touched;
        return SectionCard(
          key: const ValueKey('discount-policy'),
          title: 'Discount policy',
          subtitle: 'Applied automatically when an order for this shop is approved. The administrator can choose No discount for a single bill there.',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (saved == 'FIXED') Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('This shop has an older fixed discount of ${money(d['value'])}. Choose one of the options below to replace it.', style: const TextStyle(color: InaivoColors.inkMuted))),
            ChoiceRow(options: const [('NONE', 'No discount'), ('PERCENT', 'Percent (%)')], value: t, onChanged: (x) { if (!_saving && x != null) setState(() => _type = x); }),
            if (t == 'PERCENT') Padding(padding: const EdgeInsets.only(top: 12), child: DiscountInput(kind: 'PERCENT', controller: _value, gross: null, error: err,
                onTyped: (_) => setState(() => _touched = true), onPicked: (v) => setState(() { _value.text = v; _touched = true; }))),
            const SizedBox(height: 14),
            Align(alignment: Alignment.centerLeft, child: FilledButton(key: const ValueKey('discount-save'), style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: (!dirty || err != null || t == 'FIXED' || _saving) ? null : () => _save(t), child: Text(_saving ? 'Saving…' : 'Save discount policy'))),
          ]),
        );
      },
    );
  }
}
