import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../design/tokens.g.dart';

/// Approval discount entry rules. The server calculates and enforces the discount; this only explains early why a value cannot be used. Mirrors apps/web/src/lib/discount.ts.
const percentPresets = [5, 10, 15, 20, 25];
const fixedAmountPresets = [50, 100, 200, 500, 1000];

/// Fixed presets that fit inside the gross bill.
List<int> fixedPresetsFor(double gross) => [for (final v in fixedAmountPresets) if (v <= gross) v];

/// Why this entry cannot be approved, or null when it can. [gross] is only needed for a fixed amount.
String? discountError(String kind, String raw, {double? gross, String Function(double)? money}) {
  final text = raw.trim(), pct = kind == 'PERCENT';
  if (text.isEmpty) return pct ? 'Enter a discount percentage' : 'Enter a discount amount';
  if (text.startsWith('-')) return 'The discount cannot be negative';
  if (!RegExp(r'^(\d+(\.\d*)?|\.\d+)$').hasMatch(text)) return 'Enter numbers only';
  final parts = text.split('.');
  if (parts.length > 1 && parts[1].length > 2) return 'Use at most 2 decimal places';
  final v = double.parse(text);
  if (v <= 0) return pct ? 'Enter more than 0%' : 'Enter more than ₹0';
  if (pct && v > 100) return 'The discount cannot be more than 100%';
  if (!pct && gross != null && v > gross) return 'The discount cannot be more than the gross bill amount (${money == null ? '₹${gross.toStringAsFixed(2)}' : money(gross)})';
  return null;
}

/// Refuses the keystroke or paste that would make the entry larger than [max], negative, not a number, or finer than 2 decimals.
class DiscountLimit extends TextInputFormatter {
  final double max;
  const DiscountLimit(this.max);
  static final _shape = RegExp(r'^\d*(\.\d{0,2})?$');
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      _shape.hasMatch(newValue.text) && (double.tryParse(newValue.text) ?? 0) <= max ? newValue : oldValue;
}

/// One discount entry: quick-pick buttons above a manual field with its unit. A button is highlighted only while the field holds exactly that value.
class DiscountInput extends StatelessWidget {
  final String kind; final TextEditingController controller; final double? gross; final String? error; final ValueChanged<String> onTyped, onPicked;
  const DiscountInput({super.key, required this.kind, required this.controller, required this.gross, required this.error, required this.onTyped, required this.onPicked});

  @override
  Widget build(BuildContext context) {
    final pct = kind == 'PERCENT', text = controller.text.trim();
    final presets = pct ? percentPresets : gross == null ? const <int>[] : fixedPresetsFor(gross!);
    String label(int v) => pct ? '$v%' : '₹${v >= 1000 ? '${v ~/ 1000},${(v % 1000).toString().padLeft(3, '0')}' : v}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text.rich(TextSpan(text: pct ? 'Discount percentage' : 'Discount amount', style: const TextStyle(fontWeight: FontWeight.w600), children: const [TextSpan(text: ' *', style: TextStyle(color: InaivoColors.brick))])),
      if (presets.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final v in presets) ChoiceChip(key: Key('discount-preset-$v'), label: Text(label(v)), selected: error == null && double.tryParse(text) == v, showCheckmark: false,
            selectedColor: InaivoColors.forest, backgroundColor: Colors.white, labelStyle: TextStyle(fontWeight: FontWeight.w700, color: error == null && double.tryParse(text) == v ? Colors.white : null),
            materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => onPicked('$v')),
      ])),
      const SizedBox(height: 8),
      TextField(key: const Key('approve-discount-value'), controller: controller, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [DiscountLimit(pct ? 100 : gross ?? 99999999.99)], onChanged: onTyped,
          decoration: InputDecoration(hintText: pct ? 'Enter percentage' : 'Enter discount amount', errorText: text.isEmpty ? null : error, errorMaxLines: 3,
              helperText: text.isEmpty ? error : null, border: const OutlineInputBorder(), isDense: true,
              suffixIcon: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Text(pct ? '%' : '₹', style: const TextStyle(color: InaivoColors.inkMuted, fontWeight: FontWeight.w700))),
              suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0))),
    ]);
  }
}
