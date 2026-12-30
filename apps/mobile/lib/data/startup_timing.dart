import 'package:flutter/foundation.dart';

/// Start-up timing marks (T0 launch … T7 dashboard), one structured line each: stage name, milliseconds since launch and since the previous mark.
/// Never carries a token, password, phone or any other value. Printed in debug and profile builds, and in a release build only with --dart-define=PERF_LOG=true.
const _enabled = !kReleaseMode || bool.fromEnvironment('PERF_LOG');
final _clock = Stopwatch();
final _seen = <String>{};
int _last = 0;

void startupBegin() { _clock..reset()..start(); _seen.clear(); _last = 0; startupMark('T0 launch'); }

void startupMark(String stage) {
  if (!_enabled || !_clock.isRunning || !_seen.add(stage)) return;
  final now = _clock.elapsedMilliseconds;
  debugPrint('[startup] stage="$stage" at_ms=$now step_ms=${now - _last}');
  _last = now;
}
