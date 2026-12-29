import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/api_client.dart';
import '../design/tokens.g.dart';

/// How two shop names are compared: capitals and extra spaces do not make a new name.
String shopKey(String v) => v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// The box under a shop name (or phone number) that says, from the first letter or digit, whether it is used and which shops look like it.
/// Give [shopName] or [phone]. If the server cannot answer, nothing is shown; the server still checks again on save.
class ShopCheckHint extends ConsumerStatefulWidget {
  final String? shopName, phone, userId, requestId; final String action;
  final ValueChanged<String>? onTaken, onUse;
  const ShopCheckHint({super.key, this.shopName, this.phone, this.userId, this.requestId, this.action = 'create', this.onTaken, this.onUse});
  @override ConsumerState<ShopCheckHint> createState() => _ShopCheckState();
}

class _ShopCheckState extends ConsumerState<ShopCheckHint> {
  Timer? _timer; Map<String, dynamic>? _result; List<Map> _shops = const []; String _asked = ''; String? _initial; bool _done = false;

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
    _asked = v; _result = null; _shops = const []; _done = false; _timer?.cancel();
    if (_ready) _timer = Timer(const Duration(milliseconds: 350), () => _ask(v));
  }

  Future<void> _ask(String v) async {
    final api = ref.read(apiProvider);
    // exact check (names at any length, phone numbers once all 10 digits are in)
    Map<String, dynamic>? exact;
    if (!_isPhone || _full) {
      try {
        final r = await api.map('/customers/name-check', query: {
          if (_isPhone) 'phone': v else 'shopName': widget.shopName!.trim(),
          if (widget.userId != null) 'userId': widget.userId!, if (widget.requestId != null) 'requestId': widget.requestId!});
        if (r['nameTaken'] != null) exact = r;
      } catch (_) {/* no verdict; saving is still checked by the server */}
    }
    // shops that look like what is typed, from the first character
    var shops = <Map>[];
    try {
      final r = await api.map('/customers', query: {'search': v, 'limit': '50'});
      shops = [for (final c in (r['items'] as List? ?? const []).cast<Map>())
        if (_isPhone ? '${c['phone'] ?? ''}'.startsWith(v) : shopKey('${c['shopName'] ?? ''}').contains(v)) c];
    } catch (_) {/* suggestions are a help only */}
    if (!mounted || v != _value) return;
    setState(() { _result = exact; _shops = shops; _done = true; });
    if (exact?[_isPhone ? 'phoneTaken' : 'nameTaken'] == true) widget.onTaken?.call(v);
  }

  List<Map> get _matches {
    final out = <Map>[], seen = <String>{};
    for (final m in [..._shops, if (!_isPhone) ...(_result?['matches'] as List? ?? const []).cast<Map>()]) {
      final key = shopKey('${m['shopName']}'), own = _initial != null && (_isPhone ? '${m['phone']}' == _initial : key == _initial);
      if (!own && seen.add(key)) out.add(m);
    }
    int rank(Map m) => (_isPhone ? '${m['phone']}' : shopKey('${m['shopName']}')).startsWith(_value) ? 0 : 1;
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
    if (!_ready || !_done) return const SizedBox.shrink();
    final taken = _result?[_isPhone ? 'phoneTaken' : 'nameTaken'] == true, matches = _matches;
    final String? verdict = _result != null
        ? (taken ? (_isPhone ? 'This phone number is already registered.' : 'This shop name already exists.') : (_isPhone ? 'Phone number is not used. You can ${widget.action}.' : 'Name is not used. You can ${widget.action}.'))
        : _isPhone ? (matches.isEmpty ? 'No shop number starts with $_value.' : '${matches.length} shop ${matches.length == 1 ? 'number starts' : 'numbers start'} with $_value.') : null;
    if (verdict == null && matches.isEmpty) return const SizedBox.shrink();
    final color = taken ? InaivoColors.brick : _result != null ? InaivoColors.forest : const Color(0xFF3C5A78);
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
