import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/live_providers.dart';

void main() {
  test('a pull waits for the new data, not just the request being sent', () async {
    var calls = 0;
    var gate = Completer<void>();
    final data = FutureProvider.autoDispose<int>((ref) async { final mine = ++calls; if (mine > 1) await gate.future; return mine; });
    final live = LiveProviders();
    final c = ProviderContainer(observers: [live]);
    addTearDown(c.dispose);
    c.listen(data, (_, __) {});
    await c.read(data.future);

    var done = false;
    final pull = live.refresh(c).then((_) => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(done, isFalse);
    gate.complete();
    await pull;
    expect(c.read(data).value, 2);
  });

  test('a pull that cannot reach the server says so', () async {
    var fail = false;
    final data = FutureProvider.autoDispose<int>((ref) async { if (fail) throw StateError('offline'); return 1; });
    final live = LiveProviders();
    final c = ProviderContainer(observers: [live]);
    addTearDown(c.dispose);
    c.listen(data, (_, __) {});
    await c.read(data.future);
    fail = true;
    await expectLater(live.refresh(c), throwsA(isA<RefreshFailed>()));
  });
}
