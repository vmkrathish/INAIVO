import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hero.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../../data/auth_repository.dart';
import 'data_reset_card.dart';

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// An icon and colour for each settings group, chosen from its name.
(IconData, HeroTone) _look(String group) {
  final g = group.toLowerCase();
  if (g.contains('remind')) return (Icons.notifications_active_outlined, HeroTone.amber);
  if (g.contains('deliver') || g.contains('dispatch')) return (Icons.local_shipping_outlined, HeroTone.green);
  if (g.contains('pay') || g.contains('money') || g.contains('credit')) return (Icons.payments_outlined, HeroTone.blue);
  if (g.contains('stock') || g.contains('invent')) return (Icons.inventory_2_outlined, HeroTone.teal);
  return (Icons.tune, HeroTone.teal);
}

/// Operational settings: the administrator edits, office staff read. Saving steers what happens next; it never rewrites past records.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override ConsumerState<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<SettingsScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final d = await ref.read(apiProvider).map('/settings');   // changes not yet saved stay as they are
    if (mounted) setState(() { _data = d; _loading = false; _error = null; });
  }

  Json? _data; Object? _error; bool _loading = true, _saving = false;
  final Map<String, dynamic> _draft = {};
  final _reason = TextEditingController();
  final Map<String, TextEditingController> _text = {};

  @override void initState() { super.initState(); _load(); }
  @override void dispose() { _reason.dispose(); for (final c in _text.values) { c.dispose(); } super.dispose(); }

  Future<void> _load() async {
    try { final d = await ref.read(apiProvider).map('/settings'); if (mounted) setState(() { _data = d; _loading = false; _error = null; _draft.clear(); }); }
    catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }

  dynamic _saved(Json it) => it['value'];
  dynamic _val(Json it) => _draft.containsKey(it['key']) ? _draft[it['key']] : _saved(it);
  void _set(Json it, dynamic v) => setState(() {
    if ('${_saved(it)}' == '$v') { _draft.remove(it['key']); } else { _draft['${it['key']}'] = v; }
  });
  TextEditingController _ctl(Json it) => _text.putIfAbsent('${it['key']}', () => TextEditingController(text: '${_val(it) ?? ''}'));

  Future<void> _save() async {
    setState(() => _saving = true);
    Json? out;
    final ok = await runAction(context, () async { out = Map<String, dynamic>.from(await ref.read(apiProvider).put('/settings', {'values': Map<String, dynamic>.of(_draft), 'reason': _reason.text.trim().isEmpty ? null : _reason.text.trim()}) as Map); },
      success: 'Settings saved');
    if (!mounted) return;
    setState(() { _saving = false; if (ok && out != null) { _data = out; _draft.clear(); _reason.clear(); for (final c in _text.values) { c.dispose(); } _text.clear(); } });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const PageScaffold(title: 'Settings', child: LoadingPanel());
    if (_error != null || _data == null) return PageScaffold(title: 'Settings', child: ErrorPanel(_error ?? 'Not found', onRetry: () { setState(() => _loading = true); _load(); }));
    final d = _data!, edit = d['canEdit'] == true, items = rows(d['items']), groups = (d['groups'] as List).map((e) => '$e').toList();
    return PopScope(canPop: _draft.isEmpty, onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      final leave = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('Discard unsaved changes?'), content: Text('${_draft.length} change${_draft.length == 1 ? '' : 's'} have not been saved.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard'))]));
      if (leave == true && mounted) { setState(_draft.clear); if (context.mounted) Navigator.of(context).maybePop(); }
    }, child: PageScaffold(title: 'Settings',
      header: HeroBand(title: 'Settings', icon: Icons.settings_outlined, tone: HeroTone.teal,
        subtitle: edit ? 'How deliveries, reminders and notifications behave. Changes apply from now on; past records are never rewritten.' : 'How deliveries, reminders and notifications behave.',
        actions: [if (edit) FilledButton.icon(style: heroButton(context, HeroTone.teal), onPressed: _draft.isEmpty || _saving ? null : _save, icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined, size: 18), label: Text(_draft.isEmpty ? 'Save changes' : 'Save changes (${_draft.length})'))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (edit && _draft.isNotEmpty) Container(key: const Key('unsaved'), margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: InaivoColors.inkMuted), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [Expanded(child: Text('You have ${_draft.length} unsaved change${_draft.length == 1 ? '' : 's'}.', style: const TextStyle(fontWeight: FontWeight.w600))),
            TextButton(onPressed: () => setState(() { _draft.clear(); _reason.clear(); for (final c in _text.values) { c.dispose(); } _text.clear(); }), child: const Text('Discard changes'))])),
        if (!edit) Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: InaivoColors.forest), borderRadius: BorderRadius.circular(10)),
          child: const Text('You can see the settings but only the administrator can change them.', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600))),
        for (final g in groups) Padding(padding: const EdgeInsets.only(bottom: 14), child: Container(
          width: double.infinity, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: InaivoColors.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(color: _look(g).$2.tint, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), child: Row(children: [
              Container(width: 36, height: 36, decoration: BoxDecoration(color: _look(g).$2.deep, borderRadius: BorderRadius.circular(11)), child: Icon(_look(g).$1, size: 20, color: Colors.white)),
              const SizedBox(width: 10),
              Expanded(child: Text(g, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _look(g).$2.deep))),
            ])),
            Padding(padding: const EdgeInsets.fromLTRB(12, 2, 12, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final it in items.where((i) => i['group'] == g)) _row(it, edit),
            ])),
          ]))),
        if (edit && _draft.isNotEmpty) Card(child: Padding(padding: const EdgeInsets.all(14), child: TextField(key: const Key('reason'), controller: _reason, maxLength: 300,
          decoration: const InputDecoration(labelText: 'Reason for the change (optional, kept in the audit record)')))),
        if (ref.watch(authUserProvider)?.role == 'ADMIN') const DataResetCard(),
      ])));
  }

  Widget _row(Json it, bool edit) {
    final key = '${it['key']}', kind = '${it['kind']}', v = _val(it), dirty = _draft.containsKey(key);
    Widget control;
    switch (kind) {
      case 'bool':
        control = SwitchListTile(key: Key('set-$key'), contentPadding: EdgeInsets.zero, activeThumbColor: Colors.white, activeTrackColor: InaivoColors.forest, value: v == true, onChanged: edit ? (x) => _set(it, x) : null, title: Text(v == true ? 'On' : 'Off'));
      case 'days':
        final cur = (v as List).map((e) => (e as num).toInt()).toList();
        control = Wrap(spacing: 6, runSpacing: 6, children: [for (var i = 0; i < 7; i++) FilterChip(key: Key('$key-${_days[i]}'), label: Text(_days[i]), selected: cur.contains(i + 1), showCheckmark: false,
          selectedColor: InaivoColors.forest, backgroundColor: Colors.white, side: BorderSide(color: cur.contains(i + 1) ? InaivoColors.forest : InaivoColors.line), shape: const StadiumBorder(),
          labelStyle: TextStyle(fontWeight: FontWeight.w700, color: cur.contains(i + 1) ? Colors.white : InaivoColors.inkMuted),
          onSelected: edit ? (on) => _set(it, (on ? [...cur, i + 1] : cur.where((x) => x != i + 1).toList())..sort()) : null)]);
      case 'time':
        void step(int by) {
          final m = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(_ctl(it).text) ?? RegExp(r'^(\d\d):(\d\d)$').firstMatch('${it['default'] ?? '00:00'}');
          final at = m == null ? 0 : int.parse(m[1]!) * 60 + int.parse(m[2]!);
          final t = (at + by) % 1440;   // round the clock: 23:30 up is 00:00
          final next = '${(t ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
          _ctl(it).text = next; _set(it, next);
        }
        control = Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 140, child: TextField(key: Key('set-$key'), controller: _ctl(it), enabled: edit, keyboardType: TextInputType.datetime, decoration: const InputDecoration(hintText: 'HH:MM'),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9:]')), LengthLimitingTextInputFormatter(5)], onChanged: (x) => _set(it, x))),
          if (edit) ...[
            const SizedBox(width: 8),
            IconButton.outlined(key: Key('down-$key'), tooltip: '30 minutes earlier', onPressed: () => step(-30), icon: const Icon(Icons.keyboard_arrow_down)),
            const SizedBox(width: 4),
            IconButton.outlined(key: Key('up-$key'), tooltip: '30 minutes later', onPressed: () => step(30), icon: const Icon(Icons.keyboard_arrow_up)),
          ],
        ]);
      case 'readonly':
        control = Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('$v', key: Key('set-$key'), style: const TextStyle(fontWeight: FontWeight.w600)));
      case 'tz':
        control = ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: TextField(key: Key('set-$key'), controller: _ctl(it), enabled: edit, onChanged: (x) => _set(it, x.trim())));
      case 'int' when key == 'inventory.low_stock_cases' && it['min'] != null && it['max'] != null:
        final lo = (it['min'] as num).toInt(), hi = (it['max'] as num).toInt(), cur = v is num ? v.toInt() : null;   // a short fixed range: a selector, whole cases only
        control = ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: DropdownButtonFormField<int>(key: Key('set-$key'), initialValue: cur != null && cur >= lo && cur <= hi ? cur : null, isExpanded: true,
          items: [for (var i = lo; i <= hi; i++) DropdownMenuItem(value: i, child: Text('$i cases'))], onChanged: edit ? (x) { if (x != null) _set(it, x); } : null));
      default:
        control = ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160), child: TextField(key: Key('set-$key'), controller: _ctl(it), enabled: edit, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (x) { if (x.trim().isEmpty) { _set(it, null); return; } final p = num.tryParse(x); if (p != null) { _set(it, kind == 'int' ? p.toInt() : p); } }));   // an emptied box is sent as null, which the server rejects with its own message, as on the web
    }
    final range = it['min'] != null && it['max'] != null ? ' (${it['min']}–${it['max']})' : '';
    return Padding(padding: const EdgeInsets.only(top: 10), child: Container(
      width: double.infinity, padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: dirty ? InaivoColors.forestTint : const Color(0xFFFAF9F5), borderRadius: BorderRadius.circular(14), border: Border.all(color: dirty ? InaivoColors.forest : InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Flexible(child: Text('${it['label']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))), if (it['applied'] == false) const Padding(padding: EdgeInsets.only(left: 8), child: StatusChip('Not applied yet', tone: Tone.neutral)), if (it['proposed'] == true) const Padding(padding: EdgeInsets.only(left: 8), child: StatusChip('Proposed - not confirmed', tone: Tone.wait))]),
        const SizedBox(height: 2),
        Text('${it['help']}$range', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5, height: 1.35)),
        const SizedBox(height: 8),
        Material(type: MaterialType.transparency, child: control),
      ])));
  }
}
