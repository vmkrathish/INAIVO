import 'dart:async';
import 'package:inaivo/data/auth_repository.dart';

/// Tests run without the 1.6 s opening hold unless a test (splash_test.dart) turns it on.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SessionNotifier.openingHold = Duration.zero;
  await testMain();
}
