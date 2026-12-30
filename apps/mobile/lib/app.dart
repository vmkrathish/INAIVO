import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'design/brand.dart';
import 'design/theme.dart';
import 'features/shell/push_gate.dart';
import 'routing/router.dart';
import 'widgets/app_zoom.dart';

class InaivoApp extends ConsumerWidget {
  const InaivoApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'INAIVO',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(dragDevices: PointerDeviceKind.values.toSet()),   // pull down also works with a mouse (web)
      theme: inaivoTheme(),
      routerConfig: router,
      scaffoldMessengerKey: pushMessengerKey,
      builder: (context, child) { precacheImage(const AssetImage(Brand.logoAsset), context); return PushGate(child: AppZoom(child: child ?? const SizedBox.shrink())); },
    );
  }
}
