import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/legal/privacy_policy_content.dart';
import 'package:inaivo/features/legal/privacy_policy_screen.dart';
import 'package:inaivo/routing/router.dart';

class _Auth implements AuthApi {
  int signInCalls = 0; AuthUser? restored;
  @override Future<AuthUser> signIn(String i, String p) async { signInCalls++; return const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'); }
  @override Future<AuthUser?> restore() async => restored;
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => true;
}

/// The page on top of the stack, including one that was pushed (routeInformationProvider only reports replaced locations).
bool _onPolicy() => find.byKey(const ValueKey('policy-title')).evaluate().isNotEmpty;
bool _onSignIn() => find.byKey(const ValueKey('privacy-policy-link')).evaluate().isNotEmpty;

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
Widget _page(PolicyLanguage l) => MaterialApp(home: PrivacyPolicyScreen(key: ValueKey(l), initialLanguage: l));

/// Every heading, paragraph and bullet of the chosen language is on the page (the page is one scrolling column, so off-screen text still exists).
void _expectWholePolicy(PolicyLanguage l) {
  final d = policyFor(l);
  expect(find.text(d.title), findsOneWidget);
  expect(find.text(d.back), findsOneWidget);
  expect(find.text(d.lastUpdated, skipOffstage: false), findsOneWidget);
  for (final s in d.sections) {
    expect(find.text(s.heading, skipOffstage: false), findsOneWidget, reason: s.heading);
    if (s.intro != null) expect(find.text(s.intro!, skipOffstage: false), findsOneWidget, reason: s.intro);
    for (final b in s.bullets) { expect(find.text(b, skipOffstage: false), findsOneWidget, reason: b); }
    if (s.outro != null) expect(find.text(s.outro!, skipOffstage: false), findsOneWidget, reason: s.outro);
  }
}

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  test('the three languages carry the same ten sections, the same number of points, and are never blank', () {
    final en = policyFor(PolicyLanguage.english);
    expect(en.sections, hasLength(10));
    for (final l in PolicyLanguage.values) {
      final d = policyFor(l);
      expect(d.sections.map((s) => s.bullets.length).toList(), en.sections.map((s) => s.bullets.length).toList(), reason: '$l bullets');
      expect(d.sections.map((s) => s.intro != null).toList(), en.sections.map((s) => s.intro != null).toList(), reason: '$l intros');
      expect(d.sections.map((s) => s.outro != null).toList(), en.sections.map((s) => s.outro != null).toList(), reason: '$l outros');
      expect([d.title, d.back, d.languageLabel, d.lastUpdated].every((x) => x.trim().isNotEmpty), isTrue);
      for (final s in d.sections) { expect(s.heading.trim(), isNotEmpty); }
    }
  });

  test('nothing sensitive or unverified is claimed; confirmed organisation details are used; no placeholders or push claims remain', () {
    final everything = [for (final l in PolicyLanguage.values) for (final s in policyFor(l).sections) ...[s.heading, s.intro ?? '', ...s.bullets, s.outro ?? '']].join('\n');
    for (final claim in ['ISO', 'GDPR', 'DPDP', 'SOC 2', '100% secure', 'certified']) { expect(everything.contains(claim), isFalse, reason: claim); }
    final emails = RegExp(r'[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}').allMatches(everything).map((m) => m.group(0)).toSet();
    expect(emails, {'vmkrathish@gmail.com'}, reason: 'only the confirmed privacy email appears');
    expect(RegExp(r'\d{10}').hasMatch(everything), isFalse, reason: 'no phone number is invented');
    expect(everything.contains('[') || everything.contains(']'), isFalse, reason: 'no placeholders remain');
    for (final w in ['Firebase', 'push', 'Push', 'புஷ்', 'पुश', 'notification token', 'Address', 'முகவரி: ', 'पता:']) { expect(everything.contains(w), isFalse, reason: w); }
    for (final l in PolicyLanguage.values) {
      final contact = policyFor(l).sections.last.bullets;
      expect(contact, hasLength(2), reason: '$l contact lines: organisation and email only');
      expect(contact[0].contains('INAIVO'), isTrue);
      expect(contact[1].contains('vmkrathish@gmail.com'), isTrue);
    }
  });

