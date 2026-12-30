import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' hide PickedFile;

import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hero.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';

/// Help Desk (a shop) and Query Inbox (office and admin): the same conversations, seen from each side. The server decides who sees what.
final queriesProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/queries'));
final queryProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, id) => ref.watch(apiProvider).map('/queries/$id'));

const kQueryTopics = {'DAMAGED': 'Damaged product', 'CANCEL': 'Cancel order', 'DELIVERY': 'Delivery', 'BILL': 'Bill or payment', 'ORDER': 'Order', 'OTHER': 'Other'};
/// The picture and the question shown for each subject.
const _topicLooks = <String, (IconData, String)>{
  'DAMAGED': (Icons.broken_image_outlined, 'What is damaged, and how many?'),
  'CANCEL': (Icons.cancel_outlined, 'Which order should be cancelled, and why?'),
  'DELIVERY': (Icons.local_shipping_outlined, 'What went wrong with the delivery?'),
  'BILL': (Icons.receipt_long_outlined, 'Which bill or payment, and what is wrong?'),
  'ORDER': (Icons.shopping_bag_outlined, 'What is the problem with your order?'),
  'OTHER': (Icons.chat_bubble_outline, 'How can we help you?'),
};
const kQueryMaxPhotos = 3;
const kQueryPhotoMaxBytes = 5 * 1024 * 1024;

/// A picture from the camera or the gallery, scaled down so it uploads quickly. A provider so tests can replace it.
final queryPhotoPickerProvider = Provider<Future<PickedFile?> Function(bool camera)>((ref) => (camera) async {
  final x = await ImagePicker().pickImage(source: camera ? ImageSource.camera : ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
  if (x == null) return null;
  final bytes = await x.readAsBytes(), mime = sniffMime(bytes) ?? 'application/octet-stream';
  return PickedFile('query-photo.${mime == 'image/png' ? 'png' : mime == 'image/webp' ? 'webp' : 'jpg'}', mime, bytes);
});

const _tone = HeroTone.teal;

Widget _stateTag(String state, bool office) {
  final (label, bg, fg) = switch (state) {
    'NEW' => (office ? 'New' : 'Waiting', const Color(0xFFFBF0D5), const Color(0xFF6B4100)),
    'ANSWERED' => ('Answered', InaivoColors.forestTint, InaivoColors.forest),
    _ => ('Closed', InaivoColors.sunk, InaivoColors.inkMuted),
  };
  return Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
    child: Text(label, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700)));
}

class QueriesScreen extends ConsumerStatefulWidget {
  const QueriesScreen({super.key});
  @override ConsumerState<QueriesScreen> createState() => _QueriesState();
}
class _QueriesState extends ConsumerState<QueriesScreen> {
  String _filter = 'ALL';

