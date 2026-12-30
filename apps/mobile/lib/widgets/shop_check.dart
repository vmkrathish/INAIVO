import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/api_client.dart';
import '../design/tokens.g.dart';

/// How two shop names are compared: capitals and extra spaces do not make a new name.
String shopKey(String v) => v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Every shop this user can see, read once when a form opens so that suggestions appear the moment a letter is typed.
final shopDirectoryProvider = FutureProvider.autoDispose<List<Map>>((ref) async {
  final api = ref.read(apiProvider), out = <Map>[];
  for (var offset = 0; offset < 5000; offset += 100) {
    final r = await api.map('/customers', query: {'limit': '100', 'offset': '$offset'});
    final page = (r['items'] as List? ?? const []).cast<Map>();
    out.addAll(page);
    if (page.length < 100) break;
  }
  return out;
});

/// The box under a shop name (or phone number) that says, from the first letter or digit, whether it is used and which shops look like it.
/// Give [shopName] or [phone]. If the server cannot answer, nothing is shown; the server still checks again on save.
class ShopCheckHint extends ConsumerStatefulWidget {
  final String? shopName, phone, userId, requestId; final String action;
  final ValueChanged<String>? onTaken, onUse;
  const ShopCheckHint({super.key, this.shopName, this.phone, this.userId, this.requestId, this.action = 'create', this.onTaken, this.onUse});
  @override ConsumerState<ShopCheckHint> createState() => _ShopCheckState();
}

class _ShopCheckState extends ConsumerState<ShopCheckHint> {
  Timer? _timer; Map<String, dynamic>? _result; String _asked = '', _told = ''; String? _initial;

  bool get _isPhone => widget.phone != null;
  String get _value => _isPhone ? widget.phone!.trim() : shopKey(widget.shopName ?? '');
  bool get _ready => _value.isNotEmpty;
  bool get _full => _isPhone && RegExp(r'^[0-9]{10}$').hasMatch(_value);

  @override void initState() { super.initState(); _schedule(); }
  @override void didUpdateWidget(ShopCheckHint old) { super.didUpdateWidget(old); _schedule(); }
  @override void dispose() { _timer?.cancel(); super.dispose(); }

  void _schedule() {
    final v = _value;
    if (widget.userId != null && v.isNotEmpty) _initial ??= v;
    if (v == _asked) return;
    _asked = v; _result = null; _timer?.cancel();
    // the server is the final word (it also knows staff numbers and waiting requests); the list on screen does not wait for it
    if (_ready && (!_isPhone || _full)) _timer = Timer(const Duration(milliseconds: 120), () => _ask(v));
  }

  Future<void> _ask(String v) async {
    try {
      final r = await ref.read(apiProvider).map('/customers/name-check', query: {
        if (_isPhone) 'phone': v else 'shopName': widget.shopName!.trim(),
        if (widget.userId != null) 'userId': widget.userId!, if (widget.requestId != null) 'requestId': widget.requestId!});
      if (!mounted || v != _value || r['nameTaken'] == null) return;
      setState(() => _result = r);
    } catch (_) {/* no verdict; saving is still checked by the server */}
  }

  String _keyOf(Map m) => _isPhone ? '${m['phone'] ?? ''}' : shopKey('${m['shopName'] ?? ''}');

  List<Map> _matches(List<Map> shops) {
    final out = <Map>[], seen = <String>{};
    for (final m in [
      for (final c in shops) if (_isPhone ? _keyOf(c).startsWith(_value) : _keyOf(c).contains(_value)) c,
      if (!_isPhone) ...(_result?['matches'] as List? ?? const []).cast<Map>(),
    ]) {
      final own = _initial != null && _keyOf(m) == _initial;
      if (!own && seen.add(shopKey('${m['shopName']}'))) out.add(m);
    }
    int rank(Map m) => _keyOf(m) == _value ? 0 : _keyOf(m).startsWith(_value) ? 1 : 2;
    out.sort((a, b) { final r = rank(a) - rank(b); return r != 0 ? r : '${a['shopName']}'.compareTo('${b['shopName']}'); });
    return out;
  }

