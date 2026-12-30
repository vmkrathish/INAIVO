import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/push.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';

/// GET /notifications: the signed-in person's newest 30, unread first, with the unread count.
final notificationsProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/notifications'));

/// The short chime for a new notification. Android only (see MainActivity); anywhere else it does nothing.
Future<void> playChime() async {
  if (kIsWeb) return;
  try { await const MethodChannel('inaivo/notify').invokeMethod<void>('chime'); } catch (_) {/* no sound is never an error */}
}

/// Where a tapped notification leads.
String notificationPath(Map<String, dynamic> n) => '${n['kind']}'.endsWith('_REQUESTED') ? '/approvals' : pushPath(n);

/// The bell in the top bar: unread count, and it swings and chimes when something new arrives.
class NotificationBell extends ConsumerStatefulWidget {
  const NotificationBell({super.key});
  /// How often the count is re-read while the app is open.
  static const every = Duration(seconds: 60);
  @override
  ConsumerState<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends ConsumerState<NotificationBell> with SingleTickerProviderStateMixin {
  late final _swing = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  Timer? _poll;
  int? _unread;   // the last count seen; null until the first answer, so opening the app is silent

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(NotificationBell.every, (_) => ref.invalidate(notificationsProvider));
  }

  @override
  void dispose() { _poll?.cancel(); _swing.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    ref.listen(notificationsProvider, (_, next) {
      final n = (next.valueOrNull?['unread'] as num?)?.toInt();
      if (n == null || next.isLoading) return;
      if (_unread != null && n > _unread!) { _swing.forward(from: 0); playChime(); }
      _unread = n;
    });
    final unread = (ref.watch(notificationsProvider).valueOrNull?['unread'] as num?)?.toInt() ?? 0;
    return IconButton(
      key: const ValueKey('header-bell'),
      tooltip: unread > 0 ? 'Notifications, $unread new' : 'Notifications',
      constraints: const BoxConstraints(minWidth: 40, minHeight: 44),
      padding: EdgeInsets.zero,
      onPressed: () {
        ref.invalidate(notificationsProvider);
        showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => const NotificationsSheet());
      },
      icon: AnimatedBuilder(
        animation: _swing,
        // a few quick swings that settle, so a new notice is seen even with the sound off
        builder: (_, child) => Transform.rotate(angle: _swing.isAnimating ? .35 * (1 - _swing.value) * ((_swing.value * 12).floor().isEven ? 1 : -1) : 0, child: child),
        child: Badge(isLabelVisible: unread > 0, label: Text(unread > 99 ? '99+' : '$unread'), child: Icon(unread > 0 ? Icons.notifications_active_outlined : Icons.notifications_none, size: 24)),
      ),
    );
  }
}

IconData _icon(String kind) => kind.startsWith('ORDER') ? Icons.shopping_cart_outlined : kind.startsWith('PAYMENT') ? Icons.currency_rupee
    : kind.startsWith('DISPATCH') || kind.startsWith('DELIVERY') ? Icons.local_shipping_outlined : kind.startsWith('DISCOUNT') || kind.startsWith('PRICE') ? Icons.sell_outlined
    : kind.startsWith('QUERY') ? Icons.support_agent : kind.startsWith('PRODUCT') ? Icons.inventory_2_outlined : Icons.notifications_none;

class NotificationsSheet extends ConsumerWidget {
  const NotificationsSheet({super.key});

  Future<void> _delete(BuildContext context, WidgetRef ref, Object? id) async {
    try {
      await ref.read(apiProvider).delete('/notifications/$id');
      ref.invalidate(notificationsProvider);
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Could not delete. Check your connection and try again.')));
    }
  }

  Future<void> _post(BuildContext context, WidgetRef ref, String path) async {
    try {
      await ref.read(apiProvider).post(path);
      ref.invalidate(notificationsProvider);
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Could not mark as read. Check your connection and try again.')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(notificationsProvider);
    final d = data.valueOrNull;
    final items = ((d?['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final unread = (d?['unread'] as num?)?.toInt() ?? 0;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .8),
      child: Column(key: const ValueKey('notifications'), mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 8, 6), child: Row(children: [
          Expanded(child: Text(unread > 0 ? 'Notifications ($unread new)' : 'Notifications', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
          if (unread > 0) TextButton(onPressed: () => _post(context, ref, '/notifications/read-all'), child: const Text('Mark all read')),
        ])),
        const Divider(height: 1),
        if (items.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Text(d != null ? 'You are all caught up. No notifications.' : data.hasError ? 'Could not load notifications. Check your connection.' : 'Loading…', textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.inkMuted)))
        else Flexible(child: ListView.separated(
          shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 10, 12, 14), itemCount: items.length, separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final n = items[i], isNew = n['readAt'] == null;
            return Material(key: ValueKey('notification-${n['id']}'), color: isNew ? InaivoColors.forestTint : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: isNew ? InaivoColors.forest : InaivoColors.line)),
              clipBehavior: Clip.antiAlias, child: InkWell(
              onTap: () async {
                final router = GoRouter.maybeOf(context), path = notificationPath(n), nav = Navigator.of(context);
                if (isNew) await _post(context, ref, '/notifications/${n['id']}/read');
                if (path != '/' && context.mounted) { nav.pop(); router?.go(path); }
              },
              child: Padding(padding: const EdgeInsets.fromLTRB(10, 10, 4, 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CircleAvatar(radius: 16, backgroundColor: isNew ? InaivoColors.forest : InaivoColors.sunk, child: Icon(_icon('${n['kind']}'), size: 17, color: isNew ? Colors.white : InaivoColors.inkMuted)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${n['title']}', style: TextStyle(fontWeight: isNew ? FontWeight.w700 : FontWeight.w600)),
                  if (n['body'] != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('${n['body']}', style: const TextStyle(fontSize: 13))),
                  Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(dateText(n['createdAt'], time: true), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
                    if (isNew) InkWell(onTap: () => _post(context, ref, '/notifications/${n['id']}/read'), child: const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Mark read', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700, fontSize: 12.5)))),
                  ])),
                ])),
                IconButton(key: ValueKey('delete-notification-${n['id']}'), tooltip: 'Delete notification', visualDensity: VisualDensity.compact,
                  onPressed: () => _delete(context, ref, n['id']), icon: const Icon(Icons.delete_outline, size: 20, color: InaivoColors.inkMuted)),
              ])),
            ));
          },
        )),
      ]),
    );
  }
}
