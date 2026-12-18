import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../design/tokens.g.dart';
import '../../widgets/image_viewer.dart';
import '../catalogue/catalogue_api.dart' show fileUrlProvider, pictureLinksProvider;
import '../../widgets/kit.dart' show initialsOf;

/// Opens the agency logo in a centred preview, the same for every role. It reuses the link the header already holds (nothing is fetched again when it is there).
/// With no logo, or one that cannot be loaded, a plain card with the agency name is shown instead of a broken picture. Back, a tap outside and the close button all close it.
Future<void> showAgencyLogo(BuildContext context, WidgetRef ref, {required String? fileId, required String name}) async {
  if (fileId == null) return _showCard(context, name, 'No logo has been uploaded for this agency yet.');
  String? url = ref.read(pictureLinksProvider).peek(fileId);
  if (url == null) { try { url = await ref.read(fileUrlProvider(fileId).future); } catch (_) { url = null; } }
  if (!context.mounted) return;
  if (url == null) return _showCard(context, name, 'The logo could not be loaded right now. Try again in a moment.');
  return showImageViewer(context, url: url, label: '$name logo');
}

Future<void> _showCard(BuildContext context, String name, String message) => showDialog<void>(context: context, builder: (c) => AlertDialog(
  key: const Key('agency-logo-empty'), scrollable: true, title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
  content: Column(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 84, height: 84, alignment: Alignment.center, decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(20), border: Border.all(color: InaivoColors.forest.withValues(alpha: .3))),
      child: Text(initialsOf(name), style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700, fontSize: 28))),
    const SizedBox(height: 14), Text(message, textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.inkMuted)),
  ]),
  actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))]));
