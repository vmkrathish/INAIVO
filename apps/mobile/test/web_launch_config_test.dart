import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';

// Flutter Web must always run on the one origin Render's CORS allows. The launcher script, the VS Code launch configuration, the terminal PATH shim
// and the constant the app uses to explain a blocked origin must all name the same port, so a change in one place fails here instead of in the browser.
void main() {
  final root = Directory.current.parent.parent.path; // flutter test runs in apps/mobile
  String read(String rel) => File('$root/$rel').readAsStringSync();
  final port = Uri.parse(kFlutterWebDevOrigin).port;

  test('the launcher script serves on the allowed port and never lets a caller change the port or the API', () {
    final s = read('scripts/flutter_web.sh');
    expect(RegExp(r'^PORT=(\d+)', multiLine: true).firstMatch(s)!.group(1), '$port');
    expect(s, contains('--web-port "\$PORT"'));
    expect(s, contains('--web-port|--web-port=*)'));
    expect(s, contains('--dart-define=API_BASE=*'));
    expect(s, isNot(contains('localhost:8')));
  });

  test('the VS Code Flutter Chrome configuration uses the same port', () {
    final launch = read('.vscode/launch.json');
    final m = RegExp(r'"--web-port",\s*"(\d+)"').firstMatch(launch)!;
    expect(m.group(1), '$port');
    expect(launch, isNot(contains('API_BASE')));
  });

  test('VS Code terminals put the flutter shim first on PATH, and the shim routes web runs through the launcher', () {
    expect(read('.vscode/settings.json'), contains(r'${workspaceFolder}/scripts/bin'));
    final shim = read('scripts/bin/flutter');
    expect(shim, contains('flutter_web.sh'));
    expect(shim, contains('chrome|edge|web-server'));
  });

  test('the documented startup command is the launcher', () {
    expect(read('README.md'), contains('scripts/flutter_web.sh'));
    expect(read('docs/CONNECTION_SETUP.md'), contains('scripts/flutter_web.sh'));
  });
}
