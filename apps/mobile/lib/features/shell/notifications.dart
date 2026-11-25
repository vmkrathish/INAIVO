import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';

/// GET /notifications: approval notices for the signed-in person. Refreshed by the dashboard's own pull-to-refresh and polling.
final notificationsProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/notifications'));

/// New requests for an administrator, decisions for the requester. Hidden when there is nothing to show.
class NotificationsCard extends ConsumerWidget {
  const NotificationsCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(notificationsProvider).valueOrNull;
    final items = ((d?['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
    if (items.isEmpty) return const SizedBox.shrink();
    final unread = (d?['unread'] as num?)?.toInt() ?? 0;
    return Padding(padding: const EdgeInsets.only(bottom: 16), child: SectionCard(title: unread > 0 ? 'Notifications ($unread new)' : 'Notifications', subtitle: 'Product and price approval updates', child: Column(key: const ValueKey('notifications'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (unread > 0) Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () async { await ref.read(apiProvider).post('/notifications/read-all'); ref.invalidate(notificationsProvider); }, child: const Text('Mark all read'))),
      for (final n in items.take(6)) Container(padding: const EdgeInsets.symmetric(vertical: 8), width: double.infinity,
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: InaivoColors.line))),
        child: Opacity(opacity: n['readAt'] == null ? 1 : 0.65, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${n['title']}', style: const TextStyle(fontWeight: FontWeight.w600)),
          if (n['body'] != null) Text('${n['body']}', style: const TextStyle(fontSize: 13)),
          Text(dateText(n['createdAt'], time: true), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        ]))),
    ])));
  }
}
