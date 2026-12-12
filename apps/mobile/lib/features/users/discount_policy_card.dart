import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../widgets/kit.dart';
import '../invoices/invoice_editor_screen.dart' show discountProblem;

/// A shop's standing discount (admin / office staff), the same card as the web user page. The server copies it onto each NEW invoice draft for the shop; the
/// invoice's own discount always wins. Read and saved through GET/PUT /customers/{id}/discount-policy; nothing is stored on the device.
final discountPolicyProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, userId) => ref.watch(apiProvider).map('/customers/$userId/discount-policy'));

class DiscountPolicyCard extends ConsumerStatefulWidget {
  final String userId;
  const DiscountPolicyCard({super.key, required this.userId});
  @override
  ConsumerState<DiscountPolicyCard> createState() => _DiscountPolicyCardState();
}

class _DiscountPolicyCardState extends ConsumerState<DiscountPolicyCard> {
  String? _type;                 // null until the person changes it: then the saved value shows
  String? _value;
  bool _saving = false;

  static const _types = {'NONE': 'No standing discount', 'FIXED': 'Fixed amount (₹)', 'PERCENT': 'Percentage (%)'};
  // The server caps the value at 99,999,999.99; a fixed discount has no bill to compare with here, so only the shape, sign and percentage cap are checked on the device.
  static const _noBill = 9999999999;

  Future<void> _save(String type, String value) async {
    setState(() => _saving = true);
    try {
      await ref.read(apiProvider).put('/customers/${widget.userId}/discount-policy', {'type': type, 'value': type == 'NONE' ? '0' : value.trim()});
      ref.invalidate(discountPolicyProvider(widget.userId));
      if (mounted) { setState(() { _type = null; _value = null; }); notify(context, "The shop's discount policy was saved."); }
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
        final t = _type ?? (d['type'] as String? ?? 'NONE'), v = _value ?? (d['value']?.toString() ?? '');
        final err = discountProblem(t, v, _noBill);
        final dirty = _type != null || _value != null;
        return SectionCard(
          key: const ValueKey('discount-policy'),
          title: 'Discount policy',
          subtitle: 'A standing discount for this shop. It is copied onto each new invoice; you can still change or remove it on any bill, and a discount set on a bill is never overridden.',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('discount-type'), isExpanded: true, initialValue: t, decoration: const InputDecoration(labelText: 'Discount type'),
              items: [for (final e in _types.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
              onChanged: _saving ? null : (x) => setState(() => _type = x),
            ),
            if (t != 'NONE') ...[
              const SizedBox(height: 12),
              TextFormField(
                key: ValueKey('discount-value-$t'), initialValue: v, enabled: !_saving, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
                decoration: InputDecoration(labelText: t == 'PERCENT' ? 'Percentage off (%)' : 'Amount off (₹)', errorText: dirty ? err : null),
                onChanged: (x) => setState(() => _value = x),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(key: const ValueKey('discount-save'), style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: (!dirty || err != null || _saving) ? null : () => _save(t, v), child: Text(_saving ? 'Saving…' : 'Save discount policy')),
          ]),
        );
      },
    );
  }
}
