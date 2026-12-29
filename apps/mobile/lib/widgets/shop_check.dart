import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/api_client.dart';
import '../design/tokens.g.dart';

/// How two shop names are compared: capitals and extra spaces do not make a new name.
String shopKey(String v) => v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// The small box under a shop name (or phone number) that says, while typing, whether it is already used.
/// Give [shopName] or [phone]. If the server cannot answer, nothing is shown; the server still checks again on save.
class ShopCheckHint extends ConsumerStatefulWidget {
  final String? shopName, phone, userId, requestId; final String action;
  final ValueChanged<String>? onTaken, onUse;
  const ShopCheckHint({super.key, this.shopName, this.phone, this.userId, this.requestId, this.action = 'create', this.onTaken, this.onUse});
  @override ConsumerState<ShopCheckHint> createState() => _ShopCheckState();
}

class _ShopCheckState extends ConsumerState<ShopCheckHint> {
  Timer? _timer; Map<String, dynamic>? _result; String _asked = '';

  String get _value => widget.phone != null ? widget.phone!.trim() : shopKey(widget.shopName ?? '');
  bool get _ready => widget.phone != null ? RegExp(r'^[0-9]{10}$').hasMatch(_value) : _value.length >= 3;

  @override void initState() { super.initState(); _schedule(); }
  @override void didUpdateWidget(ShopCheckHint old) { super.didUpdateWidget(old); _schedule(); }
  @override void dispose() { _timer?.cancel(); super.dispose(); }

  void _schedule() {
    final v = _value;
    if (v == _asked) return;
    _asked = v; _result = null; _timer?.cancel();
    if (_ready) _timer = Timer(const Duration(milliseconds: 400), () => _ask(v));
  }

  Future<void> _ask(String v) async {
    try {
      final r = await ref.read(apiProvider).map('/customers/name-check', query: {
        if (widget.phone != null) 'phone': v else 'shopName': widget.shopName!.trim(),
        if (widget.userId != null) 'userId': widget.userId!, if (widget.requestId != null) 'requestId': widget.requestId!});
      if (!mounted || v != _value || r['nameTaken'] == null) return;
      setState(() => _result = r);
      if (r[widget.phone != null ? 'phoneTaken' : 'nameTaken'] == true) widget.onTaken?.call(v);
    } catch (_) {/* no hint; saving is still checked by the server */}
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    if (r == null || !_ready) return const SizedBox.shrink();
    final phone = widget.phone != null, taken = r[phone ? 'phoneTaken' : 'nameTaken'] == true;
    final color = taken ? InaivoColors.brick : InaivoColors.forest;
    final matches = phone ? const <Map>[] : (r['matches'] as List? ?? const []).cast<Map>();
    final suggestion = r['suggestion'] as String?;
    return Container(key: ValueKey(phone ? 'phone-check' : 'name-check'), width: double.infinity, margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.07), border: Border.all(color: color.withValues(alpha: 0.45)), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(taken ? Icons.error_outline : Icons.check_circle_outline, size: 18, color: color), const SizedBox(width: 6),
          Expanded(child: Text(taken ? (phone ? 'This phone number is already registered.' : 'This shop name already exists.')
              : (phone ? 'Phone number is not used. You can ${widget.action}.' : 'Name is not used. You can ${widget.action}.'), style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13))),
        ]),
        if (matches.isNotEmpty) ...[
          const SizedBox(height: 6), const Text('Existing shops like this:', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
          for (final m in matches) Padding(padding: const EdgeInsets.only(top: 2), child: Text(
            '• ${m['shopName']}${'${m['city'] ?? ''}'.isEmpty ? '' : ' · ${m['city']}'}${m['pending'] == true ? ' (waiting for approval)' : ''}', style: const TextStyle(fontSize: 12.5))),
        ],
        if (taken && suggestion != null && widget.onUse != null) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(key: const ValueKey('use-suggestion'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(120, 40)), onPressed: () => widget.onUse!(suggestion), icon: const Icon(Icons.edit_outlined, size: 18), label: Text('Use "$suggestion"'))),
      ]));
  }
}
