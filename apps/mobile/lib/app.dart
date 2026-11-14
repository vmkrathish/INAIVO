import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'design/brand.dart';
import 'design/theme.dart';
import 'routing/router.dart';

class InaivoApp extends ConsumerWidget {
  const InaivoApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'INAIVO',
      debugShowCheckedModeBanner: false,
      theme: inaivoTheme(),
      routerConfig: router,
      builder: (context, child) { precacheImage(const AssetImage(Brand.logoAsset), context); return child ?? const SizedBox.shrink(); },
    );
  }
}
