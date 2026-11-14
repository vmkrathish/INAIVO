import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/identifier.dart';
import 'package:inaivo/features/auth/forgot_password_screen.dart';
import 'package:inaivo/features/auth/sign_in_screen.dart';
import 'package:inaivo/widgets/brand_loader.dart';

class FakeAuth implements AuthApi {
  Object? signInError; int signInCalls = 0; AuthUser? restored; Object? restoreError;
  @override Future<AuthUser> signIn(String i, String p) async { signInCalls++; if (signInError != null) throw signInError!; return const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'); }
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
    expect(validateIdentifier('+91 98658-82977'), isNull);
    expect(validateIdentifier('a@b.co'), isNull);
    expect(validateIdentifier(''), contains('Enter'));
    expect(validateIdentifier('12345'), contains('10-digit'));
    expect(validateIdentifier('a@b'), contains('valid email'));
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
    await t.tap(find.widgetWithText(FilledButton, 'Sign in')); await t.pump();
    expect(find.text('Enter your phone number or email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(fake.signInCalls, 0);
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

  testWidgets('Google button only shows the coming-soon message', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final fake = FakeAuth();
    await t.pumpWidget(host(fake, const SignInScreen())); await t.pumpAndSettle();
    await t.ensureVisible(find.text('Continue with Google'));
    await t.tap(find.text('Continue with Google')); await t.pump();
    expect(find.text('Google sign-in is coming soon.'), findsOneWidget);
    expect(fake.signInCalls, 0);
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
