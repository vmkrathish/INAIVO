import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/design/brand.dart';
import 'package:inaivo/features/auth/splash_screen.dart';

/// Opening animation: timing rules for signed-out and signed-in starts, skip, slow network, retry, reduced motion.
class _Auth implements AuthApi {
  AuthUser? user; Object? error; Completer<void>? gate; int restores = 0;
  @override Future<AuthUser?> restore() async { restores++; if (gate != null) await gate!.future; if (error != null) throw error!; return user; }
  @override Future<AuthUser> signIn(String i, String p) async => throw UnimplementedError();
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => true;
}

const _admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '9000000001');

Future<ProviderContainer> _boot(WidgetTester t, _Auth auth, {bool reduced = false}) async {
  final c = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(auth)]);
  addTearDown(c.dispose);
  await t.pumpWidget(UncontrolledProviderScope(container: c, child: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: const MaterialApp(home: SplashScreen()))));
  return c;
}

void main() {
  setUp(() { SessionNotifier.openingHold = Motion.opening; SessionNotifier.now = () => TestWidgetsFlutterBinding.instance.clock.now(); });
  tearDown(() { SessionNotifier.openingHold = Duration.zero; SessionNotifier.now = DateTime.now; });

  testWidgets('signed-out cold start holds the opening for the full sequence, then signs out', (t) async {
    final c = await _boot(t, _Auth());
    await t.pump(const Duration(milliseconds: 1000));
    expect(c.read(sessionProvider).status, SessionStatus.checking);
    expect(find.text(Brand.openingTagline), findsOneWidget);
    await t.pump(const Duration(milliseconds: 700));
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('tap skips the opening straight away', (t) async {
    final c = await _boot(t, _Auth());
    await t.pump(const Duration(milliseconds: 600));
    expect(c.read(sessionProvider).status, SessionStatus.checking);
    await t.tap(find.byType(Scaffold));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('a signed-in start never waits for the opening: ready after the existing 450 ms minimum', (t) async {
    final c = await _boot(t, _Auth()..user = _admin);
    await t.pump(const Duration(milliseconds: 460));
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
  });

  testWidgets('slow network: stays on the opening with "Checking your session", then proceeds as soon as the answer arrives', (t) async {
    final auth = _Auth()..gate = Completer<void>();
    final c = await _boot(t, auth);
    await t.pump(const Duration(seconds: 3));
    expect(c.read(sessionProvider).status, SessionStatus.checking);
    expect(find.text('Checking your session'), findsOneWidget);
    auth.gate!.complete();
    await t.pump(const Duration(milliseconds: 460));
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);   // sequence already over: no extra hold
  });

  testWidgets('a long check says the server is starting, and never navigates before the answer', (t) async {
    final auth = _Auth()..gate = Completer<void>();
    final c = await _boot(t, auth);
    await t.pump(const Duration(seconds: 7));
    expect(find.text('Starting the server. This can take up to a minute.'), findsOneWidget);
    expect(c.read(sessionProvider).status, SessionStatus.checking);
    auth.gate!.complete();
    await t.pump(const Duration(milliseconds: 460));
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('offline keeps the message and Retry, with no opening hold on retry', (t) async {
    final auth = _Auth()..error = const ApiFailure.network();
    final c = await _boot(t, auth);
    await t.pump(const Duration(milliseconds: 600));
    expect(c.read(sessionProvider).status, SessionStatus.offline);
    expect(find.text(kNetworkMessage), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    auth.error = null; auth.user = _admin;
    await t.tap(find.text('Retry'));
    await t.pump(const Duration(milliseconds: 460));
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    expect(auth.restores, 2);
  });

  testWidgets('reduced motion shows the finished frame at once and nothing keeps animating', (t) async {
    await _boot(t, _Auth(), reduced: true);
    await t.pump();
    expect(find.text(Brand.openingTagline), findsOneWidget);
    final op = t.widgetList<FadeTransition>(find.byType(FadeTransition)).map((f) => f.opacity.value);
    expect(op.every((v) => v == 1), isTrue);
    await t.pump(const Duration(milliseconds: 1700));   // let the signed-out hold finish before teardown
  });

  testWidgets('the sign-in tagline is untouched', (t) async {
    expect(Brand.tagline, 'Trade Smarter. Grow Together.');
    expect(Brand.openingTagline, 'Powering Every Move.');
  });
}
