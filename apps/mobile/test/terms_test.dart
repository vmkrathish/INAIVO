import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/legal/privacy_policy_content.dart';
import 'package:inaivo/features/legal/privacy_policy_screen.dart';
import 'package:inaivo/features/legal/terms_content.dart';
import 'package:inaivo/features/legal/terms_screen.dart';
import 'package:inaivo/routing/router.dart';

class _Auth implements AuthApi {
  int signInCalls = 0; AuthUser? restored;
  @override Future<AuthUser> signIn(String i, String p) async { signInCalls++; return const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'); }
  @override Future<AuthUser?> restore() async => restored;
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => true;
}

bool _onSignIn() => find.byKey(const ValueKey('privacy-policy-link')).evaluate().isNotEmpty;
bool _onLegalPage() => find.byKey(const ValueKey('policy-title')).evaluate().isNotEmpty;
String _path(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.uri.path;

Future<ProviderContainer> _app(WidgetTester t, _Auth auth, {Size size = const Size(1000, 900)}) async {
  t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  final c = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(auth)]);
  addTearDown(c.dispose);
  await t.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(builder: (_, ref, __) => MaterialApp.router(routerConfig: ref.watch(routerProvider)))));
  await t.pumpAndSettle();
  return c;
}

Future<void> _pickLanguage(WidgetTester t, PolicyLanguage l) async {
  await t.tap(find.byKey(const ValueKey('policy-language')));
  await t.pumpAndSettle();
  await t.tap(find.text(policyLanguageNames[l]!).last);
  await t.pumpAndSettle();
}

/// Keyed by language so each pump starts a fresh page (the language lives in the page's state, set once from initialLanguage).
Widget _page(PolicyLanguage l) => MaterialApp(home: TermsScreen(key: ValueKey(l), initialLanguage: l));

/// Every heading, paragraph and bullet of the chosen language is on the page.
void _expectWholeTerms(PolicyLanguage l) {
  final d = termsFor(l);
  expect(find.text(d.title), findsOneWidget);
  expect(find.text(d.back), findsOneWidget);
  expect(find.text(d.lastUpdated, skipOffstage: false), findsOneWidget);
  expect(d.sections, hasLength(16));
  for (final s in d.sections) {
    expect(find.text(s.heading, skipOffstage: false), findsOneWidget, reason: s.heading);
    if (s.intro != null) { for (final para in s.intro!.split('\n\n')) { expect(find.text(para, skipOffstage: false), findsOneWidget, reason: para); } }
    for (final b in s.bullets) { expect(find.text(b, skipOffstage: false), findsOneWidget, reason: b); }
    if (s.outro != null) expect(find.text(s.outro!, skipOffstage: false), findsOneWidget, reason: s.outro);
  }
}