  /// The typed part in bold colour, so it is clear why a shop is listed.
  Widget _marked(String text, {required TextStyle style}) {
    final at = text.toLowerCase().indexOf(_value);
    if (at < 0) return Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    return Text.rich(TextSpan(style: style, children: [TextSpan(text: text.substring(0, at)), TextSpan(text: text.substring(at, at + _value.length), style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w900, backgroundColor: Color(0xFFE3F0DA))), TextSpan(text: text.substring(at + _value.length))]), maxLines: 1, overflow: TextOverflow.ellipsis);
  }

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopDirectoryProvider).valueOrNull;   // watched even while the field is empty, so it is ready before typing starts
    if (!_ready) return const SizedBox.shrink();
    final matches = _matches(shops ?? const []);
    final taken = _result?[_isPhone ? 'phoneTaken' : 'nameTaken'] == true || ((!_isPhone || _full) && matches.any((m) => _keyOf(m) == _value));
    if (taken && _told != _value) {
      final v = _value; _told = v;
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) widget.onTaken?.call(v); });
    }
    final String? verdict = taken ? (_isPhone ? 'This phone number is already registered.' : 'This shop name already exists.')
        : _result != null ? (_isPhone ? 'Phone number is not used. You can ${widget.action}.' : 'Name is not used. You can ${widget.action}.')
        : !_isPhone || shops == null ? null : (matches.isEmpty ? 'No shop number starts with $_value.' : '${matches.length} shop ${matches.length == 1 ? 'number starts' : 'numbers start'} with $_value.');
    if (verdict == null && matches.isEmpty) return const SizedBox.shrink();
    final color = taken ? InaivoColors.brick : _result != null || matches.isNotEmpty && !_isPhone ? InaivoColors.forest : const Color(0xFF3C5A78);
    final suggestion = _result?['suggestion'] as String?;
    return Container(key: ValueKey(_isPhone ? 'phone-check' : 'name-check'), width: double.infinity, margin: const EdgeInsets.only(top: 6), clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: color.withValues(alpha: 0.4)), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (verdict != null) Container(color: color.withValues(alpha: 0.09), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Row(children: [
          Icon(taken ? Icons.error : _result != null ? Icons.check_circle : Icons.search, size: 18, color: color), const SizedBox(width: 8),
          Expanded(child: Text(verdict, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13))),
        ])),
        if (matches.isNotEmpty) ...[
          const Padding(padding: EdgeInsets.fromLTRB(12, 8, 12, 0), child: Text('SIMILAR SHOPS', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: .8))),
          for (final (x, m) in matches.take(5).indexed) Container(padding: const EdgeInsets.symmetric(vertical: 7), margin: const EdgeInsets.symmetric(horizontal: 12), decoration: BoxDecoration(border: x == 0 ? null : const Border(top: BorderSide(color: InaivoColors.line))), child: Row(children: [
            const Icon(Icons.storefront_outlined, size: 18, color: InaivoColors.inkMuted), const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _isPhone ? Text('${m['shopName']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis) : _marked('${m['shopName']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: InaivoColors.ink)),
              if (_isPhone) _marked('${m['phone']}', style: const TextStyle(fontSize: 12.5, color: InaivoColors.ink)),
              if ('${m['city'] ?? ''}'.isNotEmpty || m['pending'] == true) Text(['${m['city'] ?? ''}', if (m['pending'] == true) 'waiting for approval'].where((e) => e.isNotEmpty).join(' · '), style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
            ])),
          ])),
          if (matches.length > 5) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Text('+ ${matches.length - 5} more. Type more to narrow.', style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted))),
        ],
        if (taken && suggestion != null && widget.onUse != null) Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 10), child: OutlinedButton.icon(key: const ValueKey('use-suggestion'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(120, 40)), onPressed: () => widget.onUse!(suggestion), icon: const Icon(Icons.edit_outlined, size: 18), label: Text('Use "$suggestion"'))),
      ]));
  }
}
