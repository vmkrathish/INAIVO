import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../widgets/brand_loader.dart';

/// Start-up screen: shows while the saved session is checked. If the server cannot be reached the saved session is kept and Retry is offered.
class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(sessionProvider).status == SessionStatus.offline;
    final skip = ref.read(sessionProvider.notifier).skipOpening;
    if (!offline) return SplashView(message: 'Checking your session', onSkip: skip);
    return SplashView(
      onSkip: skip,
      message: kNetworkMessage,
      action: FilledButton.icon(
        onPressed: () => ref.read(sessionProvider.notifier).restore(),
        icon: const Icon(Icons.refresh, size: 18), label: const Text('Retry'),
        style: FilledButton.styleFrom(minimumSize: const Size(140, 44)),
      ),
    );
  }
}