  @override
  Widget build(BuildContext context) {
    final office = ref.watch(authUserProvider)?.can('query:manage') == true;
    final q = ref.watch(queriesProvider);
    final title = office ? 'Query Inbox' : 'Help Desk';
    return PageScaffold(
      title: title,
      header: HeroBand(title: title, icon: office ? Icons.inbox_outlined : Icons.support_agent, tone: _tone,
        subtitle: office ? 'Questions and problems sent by shops. Reply here, and close each one when it is solved.' : 'Tell us about a problem. Add a photo, and our office will reply here.',
        actions: [
          if (!office) FilledButton.icon(key: const Key('query-new'), style: heroButton(context, _tone), onPressed: () => context.go('/queries/new'), icon: const Icon(Icons.add, size: 18), label: const Text('New query')),
        ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FilterPills<String>(options: [('ALL', 'All'), ('NEW', office ? 'New' : 'Waiting'), ('ANSWERED', 'Answered'), ('CLOSED', 'Closed')], value: _filter, tone: _tone, onChanged: (v) => setState(() => _filter = v)),
        const SizedBox(height: 14),
        AsyncView<Map<String, dynamic>>(value: q, onRetry: () => ref.invalidate(queriesProvider), builder: (data) {
          final rows = [for (final r in (data['items'] as List? ?? const [])) if (_filter == 'ALL' || r['state'] == _filter) r as Map<String, dynamic>];
          if (rows.isEmpty) return CalmEmpty(title: 'No queries here', body: office ? 'New questions from shops will appear here.' : 'Tap "New query" if something needs our attention.', icon: Icons.support_agent, tone: _tone);
          return Column(children: [for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 12), child: _card(r, office))]);
        }),
      ]),
    );
  }

  Widget _card(Map<String, dynamic> r, bool office) {
    final photos = (r['photoCount'] as num?)?.toInt() ?? 0;
    final product = r['productName'] != null ? ' · ${r['productName']}' : '';
    return Semantics(button: true, child: InkWell(key: ValueKey('query-${r['id']}'), borderRadius: BorderRadius.circular(16), onTap: () => context.go('/queries/${r['id']}'),
      child: AccentCard(accent: r['state'] == 'NEW' ? HeroTone.amber.bright : _tone.bright, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(office ? '${r['shopName'] ?? 'Shop'}' : '${r['subject']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
          _stateTag('${r['state']}', office),
        ]),
        const SizedBox(height: 4),
        Text(office ? '${r['subject']}$product' : '${r['description']}', maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text('${r['number']}${!office ? product : ''} · ${dateText(r['lastAt'], time: true)}${photos > 0 ? ' · $photos photo${photos > 1 ? 's' : ''}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ]))));
  }
}

/// The message box used for a new query and for a reply: words, and up to three photos. Photos are uploaded only when sending.
class _Composer extends ConsumerStatefulWidget {
  final String hint, action; final bool needsWords;
  /// Sends and returns true on success; the box is then cleared.
  final Future<void> Function(String message, List<String> photoIds) onSend;
  /// The new-query page: a numbered heading above the words and above the photos, and larger photo buttons.
  final bool guided;
  const _Composer({required this.hint, required this.action, required this.onSend, this.needsWords = false, this.guided = false});
  @override ConsumerState<_Composer> createState() => _ComposerState();
}
class _ComposerState extends ConsumerState<_Composer> {
  final _text = TextEditingController();
  final List<PickedFile> _photos = [];
  final Map<PickedFile, String> _uploaded = {};   // a retry after a failed send does not upload the same picture again
  bool _busy = false;

  @override void dispose() { _text.dispose(); super.dispose(); }

  Future<void> _pick(bool camera) async {
    final x = await ref.read(queryPhotoPickerProvider)(camera);
    if (x == null || !mounted) return;
    final problem = imageProblem(x, maxBytes: kQueryPhotoMaxBytes);
    if (problem != null) { notify(context, problem, error: true); return; }
    setState(() => _photos.add(x));
  }