  test('reviewed Tamil and Hindi corrections are in place', () {
    String all(PolicyLanguage l) => [for (final s in policyFor(l).sections) ...[s.heading, s.intro ?? '', ...s.bullets, s.outro ?? '']].join('\n');
    final ta = all(PolicyLanguage.tamil), hi = all(PolicyLanguage.hindi);
    expect(hi.contains('एकतरफ़ा बदला हुआ मान (हैश)'), isTrue);
    expect(hi.contains('एन्क्रिप्टेड मान'), isFalse, reason: 'a hash is not encryption');
    expect(hi.contains('एन्क्रिप्टेड (HTTPS)'), isTrue, reason: 'HTTPS really is encrypted and keeps its wording');
    expect(policyFor(PolicyLanguage.hindi).sections[6].heading, '7. भंडारण, सुरक्षा और डेटा रखने की अवधि');
    expect(ta.contains('விலைப்பட்டிய'), isFalse, reason: 'invoice is இன்வாய்ஸ், not a price list');
    expect(ta.contains('இன்வாய்ஸ்'), isTrue);
    expect(ta.contains('பணிப்பொறுப்பு'), isFalse, reason: 'role is பங்கு');
    expect(ta.contains('பங்கு'), isTrue);
    expect(ta.contains('சட்டப்படி தேவைப்படும் போது தகவல்களைப் பகிர்கிறோம்.'), isTrue);
    expect(ta.contains('பகிரலாம்'), isFalse);
    for (final l in PolicyLanguage.values) { expect(policyFor(l).lastUpdated.contains('14'), isTrue); expect(policyFor(l).lastUpdated.contains('2026'), isTrue); }
  });

