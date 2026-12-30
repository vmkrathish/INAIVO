import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Pull-to-refresh that really reloads what is on screen. Two kinds of data sit behind a page:
///  * Riverpod providers: remembered here while watched (see [LiveProviders]);
///  * data a screen keeps in its own State (a Future it holds, a paged list): the screen adds [PullRefresh] and says how to reload it.
/// Only what is on screen is reloaded, the old data stays visible until the new data arrives, and a second pull while one is running joins it.
class LiveProviders extends ProviderObserver {
  final Set<AutoDisposeFutureProvider<Object?>> _live = {};
  final Set<Future<void> Function()> _screens = {};
  Future<void>? _running;
  int get count => _live.length + _screens.length;

  @override
  void didAddProvider(ProviderBase<Object?> provider, Object? value, ProviderContainer container) { if (provider is AutoDisposeFutureProvider<Object?>) _live.add(provider); }
  @override
  void didDisposeProvider(ProviderBase<Object?> provider, ProviderContainer container) => _live.remove(provider);

  void addScreen(Future<void> Function() reload) => _screens.add(reload);
  void removeScreen(Future<void> Function() reload) => _screens.remove(reload);

  /// Reloads everything on screen. Throws [RefreshFailed] only when something failed (the rest still reloaded).
  Future<void> refresh(ProviderContainer container) => _running ??= _run(container).whenComplete(() => _running = null);

  Future<void> _run(ProviderContainer container) async {
    final jobs = <Future<Object?>>[];
    var failed = 0;
    Future<Object?> guard(Future<Object?> f) => f.then<Object?>((x) => x, onError: (_) { failed++; return null; });
    for (final p in _live.toList()) {
      // Refresh the provider's FUTURE: refreshing the provider itself only hands back the old value, so nothing would be waited for and a failure would go unnoticed.
      try { jobs.add(guard(container.refresh(p.future))); } on Object { /* disposed meanwhile */ }
    }
    for (final r in _screens.toList()) { jobs.add(guard(Future<Object?>.sync(() async { await r(); return null; }))); }
    await Future.wait(jobs);
    if (failed > 0) throw RefreshFailed(failed);
  }
}

class RefreshFailed implements Exception { final int count; const RefreshFailed(this.count); @override String toString() => 'Could not refresh $count item(s).'; }

final liveProviders = LiveProviders();

/// Pull-to-refresh / manual refresh from any widget. Does nothing when there is no provider scope.
Future<void> refreshScreen(BuildContext context) async {
  final scope = context.getElementForInheritedWidgetOfExactType<UncontrolledProviderScope>();
  if (scope == null) return;
  await liveProviders.refresh((scope.widget as UncontrolledProviderScope).container);
}

/// Add to a State that loads its own data: `class _X extends State<X> with PullRefresh { @override Future<void> onPullRefresh() => ...; }`.
mixin PullRefresh<T extends StatefulWidget> on State<T> {
  /// Reload this screen's data and update the screen. Keep what is shown until the new data is in; throw if it failed.
  Future<void> onPullRefresh();
  Future<void> _pull() => onPullRefresh();
  @override void initState() { super.initState(); liveProviders.addScreen(_pull); }
  @override void dispose() { liveProviders.removeScreen(_pull); super.dispose(); }
}
