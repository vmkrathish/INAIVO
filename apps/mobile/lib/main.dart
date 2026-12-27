import 'data/live_providers.dart';
import 'data/push.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'data/api_client.dart' show wakeServer;
import 'data/startup_timing.dart';

void main() {
  startupBegin();
  WidgetsFlutterBinding.ensureInitialized();
  wakeServer();
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;   // push is Android only for now
  runApp(ProviderScope(observers: [liveProviders], overrides: [if (android) pushProvider.overrideWithValue(FirebasePush())], child: const InaivoApp()));
}
