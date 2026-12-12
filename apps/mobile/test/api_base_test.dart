import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';

// The API a build talks to is chosen in one place. Production (Render) is the default everywhere; only an https API_BASE can redirect a release build.
void main() {
  test('every build defaults to the production API on Render, in Chrome and on a device alike', () {
    expect(chooseApiBase(define: '', release: false, web: true), 'https://inaivo.onrender.com');
    expect(chooseApiBase(define: '', release: false, web: false), 'https://inaivo.onrender.com');
  });
  test('a release build (the APK) talks to production over HTTPS and never to localhost or the emulator alias', () {
    for (final web in [true, false]) {
      final u = chooseApiBase(define: '', release: true, web: web);
      expect(u, 'https://inaivo.onrender.com');
      expect(u, isNot(contains('localhost'))); expect(u, isNot(contains('10.0.2.2')));
    }
  });
  test('a release build ignores any API_BASE that is not https, so it can never fall back to a local server', () {
    for (final d in ['http://localhost:8001', 'http://10.0.2.2:8000', 'http://192.168.1.5:8000', 'localhost:8000', 'ftp://x']) {
      expect(chooseApiBase(define: d, release: true, web: false), 'https://inaivo.onrender.com');
    }
  });
  test('an https API_BASE is honoured in a release build and a trailing slash is dropped', () {
    expect(chooseApiBase(define: 'https://api.example.test/', release: true, web: false), 'https://api.example.test');
  });
  test('a development build may be aimed elsewhere on purpose; blank means production', () {
    expect(chooseApiBase(define: 'http://localhost:5180', release: false, web: true), 'http://localhost:5180');
    expect(chooseApiBase(define: '  ', release: false, web: true), 'https://inaivo.onrender.com');
  });
  test('the default of the test run is the production address (tests never open a network connection through it)', () {
    expect(apiBase, 'https://inaivo.onrender.com');
  });

  group('developerNetworkHint', () {
    test('names the address in a development build aimed somewhere other than production', () {
      final h = developerNetworkHint(base: 'http://localhost:8001', release: false)!;
      expect(h, contains('http://localhost:8001')); expect(h, contains('API_BASE'));
    });
    test('is never shown in a release build or for the production API on the allowed web origin or on a device', () {
      expect(developerNetworkHint(base: 'http://localhost:8001', release: true), isNull);
      expect(developerNetworkHint(base: 'https://inaivo.onrender.com', release: false), isNull);
      expect(developerNetworkHint(base: 'https://inaivo.onrender.com', release: false, webOrigin: kFlutterWebDevOrigin), isNull);
      expect(developerNetworkHint(base: 'https://inaivo.onrender.com', release: true, webOrigin: 'http://localhost:49275'), isNull);
    });
    test('Flutter Web in development on a random localhost port tells the developer how to start it so the browser may call the API', () {
      final h = developerNetworkHint(base: 'https://inaivo.onrender.com', release: false, webOrigin: 'http://localhost:49275')!;
      expect(h, contains('http://localhost:49275')); expect(h, contains('--web-port 5180'));
    });
  });
}
