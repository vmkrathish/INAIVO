import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../data/startup_timing.dart';
import '../../widgets/brand_loader.dart';

/// Start-up screen: shows while the saved session is checked. If the server cannot be reached the saved session is kept and Retry is offered.
/// A sleeping server takes the better part of a minute to start, so a long check says so instead of looking stuck.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});
  static const slowAfter = Duration(seconds: 6);
  static const slowMessage = 'Starting the server. This can take up to a minute.';
  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => startupMark('T1 splash shown'));
    _timer = Timer(SplashScreen.slowAfter, () { if (mounted) setState(() => _slow = true); });
  }

  @override
  void dispose() { _timer?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final offline = ref.watch(sessionProvider).status == SessionStatus.offline;
    final skip = ref.read(sessionProvider.notifier).skipOpening;
    if (!offline) return SplashView(message: _slow ? SplashScreen.slowMessage : 'Checking your session', onSkip: skip);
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
