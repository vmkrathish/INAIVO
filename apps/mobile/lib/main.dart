import 'data/live_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'data/api_client.dart' show wakeServer;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  wakeServer();
  runApp(ProviderScope(observers: [liveProviders], child: const InaivoApp()));
}