  Future<void> _send() async {
    final words = _text.text.trim();
    if (words.isEmpty && (widget.needsWords || _photos.isEmpty)) { notify(context, widget.needsWords ? 'Please write the problem.' : 'Write a message or add a photo.', error: true); return; }
    setState(() => _busy = true);
    try {
      final api = ref.read(apiProvider);
      for (final p in _photos) { _uploaded[p] ??= await uploadFile(api, 'query_photo', p, storage: ref.read(storageDioProvider)); }
      await widget.onSend(words, [for (final p in _photos) _uploaded[p]!]);
      if (mounted) setState(() { _text.clear(); _photos.clear(); _uploaded.clear(); });
    } catch (e) { if (mounted) notify(context, 'Not sent. ${failureText(e)}', error: true); }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    if (widget.guided) const _Step('2', 'Tell us what happened'),
    TextField(key: const Key('query-text'), controller: _text, enabled: !_busy, minLines: widget.guided ? 4 : 2, maxLines: 8, maxLength: 1000, textCapitalization: TextCapitalization.sentences, decoration: InputDecoration(hintText: widget.hint)),
    if (widget.guided) const _Step('3', 'Add photos', note: 'optional, up to $kQueryMaxPhotos'),
    Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final p in _photos) Stack(children: [
        ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(p.bytes, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(width: 64, height: 64, child: Icon(Icons.image_outlined)))),
        Positioned(right: 0, top: 0, child: InkWell(onTap: _busy ? null : () => setState(() => _photos.remove(p)), child: const CircleAvatar(radius: 11, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 14, color: Colors.white)))),
      ]),
      if (_photos.length < kQueryMaxPhotos) ...[
        OutlinedButton.icon(key: const Key('query-camera'), onPressed: _busy ? null : () => _pick(true), style: OutlinedButton.styleFrom(minimumSize: Size(widget.guided ? 132 : 0, widget.guided ? 52 : 44)), icon: const Icon(Icons.photo_camera_outlined, size: 18), label: const Text('Camera')),
        OutlinedButton.icon(key: const Key('query-gallery'), onPressed: _busy ? null : () => _pick(false), style: OutlinedButton.styleFrom(minimumSize: Size(widget.guided ? 132 : 0, widget.guided ? 52 : 44)), icon: const Icon(Icons.photo_library_outlined, size: 18), label: const Text('Gallery')),
      ],
    ]),
    SizedBox(height: widget.guided ? 22 : 12),
    FilledButton.icon(key: const Key('query-send'), style: widget.guided ? FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))) : null, onPressed: _busy ? null : _send, icon: const Icon(Icons.send_outlined, size: 18), label: Text(_busy ? 'Sending…' : widget.action)),
  ]);
}

class NewQueryScreen extends ConsumerStatefulWidget {
  const NewQueryScreen({super.key});
  @override ConsumerState<NewQueryScreen> createState() => _NewQueryState();
}
class _NewQueryState extends ConsumerState<NewQueryScreen> {
  String _topic = 'DAMAGED';

  /// One subject to tap: its picture and name, clearly marked when chosen.
  Widget _subject(String key, String label, double width) {
    final on = _topic == key;
    return SizedBox(width: width, child: Semantics(button: true, selected: on, child: Material(
      color: on ? InaivoColors.forestTint : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? InaivoColors.forest : InaivoColors.line, width: on ? 2 : 1)),
      child: InkWell(key: ValueKey('topic-$key'), borderRadius: BorderRadius.circular(14), onTap: () => setState(() => _topic = key),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12), child: Row(children: [
          Icon(_topicLooks[key]!.$1, size: 22, color: on ? InaivoColors.forest : InaivoColors.inkMuted),
          const SizedBox(width: 8),
          Expanded(child: Text(label, maxLines: 2, style: TextStyle(fontSize: 13.5, height: 1.2, fontWeight: on ? FontWeight.w800 : FontWeight.w600, color: on ? InaivoColors.forest : InaivoColors.ink))),
        ]))))));
  }

  @override
  Widget build(BuildContext context) => PageScaffold(
    title: 'New query',
    refreshable: false,   // a form: nothing to reload, and typing is never lost
    header: const HeroBand(title: 'New query', icon: Icons.support_agent, tone: _tone, subtitle: 'Our office will read it and reply to you.'),
    child: AccentCard(accent: _tone.bright, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _Step('1', 'What is it about?', first: true),
      LayoutBuilder(builder: (context, box) {
        final columns = box.maxWidth >= 560 ? 3 : 2, width = (box.maxWidth - 10 * (columns - 1)) / columns;
        return Wrap(spacing: 10, runSpacing: 10, children: [for (final e in kQueryTopics.entries) _subject(e.key, e.value, width)]);
      }),
      _Composer(hint: _topicLooks[_topic]!.$2, action: 'Send query', needsWords: true, guided: true, onSend: (message, photos) async {
        final made = await ref.read(apiProvider).post('/queries', {'category': _topic, 'message': message, 'photoIds': photos}) as Map<String, dynamic>;
        ref.invalidate(queriesProvider);
        if (context.mounted) { notify(context, 'Your query was sent to the office.'); context.go('/queries/${made['id']}'); }
      }),
    ])),
  );
}

