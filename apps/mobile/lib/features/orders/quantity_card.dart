import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';
import '../catalogue/catalogue_api.dart';
import '../common/qty.dart';

/// One product's quantities, the same on Create Bill and Edit order: who it is, the pack size and stock, the Cases and Loose pieces boxes, and the total in pieces.
class QuantityCard extends StatelessWidget {
  final String id, name; final String? code, imageFileId, note, error;
  final int? perCase, available; final int total;
  final Widget? amount; final Widget child;
  final Key? removeKey; final String removeTip; final VoidCallback onRemove;
  const QuantityCard({super.key, required this.id, required this.name, this.code, this.imageFileId, this.note, this.error, required this.perCase, this.available, required this.total,
    this.amount, required this.child, this.removeKey, required this.removeTip, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5);
    final facts = [if (code != null && code!.isNotEmpty) code!, perCase != null ? '1 case = ${piecesText(perCase!)}' : 'Sold in pieces only'].join(' · ');
    return Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: error != null ? InaivoColors.brick : InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StoredImage(fileId: imageFileId, name: name, size: 48, viewable: false, neutralPlaceholder: true), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(facts, style: muted),
            if (available != null) Text('Available: ${describeQty(available! < 0 ? 0 : available!, perCase)}', key: Key('row-stock-$id'), style: muted),
            if (note != null) Text(note!, style: muted),
          ])),
          if (amount != null) Padding(padding: const EdgeInsets.only(left: 6, top: 2), child: amount),
          IconButton(key: removeKey, tooltip: removeTip, icon: const Icon(Icons.delete_outline, color: InaivoColors.brick), onPressed: onRemove),
        ]),
        const SizedBox(height: 8),
        child,
        const SizedBox(height: 8),
        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [const Icon(Icons.inventory_2_outlined, size: 16, color: InaivoColors.forest), const SizedBox(width: 8),
            Expanded(child: Text('Total quantity: ${piecesText(total)}', key: Key('row-note-$id'), style: const TextStyle(fontWeight: FontWeight.w700, color: InaivoColors.forest)))])),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(error!, key: Key('row-error-$id'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5))),
      ]));
  }
}

/// The product card's one action. It only ever adds: quantities are changed in the Quantities list.
class SelectButton extends StatelessWidget {
  final bool selected; final VoidCallback onSelect; final String? unavailable;
  const SelectButton({super.key, required this.selected, required this.onSelect, this.unavailable});
  @override
  Widget build(BuildContext context) => selected
      ? FilledButton.icon(onPressed: null, style: FilledButton.styleFrom(minimumSize: const Size(0, 44), disabledBackgroundColor: InaivoColors.sunk, disabledForegroundColor: InaivoColors.forest),
          icon: const Icon(Icons.check_circle, size: 18), label: const Text('Selected'))
      : FilledButton(onPressed: unavailable == null ? onSelect : null, style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), child: Text(unavailable ?? 'Select'));
}
