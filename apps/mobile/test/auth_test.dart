import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/google_identity.dart';
import 'package:inaivo/data/identifier.dart';
import 'package:inaivo/data/password_policy.dart';
import 'package:inaivo/features/auth/forgot_password_screen.dart';
import 'package:inaivo/features/auth/sign_in_screen.dart';
import 'package:inaivo/widgets/brand_loader.dart';

class FakeAuth implements AuthApi {
  Object? signInError; int signInCalls = 0; AuthUser? restored; Object? restoreError;
  @override Future<AuthUser> signIn(String i, String p) async { signInCalls++; if (signInError != null) throw signInError!; return const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'); }
  Object? googleError; int googleCalls = 0; String? googleToken;
  @override Future<AuthUser> signInWithGoogle(String t) async { googleCalls++; googleToken = t; if (googleError != null) throw googleError!; return const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'); }
  @override Future<AuthUser?> restore() async { if (restoreError != null) throw restoreError!; return restored; }
  @override Future<void> signOut() async {}
}

Widget host(FakeAuth fake, Widget screen) {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => screen),
    GoRoute(path: '/forgot-password', builder: (_, __) => const ForgotPasswordScreen()),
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

  Widget googleHost(FakeAuth fake, Future<String> Function() token) {
    final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => const SignInScreen())]);
    return ProviderScope(overrides: [authRepoProvider.overrideWithValue(fake), googleTokenProvider.overrideWithValue(token)],
      child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)));
  }

  Future<void> tapGoogle(WidgetTester t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.ensureVisible(find.text('Continue with Google'));
    await t.tap(find.text('Continue with Google')); await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));   // lets the session check's minimum-splash timer finish
  }

  testWidgets('Google: the Firebase token goes to the INAIVO backend and starts an INAIVO session', (t) async {
    final fake = FakeAuth();
    await t.pumpWidget(googleHost(fake, () async => 'firebase-id-token')); await t.pumpAndSettle();
    await tapGoogle(t);
    expect(fake.googleCalls, 1);
    expect(fake.googleToken, 'firebase-id-token');
    expect(fake.signInCalls, 0);   // password sign-in is a separate path
  });

  testWidgets('Google: a cancelled window is a quiet note, not an error, and calls no server', (t) async {
    final fake = FakeAuth();
    await t.pumpWidget(googleHost(fake, () async => throw const GoogleSignInFailure(GoogleFailureKind.cancelled, 'Google sign-in was cancelled.'))); await t.pumpAndSettle();
    await tapGoogle(t);
    expect(find.text('Google sign-in was cancelled.'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsNothing);
    expect(fake.googleCalls, 0);
  });

  testWidgets('Google: an account that is not an INAIVO user shows the server reason', (t) async {
    final fake = FakeAuth()..googleError = const ApiFailure(FailureKind.other, 'No INAIVO account is registered for this Google email. Ask your administrator to add it.', code: 'GOOGLE_ACCOUNT_NOT_AUTHORIZED');
    await t.pumpWidget(googleHost(fake, () async => 'firebase-id-token')); await t.pumpAndSettle();
    await tapGoogle(t);
    expect(find.textContaining('No INAIVO account is registered'), findsOneWidget);
  });

  testWidgets('Google: a rejected token is not reported as a wrong password; an app without Firebase setup says so', (t) async {
    final fake = FakeAuth()..googleError = const ApiFailure(FailureKind.unauthorized, 'x');
    await t.pumpWidget(googleHost(fake, () async => 'firebase-id-token')); await t.pumpAndSettle();
    await tapGoogle(t);
    expect(find.textContaining('could not be verified'), findsOneWidget);
    expect(find.textContaining('not correct'), findsNothing);
    await t.pumpWidget(googleHost(FakeAuth(), () async => throw const GoogleSignInFailure(GoogleFailureKind.notConfigured, 'Google sign-in is not set up for this app yet.'))); await t.pumpAndSettle();
    await tapGoogle(t);
    expect(find.text('Google sign-in is not set up for this app yet.'), findsOneWidget);
  });

  test('Firebase error codes become plain messages', () {
    expect(mapFirebaseAuthCode('popup-closed-by-user').kind, GoogleFailureKind.cancelled);
    expect(mapFirebaseAuthCode('web-context-canceled').kind, GoogleFailureKind.cancelled);
    expect(mapFirebaseAuthCode('popup-blocked').kind, GoogleFailureKind.popupBlocked);
    expect(mapFirebaseAuthCode('network-request-failed').kind, GoogleFailureKind.network);
    expect(mapFirebaseAuthCode('internal-error').kind, GoogleFailureKind.failed);
  });

  testWidgets('forgot password: validates, then says it is not activated', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(FakeAuth(), const ForgotPasswordScreen())); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Continue')); await t.pump();
    expect(find.text('Enter your phone number or email'), findsOneWidget);
    await t.enterText(find.byType(TextField), '9865882977');
    await t.tap(find.widgetWithText(FilledButton, 'Continue')); await t.pumpAndSettle();
    expect(find.textContaining('not activated yet'), findsOneWidget);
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