/// A numbered heading on the new-query page.
class _Step extends StatelessWidget {
  final String number, title; final String? note; final bool first;
  const _Step(this.number, this.title, {this.note, this.first = false});
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.only(top: first ? 0 : 20, bottom: 10), child: Row(children: [
    CircleAvatar(radius: 11, backgroundColor: InaivoColors.forest, child: Text(number, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800))),
    const SizedBox(width: 8),
    Flexible(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
    if (note != null) Padding(padding: const EdgeInsets.only(left: 6), child: Text(note!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
  ]));
}

class QueryDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const QueryDetailScreen({super.key, required this.id});
  @override ConsumerState<QueryDetailScreen> createState() => _QueryDetailState();
}
class _QueryDetailState extends ConsumerState<QueryDetailScreen> {
  Timer? _poll;
  bool _closing = false;

  @override void initState() { super.initState(); _poll = Timer.periodic(const Duration(seconds: 30), (_) => ref.invalidate(queryProvider(widget.id))); }
  @override void dispose() { _poll?.cancel(); super.dispose(); }

  void _reload() { ref.invalidate(queryProvider(widget.id)); ref.invalidate(queriesProvider); }

  Future<void> _close() async {
    setState(() => _closing = true);
    try {
      await ref.read(apiProvider).post('/queries/${widget.id}/close');
      _reload();
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _closing = false);
  }

  @override
  Widget build(BuildContext context) {
    final office = ref.watch(authUserProvider)?.can('query:manage') == true;
    final q = ref.watch(queryProvider(widget.id));
    return PageScaffold(
      title: q.valueOrNull?['number'] as String? ?? 'Query',
      child: AsyncView<Map<String, dynamic>>(value: q, onRetry: _reload, builder: (data) {
        final closed = data['state'] == 'CLOSED';
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AccentCard(accent: _tone.bright, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text('${data['subject']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))), _stateTag('${data['state']}', office)]),
            const SizedBox(height: 4),
            Text([if (office) '${data['shopName'] ?? 'Shop'}', if (data['productName'] != null) '${data['productName']}', '${data['number']}'].join(' · '), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          ])),
          const SizedBox(height: 12),
          for (final m in (data['messages'] as List? ?? const [])) _bubble(m as Map<String, dynamic>, office),
          const SizedBox(height: 8),
          if (closed) const CalmEmpty(title: 'This query is closed', body: 'Raise a new query if you still need help.', icon: Icons.task_alt, tone: _tone)
          else ...[
            _Composer(hint: 'Type a reply', action: 'Send reply', onSend: (message, photos) async {
              await ref.read(apiProvider).post('/queries/${widget.id}/messages', {'message': message, 'photoIds': photos});
              _reload();
            }),
            if (office) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(key: const Key('query-close'), onPressed: _closing ? null : _close, icon: const Icon(Icons.task_alt, size: 18), label: const Text('Mark as closed'))),
          ],
        ]);
      }),
    );
  }

  Widget _bubble(Map<String, dynamic> m, bool office) {
    final fromOffice = m['fromOffice'] == true, mine = fromOffice == office;
    final photos = (m['photoIds'] as List? ?? const []).cast<Object>();
    return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: Container(
      constraints: const BoxConstraints(maxWidth: 420), margin: EdgeInsets.fromLTRB(mine ? 40 : 0, 0, mine ? 0 : 40, 10), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: mine ? InaivoColors.forestTint : Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if ('${m['message']}'.isNotEmpty) Text('${m['message']}'),
        if (photos.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 6, children: [for (final p in photos) StoredImage(fileId: '$p', name: 'Photo', size: 96, neutralPlaceholder: true)])),
        const SizedBox(height: 4),
        Text('${fromOffice ? 'Office' : office ? 'Shop' : 'You'} · ${dateText(m['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5)),
      ])));
  }
}
