import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/identifier.dart';
import 'package:inaivo/data/password_policy.dart';
import 'package:inaivo/features/auth/password_reset_request_screen.dart';
import 'package:inaivo/features/auth/sign_in_screen.dart';
import 'package:inaivo/widgets/brand_loader.dart';

class FakeAuth implements AuthApi {
  Object? signInError; int signInCalls = 0; AuthUser? restored; Object? restoreError;
  @override Future<AuthUser> signIn(String i, String p) async { signInCalls++; if (signInError != null) throw signInError!; return const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'); }
  @override Future<AuthUser?> restore() async { if (restoreError != null) throw restoreError!; return restored; }
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => true;
}

Widget host(FakeAuth fake, Widget screen) {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => screen),
    GoRoute(path: '/request-password-reset', builder: (_, __) => const PasswordResetRequestScreen()),
  ]);
  return ProviderScope(overrides: [authRepoProvider.overrideWithValue(fake)], child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)));
}

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  test('identifier validation matches the web app', () {
    expect(validateIdentifier('9865882977'), isNull);
    for (final bad in ['+91 98658-82977', '+919865882977', '98658 82977', '98658-82977', '98658829771', '986588297', '98658abcde', '9865882977!']) {
      expect(validateIdentifier(bad), isNotNull, reason: bad);
    }
    expect(validateIdentifier('a@b.co'), isNull);
    expect(validateIdentifier(''), contains('Enter'));
    expect(validateIdentifier('12345'), contains('exactly 10 digits'));
    expect(validateIdentifier('a@b'), contains('valid email'));
  });

  test('password policy: 6 characters, nothing else', () {
    expect(passwordMinMessage, 'Password must contain at least 6 characters.');
    for (final ok in ['srs@2006', 'abcdef', '123456', 'ALLCAPS']) { expect(validateNewPassword(ok), isNull); }
    expect(validateNewPassword('12345'), passwordMinMessage);
    expect(validateNewPassword(''), passwordMinMessage);
  });

  test('wrong password and unreachable server give different messages', () {
    expect(const ApiFailure(FailureKind.unauthorized, 'x').signInMessage, contains('not correct'));
    expect(const ApiFailure.network().signInMessage, kNetworkMessage);
  });

  testWidgets('sign-in: tagline, masked password, eye toggles', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(FakeAuth(), const SignInScreen())); await t.pumpAndSettle();
    expect(find.text('Trade Smarter. Grow Together.'), findsOneWidget);
    bool obscured() => t.widget<EditableText>(find.descendant(of: find.widgetWithText(TextField, 'Password'), matching: find.byType(EditableText))).obscureText;
    expect(obscured(), isTrue);
    await t.tap(find.byKey(const Key('password-toggle'))); await t.pump();
    expect(obscured(), isFalse);
    await t.tap(find.byKey(const Key('password-toggle'))); await t.pump();
    expect(obscured(), isTrue);
  });

  testWidgets('sign-in: validates before calling the server', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final fake = FakeAuth();
    await t.pumpWidget(host(fake, const SignInScreen())); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in')).onPressed, isNull);   // disabled until the phone number is valid
    await t.enterText(find.widgetWithText(TextField, 'Phone number or email'), '98658');
    await t.pump();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in')).onPressed, isNull);
    await t.enterText(find.widgetWithText(TextField, 'Password'), 'secret-x');
    await t.testTextInput.receiveAction(TextInputAction.done); await t.pump();                          // a forced submit is still checked
    expect(find.text('A phone number must be exactly 10 digits'), findsOneWidget);
    expect(fake.signInCalls, 0);
  });

  testWidgets('sign-in: caps digits at ten, explains letters and symbols, enables Sign in only for a valid number', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final fake = FakeAuth();
    await t.pumpWidget(host(fake, const SignInScreen())); await t.pumpAndSettle();
    final id = find.widgetWithText(TextField, 'Phone number or email');
    VoidCallback? press() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in')).onPressed;
    await t.enterText(id, '98658abcde'); await t.pump();
    expect(find.textContaining('digits only'), findsOneWidget);
    expect(press(), isNull);
    await t.enterText(id, '9865882977'); await t.pump();
    await t.enterText(id, '98658829771'); await t.pump();                       // an eleventh digit is not accepted
    expect(t.widget<TextField>(id).controller!.text, '9865882977');
    expect(press(), isNotNull);
    await t.enterText(id, '+919865882977'); await t.pump();
    expect(press(), isNull);
    await t.enterText(id, 'a@b.co'); await t.pump();
    expect(press(), isNotNull);
  });

  testWidgets('sign-in: network failure shows the message and Retry, keeps typed values', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final fake = FakeAuth()..signInError = const ApiFailure.network();
    await t.pumpWidget(host(fake, const SignInScreen())); await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Phone number or email'), '9865882977');
    await t.enterText(find.widgetWithText(TextField, 'Password'), 'secret-x');
    await t.tap(find.widgetWithText(FilledButton, 'Sign in')); await t.pumpAndSettle();
    expect(find.textContaining('Unable to connect to the INAIVO server'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('9865882977'), findsOneWidget);
    fake.signInError = const ApiFailure(FailureKind.unauthorized, 'bad');
    await t.tap(find.text('Retry')); await t.pumpAndSettle();
    expect(find.textContaining('not correct'), findsOneWidget);
    expect(fake.signInCalls, 2);
  });

  DioException http(int status, [Object? data]) => DioException(requestOptions: RequestOptions(path: '/auth/login'), response: Response(requestOptions: RequestOptions(path: '/auth/login'), statusCode: status, data: data));

  test('sign-in failures are told apart: not reached, server error, storage setup, wrong password', () {
    final refused = ApiFailure.from(DioException(requestOptions: RequestOptions(path: '/auth/login'), type: DioExceptionType.connectionError));
    expect(refused.kind, FailureKind.network);                                                                        // connection refused: nothing answered
    expect(refused.signInMessage, startsWith('Unable to connect to the INAIVO server'));
    final server = ApiFailure.from(http(500, {'code': 'INTERNAL', 'message': 'boom'}));
    expect(server.kind, FailureKind.server);                                                                           // the server answered with an error
    expect(server.signInMessage, 'The INAIVO server had a problem. Please try again in a moment.');
    final storage = ApiFailure.from(http(503, {'code': 'STORAGE_NOT_CONFIGURED', 'message': 'File storage is not set up on the INAIVO server yet.'}));
    expect(storage.kind, FailureKind.server);
    expect(storage.signInMessage, contains('File storage is not set up'));                                             // storage setup: the actionable message passes through
    final wrong = ApiFailure.from(http(401, {'code': 'INVALID_CREDENTIALS', 'message': 'Invalid'}));
    expect(wrong.kind, FailureKind.unauthorized);
    expect(wrong.signInMessage, contains('not correct'));                                                              // only a 401 is called a credentials problem
    for (final f in [refused, server, storage]) { expect(f.signInMessage, isNot(contains('not correct'))); }
  });

  testWidgets('sign-in: a server error is not described as a wrong password or as an unreachable server', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final fake = FakeAuth()..signInError = const ApiFailure(FailureKind.server, 'The INAIVO server had a problem. Please try again in a moment.');
    await t.pumpWidget(host(fake, const SignInScreen())); await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Phone number or email'), '9865882977');
    await t.enterText(find.widgetWithText(TextField, 'Password'), 'secret-x');
    await t.tap(find.widgetWithText(FilledButton, 'Sign in')); await t.pumpAndSettle();
    expect(find.textContaining('had a problem'), findsOneWidget);
    expect(find.textContaining('not correct'), findsNothing);
    expect(find.textContaining('Unable to connect'), findsNothing);
  });

  testWidgets('sign-in has no Google option anywhere and offers Request Password Reset instead of Forgot password', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(FakeAuth(), const SignInScreen())); await t.pumpAndSettle();
    expect(find.textContaining('Google', findRichText: true), findsNothing);
    expect(find.textContaining('Continue with'), findsNothing);
    expect(find.text('Forgot password?'), findsNothing);
    expect(find.text('Request Password Reset'), findsOneWidget);
  });

  testWidgets('session: a network failure keeps the session (offline), a null answer signs out', (t) async {
    final c = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(FakeAuth()..restoreError = const ApiFailure.network())]);
    addTearDown(c.dispose);
    c.read(sessionProvider);
    await t.pump(const Duration(milliseconds: 700));
    expect(c.read(sessionProvider).status, SessionStatus.offline);
    final c2 = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(FakeAuth())]); addTearDown(c2.dispose);
    c2.read(sessionProvider);
    await t.pump(const Duration(milliseconds: 700));
    expect(c2.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('brand loader builds with and without reduced motion', (t) async {
    final sem = t.ensureSemantics();
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: BrandLoader(label: 'Loading'))));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Loading' && w.properties.liveRegion == true), findsOneWidget);
    await t.pumpWidget(const MediaQuery(data: MediaQueryData(disableAnimations: true), child: MaterialApp(home: Scaffold(body: BrandLoader()))));
    await t.pumpAndSettle();   // settles: nothing is animating under reduced motion
    sem.dispose();
  });
}