  testWidgets('sign-in shows a Privacy Policy link; it opens the page and Back returns to sign-in without signing anyone in', (t) async {
    final auth = _Auth();
    final c = await _app(t, auth);
    expect(_onSignIn(), isTrue);
    expect(find.byKey(const ValueKey('privacy-policy-link')), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('privacy-policy-link')));
    await t.tap(find.byKey(const ValueKey('privacy-policy-link')));
    await t.pumpAndSettle();
    expect(_onPolicy(), isTrue);
    expect(_path(c), '/privacy-policy');
    expect(find.text('PRIVACY POLICY'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('policy-back')));
    await t.pumpAndSettle();
    expect(_onPolicy(), isFalse);
    expect(_onSignIn(), isTrue);
    expect(find.text('Sign in'), findsWidgets);
    expect(auth.signInCalls, 0);
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('the browser / system back button also returns to sign-in', (t) async {
    final c = await _app(t, _Auth());
    await t.ensureVisible(find.byKey(const ValueKey('privacy-policy-link')));
    await t.tap(find.byKey(const ValueKey('privacy-policy-link')));
    await t.pumpAndSettle();
    expect(_onPolicy(), isTrue);
    expect(_path(c), '/privacy-policy');   // the address changes, so the browser's own history works
    await t.binding.handlePopRoute();      // Android back / system back
    await t.pumpAndSettle();
    expect(_onPolicy(), isFalse);
    expect(_onSignIn(), isTrue);
    expect(_path(c), '/sign-in');
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('the policy opens without signing in, even by its own address, and Back then goes to sign-in', (t) async {
    final c = await _app(t, _Auth());
    c.read(routerProvider).go('/privacy-policy');
    await t.pumpAndSettle();
    expect(_path(c), '/privacy-policy');
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
    await t.tap(find.byKey(const ValueKey('policy-back')));
    await t.pumpAndSettle();
    expect(_path(c), '/sign-in');
  });

  testWidgets('a signed-in person can read it too and is not bounced to the dashboard', (t) async {
    final c = await _app(t, _Auth()..restored = const AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977'));
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    c.read(routerProvider).go('/privacy-policy');
    await t.pumpAndSettle();
    expect(_path(c), '/privacy-policy');
    expect(find.text('PRIVACY POLICY'), findsOneWidget);
  });

  testWidgets('English is the default and the dropdown lists English, தமிழ், हिन्दी in that order', (t) async {
    t.view.physicalSize = const Size(1000, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_page(PolicyLanguage.english)); await t.pumpAndSettle();
    expect(find.text('PRIVACY POLICY'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('policy-language')), matching: find.text('English')), findsOneWidget);
    final dd = t.widget<DropdownButton<PolicyLanguage>>(find.byKey(const ValueKey('policy-language')));
    expect(dd.items!.map((i) => i.value).toList(), [PolicyLanguage.english, PolicyLanguage.tamil, PolicyLanguage.hindi]);
    expect(dd.items!.map((i) => (i.child as Text).data).toList(), ['English', 'தமிழ்', 'हिन्दी']);
    _expectWholePolicy(PolicyLanguage.english);
  });

  testWidgets('choosing a language changes the whole policy at once, with the choice shown on the dropdown, and each language shows in full', (t) async {
    t.view.physicalSize = const Size(1000, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_page(PolicyLanguage.english)); await t.pumpAndSettle();
    for (final l in [PolicyLanguage.tamil, PolicyLanguage.hindi, PolicyLanguage.english, PolicyLanguage.hindi]) {
      await _pickLanguage(t, l);
      _expectWholePolicy(l);
      expect(find.descendant(of: find.byKey(const ValueKey('policy-language')), matching: find.text(policyLanguageNames[l]!)), findsOneWidget);
      for (final other in PolicyLanguage.values.where((x) => x != l)) {
        expect(find.text(policyFor(other).title), findsNothing, reason: 'the ${other.name} title is gone once ${l.name} is chosen');
        expect(find.text(policyFor(other).sections.first.heading, skipOffstage: false), findsNothing);
      }
    }
  });

  testWidgets('the language choice does not sign anyone in or leave the page', (t) async {
    final auth = _Auth();
    final c = await _app(t, auth);
    c.read(routerProvider).go('/privacy-policy');
    await t.pumpAndSettle();
    await _pickLanguage(t, PolicyLanguage.tamil);
    expect(_path(c), '/privacy-policy');
    expect(find.text('தனியுரிமைக் கொள்கை'), findsOneWidget);
    expect(auth.signInCalls, 0);
  });

  for (final size in const [Size(360, 740), Size(768, 1024), Size(1280, 800)]) {
    testWidgets('layout at ${size.width.toInt()} px: nothing overflows, Back and the title are on top, the rounded dropdown is top-right', (t) async {
      t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      for (final l in PolicyLanguage.values) {
        await t.pumpWidget(_page(l)); await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '${l.name} at ${size.width}');
        final back = t.getRect(find.byKey(const ValueKey('policy-back'))), title = t.getRect(find.byKey(const ValueKey('policy-title')));
        final dd = t.getRect(find.byKey(const ValueKey('policy-language')));
        expect(back.top, lessThan(title.top));
        expect(dd.top, lessThan(title.top), reason: 'the language selector sits in the top bar, above the title');
        expect(dd.right, greaterThan(size.width * .6), reason: 'top-right');
        final pill = t.widget<Container>(find.ancestor(of: find.byKey(const ValueKey('policy-language')), matching: find.byType(Container)).first);
        expect(((pill.decoration as BoxDecoration).borderRadius as BorderRadius).topLeft.x, greaterThanOrEqualTo(24), reason: 'rounded');
        expect(dd.right, lessThanOrEqualTo(size.width));
        expect(title.right, lessThanOrEqualTo(size.width));
      }
    });
  }

  testWidgets('long text can be scrolled to the end on a phone and the last update line is reachable', (t) async {
    t.view.physicalSize = const Size(360, 740); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_page(PolicyLanguage.hindi)); await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('policy-updated')), 400, scrollable: find.byType(Scrollable).first);
    expect(find.text('अंतिम अपडेट: 14 दिसंबर 2026'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