String _all(PolicyLanguage l) => [for (final s in termsFor(l).sections) ...[s.heading, s.intro ?? '', ...s.bullets, s.outro ?? '']].join('\n');

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  test('the three languages carry the same sixteen sections in the same order, with the same number of points', () {
    final en = termsFor(PolicyLanguage.english);
    expect(en.sections.map((s) => s.heading.split('.').first).toList(), [for (var i = 1; i <= 16; i++) '$i']);
    expect(en.sections.map((s) => s.heading.substring(s.heading.indexOf('. ') + 2)).toList(), [
      'Introduction', 'User Accounts and Access', 'User Responsibilities', 'Product and Pricing Information', 'Inventory and Stock Management',
      'Orders, Invoices and Payments', 'Customer and Business Information', 'Location, Delivery and Field Activities', 'Administrative Control and Approvals',
      'Application Availability and Changes', 'Prohibited Activities', 'Suspension and Termination of Access', 'Limitation of Responsibility',
      'Privacy and Data Protection', 'Changes to These Terms', 'Contact Information']);
    for (final l in PolicyLanguage.values) {
      final d = termsFor(l);
      expect(d.sections, hasLength(16), reason: '$l');
      expect(d.sections.map((s) => s.heading.split('.').first).toList(), [for (var i = 1; i <= 16; i++) '$i']);
      expect(d.sections.map((s) => s.bullets.length).toList(), en.sections.map((s) => s.bullets.length).toList(), reason: '$l bullets');
      expect(d.sections.map((s) => s.intro != null).toList(), en.sections.map((s) => s.intro != null).toList(), reason: '$l intros');
      expect(d.sections.map((s) => s.outro != null).toList(), en.sections.map((s) => s.outro != null).toList(), reason: '$l outros');
      expect([d.title, d.back, d.languageLabel, d.lastUpdated].every((x) => x.trim().isNotEmpty), isTrue);
      for (final s in d.sections) { expect(s.heading.trim(), isNotEmpty); }
    }
  });

  test('contact email, organisation and date are the confirmed ones; nothing is invented', () {
    for (final l in PolicyLanguage.values) {
      final contact = termsFor(l).sections.last;
      expect(contact.outro, contains('INAIVO'));
      expect(contact.outro, contains('vmkrathish@gmail.com'));
      expect(contact.outro!.split('\n'), hasLength(2), reason: '$l: organisation and email only');
    }
    expect(termsFor(PolicyLanguage.english).lastUpdated, 'Last updated: 14 December 2026');
    expect(termsFor(PolicyLanguage.tamil).lastUpdated, 'கடைசியாகப் புதுப்பிக்கப்பட்டது: 14 டிசம்பர் 2026');
    expect(termsFor(PolicyLanguage.hindi).lastUpdated, 'अंतिम अपडेट: 14 दिसंबर 2026');
    final everything = [for (final l in PolicyLanguage.values) _all(l)].join('\n');
    final emails = RegExp(r'[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}').allMatches(everything).map((m) => m.group(0)).toSet();
    expect(emails, {'vmkrathish@gmail.com'});
    expect(everything.contains('[') || everything.contains(']'), isFalse, reason: 'no placeholders');
    for (final w in ['governing law', 'jurisdiction', 'refund', 'subscription fee', 'uninterrupted service is guaranteed']) { expect(everything.toLowerCase().contains(w.toLowerCase()), isFalse, reason: w); }
    final en = _all(PolicyLanguage.english);
    expect(en.contains('uninterrupted availability cannot be guaranteed'), isTrue);
    expect(en.contains('To the extent permitted by applicable law'), isTrue);
    expect(en.contains('Nothing in these Terms excludes responsibilities that cannot legally be excluded.'), isTrue);
  });

  testWidgets('sign-in shows Privacy Policy | Terms & Conditions below the Sign in button; each opens its own page and Back returns', (t) async {
    final auth = _Auth();
    final c = await _app(t, auth);
    expect(find.byKey(const ValueKey('privacy-policy-link')), findsOneWidget);
    expect(find.byKey(const ValueKey('terms-link')), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Terms & Conditions'), findsOneWidget);
    final privacy = t.getRect(find.byKey(const ValueKey('privacy-policy-link'))), terms = t.getRect(find.byKey(const ValueKey('terms-link')));
    // The test font is far wider than the real one, so whether the pair fits on one line is checked in a real browser; here only the order and position.
    expect(terms.top >= privacy.top, isTrue, reason: 'Terms & Conditions follows Privacy Policy');
    expect(privacy.top, greaterThan(t.getRect(find.widgetWithText(FilledButton, 'Sign in')).bottom - 1), reason: 'below the Sign in button');

    await t.ensureVisible(find.byKey(const ValueKey('terms-link')));
    await t.tap(find.byKey(const ValueKey('terms-link')));
    await t.pumpAndSettle();
    expect(_path(c), '/terms-and-conditions');
    expect(find.text('TERMS & CONDITIONS'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('policy-back')));
    await t.pumpAndSettle();
    expect(_onSignIn(), isTrue);

    await t.ensureVisible(find.byKey(const ValueKey('privacy-policy-link')));
    await t.tap(find.byKey(const ValueKey('privacy-policy-link')));
    await t.pumpAndSettle();
    expect(_path(c), '/privacy-policy');
    expect(find.text('PRIVACY POLICY'), findsOneWidget, reason: 'the Privacy Policy is unchanged and still its own page');
    expect(auth.signInCalls, 0);
  });

  testWidgets('Last updated sits immediately below the title in every language, on Terms and on the Privacy Policy', (t) async {
    t.view.physicalSize = const Size(1000, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    for (final l in PolicyLanguage.values) {
      await t.pumpWidget(_page(l)); await t.pumpAndSettle();
      final title = t.getRect(find.byKey(const ValueKey('policy-title'))), updated = t.getRect(find.byKey(const ValueKey('policy-updated')));
      expect(find.text(termsFor(l).lastUpdated), findsOneWidget);
      expect(updated.top, greaterThanOrEqualTo(title.bottom), reason: '${l.name}: below the title');
      expect(updated.top - title.bottom, lessThan(24), reason: '${l.name}: immediately below');
      expect(t.getRect(find.text(termsFor(l).sections.first.heading)).top, greaterThan(updated.bottom), reason: '${l.name}: before section 1');
    }
    await t.pumpWidget(const MaterialApp(home: PrivacyPolicyScreen(key: ValueKey('privacy')))); await t.pumpAndSettle();
    final pTitle = t.getRect(find.byKey(const ValueKey('policy-title'))), pUpdated = t.getRect(find.byKey(const ValueKey('policy-updated')));
    expect(pUpdated.top, greaterThanOrEqualTo(pTitle.bottom), reason: 'Privacy Policy: also directly under the title');
    expect(pUpdated.top - pTitle.bottom, lessThan(24));
  });

  testWidgets('system back from Terms returns to sign-in', (t) async {
    final c = await _app(t, _Auth());
    await t.ensureVisible(find.byKey(const ValueKey('terms-link')));
    await t.tap(find.byKey(const ValueKey('terms-link')));
    await t.pumpAndSettle();
    expect(_path(c), '/terms-and-conditions');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(_onLegalPage(), isFalse);
    expect(_path(c), '/sign-in');
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('Terms opens without signing in by its own address, and also while signed in', (t) async {
    final c = await _app(t, _Auth());
    c.read(routerProvider).go('/terms-and-conditions');
    await t.pumpAndSettle();
    expect(_path(c), '/terms-and-conditions');
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
    await t.tap(find.byKey(const ValueKey('policy-back')));
    await t.pumpAndSettle();
    expect(_path(c), '/sign-in');
  });

  testWidgets('a signed-in person can read Terms and is not bounced to the dashboard', (t) async {
    final c = await _app(t, _Auth()..restored = const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'));
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    c.read(routerProvider).go('/terms-and-conditions');
    await t.pumpAndSettle();
    expect(_path(c), '/terms-and-conditions');
    expect(find.text('TERMS & CONDITIONS'), findsOneWidget);
  });

  testWidgets('English is the default; the dropdown lists English, தமிழ், हिन्दी in order; all 16 sections show', (t) async {
    t.view.physicalSize = const Size(1000, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_page(PolicyLanguage.english)); await t.pumpAndSettle();
    expect(find.text('TERMS & CONDITIONS'), findsOneWidget);
    final dd = t.widget<DropdownButton<PolicyLanguage>>(find.byKey(const ValueKey('policy-language')));
    expect(dd.items!.map((i) => (i.child as Text).data).toList(), ['English', 'தமிழ்', 'हिन्दी']);
    _expectWholeTerms(PolicyLanguage.english);
  });

  testWidgets('choosing a language changes the whole page at once and each language shows all 16 sections', (t) async {
    t.view.physicalSize = const Size(1000, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_page(PolicyLanguage.english)); await t.pumpAndSettle();
    for (final l in [PolicyLanguage.tamil, PolicyLanguage.hindi, PolicyLanguage.english, PolicyLanguage.hindi]) {
      await _pickLanguage(t, l);
      _expectWholeTerms(l);
      for (final other in PolicyLanguage.values.where((x) => x != l)) {
        expect(find.text(termsFor(other).title), findsNothing);
        expect(find.text(termsFor(other).sections.first.heading, skipOffstage: false), findsNothing);
      }
    }
  });

  testWidgets('switching language on Terms stays on Terms and signs nobody in', (t) async {
    final auth = _Auth();
    final c = await _app(t, auth);
    c.read(routerProvider).go('/terms-and-conditions');
    await t.pumpAndSettle();
    await _pickLanguage(t, PolicyLanguage.tamil);
    expect(_path(c), '/terms-and-conditions');
    expect(find.text('விதிமுறைகள் மற்றும் நிபந்தனைகள்'), findsOneWidget);
    expect(auth.signInCalls, 0);
  });

  for (final size in const [Size(360, 740), Size(768, 1024), Size(1280, 800)]) {
    testWidgets('layout at ${size.width.toInt()} px: no overflow, same layout as the Privacy Policy', (t) async {
      t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      for (final l in PolicyLanguage.values) {
        await t.pumpWidget(_page(l)); await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '${l.name} at ${size.width}');
        final back = t.getRect(find.byKey(const ValueKey('policy-back'))), title = t.getRect(find.byKey(const ValueKey('policy-title')));
        final dd = t.getRect(find.byKey(const ValueKey('policy-language')));
        expect(back.top, lessThan(title.top));
        expect(dd.top, lessThan(title.top), reason: 'the language selector sits in the top bar, above the title');
        expect(dd.right, lessThanOrEqualTo(size.width));
        expect(dd.right, greaterThan(size.width * .6), reason: 'top-right');
        expect(title.right, lessThanOrEqualTo(size.width));
      }
    });
  }

  testWidgets('sign-in legal links do not overflow on a narrow phone', (t) async {
    await _app(t, _Auth(), size: const Size(320, 640));
    expect(t.takeException(), isNull);
    expect(t.getRect(find.byKey(const ValueKey('terms-link'))).right, lessThanOrEqualTo(320));
  });
}
