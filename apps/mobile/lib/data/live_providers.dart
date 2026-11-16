import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Remembers which screen-level data providers are being watched right now, so a pull-to-refresh (or a tap on the agency name)
/// re-reads exactly what is on screen and leaves every other module alone. Providers nobody watches are already gone (autoDispose).
class LiveProviders extends ProviderObserver {
  final Set<ProviderBase<Object?>> _live = {};
  int get count => _live.length;

  @override
  void didAddProvider(ProviderBase<Object?> provider, Object? value, ProviderContainer container) { if (provider is AutoDisposeFutureProvider) _live.add(provider); }
  @override
  void didDisposeProvider(ProviderBase<Object?> provider, ProviderContainer container) => _live.remove(provider);

  /// Re-reads every watched provider. The old data stays on screen until the new data arrives; one failure never stops the others.
  Future<void> refresh(ProviderContainer container) async {
    final pending = <Future<Object?>>[];
    for (final p in _live.toList()) {
      try { final v = container.refresh<Object?>(p); if (v is Future) pending.add(v.then<Object?>((x) => x, onError: (_) => null)); } on Object { /* disposed meanwhile */ }
    }
    await Future.wait(pending);
  }
}

final liveProviders = LiveProviders();

/// Pull-to-refresh / manual refresh from any widget: the providers on screen, then done. Does nothing when there is no provider scope.
Future<void> refreshScreen(BuildContext context) async {
  final scope = context.getElementForInheritedWidgetOfExactType<UncontrolledProviderScope>();
  if (scope == null) return;
  await liveProviders.refresh((scope.widget as UncontrolledProviderScope).container);
}
