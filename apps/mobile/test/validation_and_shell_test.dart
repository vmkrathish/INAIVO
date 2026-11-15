import 'agency_finders.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/capabilities.dart';
import 'package:inaivo/data/validators.dart';
import 'package:inaivo/features/admin/agency_screen.dart';
import 'package:inaivo/features/shell/app_shell.dart';
import 'package:inaivo/features/shell/back_handler.dart';

const admin = AuthUser(id: '1', fullName: 'Scratch Admin', role: 'ADMIN', phone: '9100000001',
  permissions: ['agency:write', 'product:write', 'user:read']);

class _Recorder implements HttpClientAdapter {
  final writes = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method != 'GET') writes.add(o);
    return ResponseBody.fromString(jsonEncode({'ok': true}), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override void close({bool force = false}) {}
}

void main() {
  group('Rules', () {
    test('phone must be exactly 10 digits', () {
      expect(Rules.phone('9876543210'), isNull);
      expect(Rules.phone(' 9876543210 '), isNull);
      for (final bad in ['', '   ', '987654321', '98765432101', '98765abcde', '+919876543210', '98765 43210']) {
        expect(Rules.phone(bad), isNotNull, reason: bad);
      }
      expect(Rules.optionalPhone(''), isNull);
      expect(Rules.optionalPhone('12345'), Rules.phoneMessage);
    });
    test('email syntax', () {
      expect(Rules.optionalEmail(''), isNull);
      expect(Rules.optionalEmail('a@b.in'), isNull);
      for (final bad in ['abc', 'a@b', 'a@@b.in', 'a b@c.in', '@b.in']) { expect(Rules.optionalEmail(bad), Rules.emailMessage, reason: bad); }
    });
    test('GSTIN format, case-insensitive', () {
      expect(Rules.optionalGstin(''), isNull);
      expect(Rules.optionalGstin('33ABCDE1234F1Z5'), isNull);
      expect(Rules.optionalGstin('33abcde1234f1z5'), isNull);
      for (final bad in ['33ABCDE1234F1Z', '33ABCDE1234F1X5', 'ABCDE1234F1Z5', '33ABCDE1234F0Z5']) { expect(Rules.optionalGstin(bad), Rules.gstinMessage, reason: bad); }
    });
    test('PIN must be exactly 6 digits', () {
      expect(Rules.pin('600001'), isNull);
      for (final bad in ['', '60001', '6000011', '60000a']) { expect(Rules.pin(bad), isNotNull, reason: bad); }
      expect(Rules.optionalPin('  '), isNull);
      expect(Rules.optionalPin('123'), Rules.pinMessage);
    });
    test('required text rejects whitespace-only', () => expect(Rules.required('   ', 'Enter a name'), 'Enter a name'));
    test('numbers respect their range', () {
      expect(Rules.number('5', label: 'quantity', min: 1, max: 10, whole: true), isNull);
      expect(Rules.number('0', label: 'quantity', min: 1, whole: true), isNotNull);
      expect(Rules.number('11', label: 'quantity', min: 1, max: 10, whole: true), isNotNull);
      expect(Rules.number('2.5', label: 'quantity', whole: true), isNotNull);
      expect(Rules.number('abc', label: 'price'), isNotNull);
      expect(Rules.number('', label: 'price'), 'Enter price');
    });
    test('invoice prefix rules and example', () {
      expect(Rules.invoicePrefix('SRS'), isNull);
      expect(Rules.invoicePrefix('SRS/24-25'), isNull);
      for (final bad in ['', '  ', '-X', 'AB CD', 'ABCDEFGHIJK', 'A#']) { expect(Rules.invoicePrefix(bad), isNotNull, reason: bad); }
      expect(Rules.invoiceExample('INV'), 'INV-000123');
      expect(Rules.invoiceExample('srs'), 'SRS-000123');
      expect(Rules.invoiceExample(''), '…-000123');
    });
  });

  group('NavHistory and ExitGuard', () {
    test('back returns to the previous screen and keeps earlier history', () {
      final h = NavHistory()..visit('/')..visit('/products')..visit('/products/1');
      expect(h.back(), '/products');
      expect(h.back(), '/');
      expect(h.back(), isNull);
    });
    test('second press inside the window exits; after it expires the next press asks again', () {
      final g = ExitGuard(window: const Duration(seconds: 3));
      final t0 = DateTime(2026, 1, 1, 12);
      expect(g.press(t0), isFalse);
      expect(g.press(t0.add(const Duration(seconds: 1))), isTrue);
      expect(g.press(t0.add(const Duration(seconds: 10))), isFalse);
      expect(g.press(t0.add(const Duration(seconds: 20))), isFalse);   // expired, asks again
    });
  });

  group('Agency profile screen', () {
    Future<_Recorder> open(WidgetTester t, {Map<String, dynamic>? profile, bool detail = true, Size size = const Size(390, 844)}) async {
      t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      final rec = _Recorder();
      final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = rec;
      await t.pumpWidget(ProviderScope(
        overrides: [
          authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio),
          agencyProvider.overrideWith((ref) async => profile ?? {'displayName': 'SRS Agency', 'legalName': 'SRS Agency', 'invoicePrefix': 'INV', 'countryCode': 'IN', 'taxEnabled': true, 'addressLine1': '1 Main Road', 'city': 'Chennai', 'state': 'Tamil Nadu'}),
          capabilitiesProvider.overrideWith((ref) async => Capabilities(agencyAddressDetail: detail)),
        ],
        child: const MaterialApp(home: Scaffold(body: AgencyScreen())),
      ));
      await t.pumpAndSettle();
      return rec;
    }

    Finder field(String label) => agencyField(label);

    testWidgets('shows every agency field', (t) async {
      await open(t);
      for (final l in ['Agency name *', 'Proprietor name *', 'GSTIN *', 'Phone *', 'Email *', 'Address line 1 *', 'Address line 2', 'District *', 'State *', 'PIN code *']) {
        await t.ensureVisible(field(l));
        expect(field(l), findsOneWidget, reason: l);
      }
      expect(find.textContaining('Country'), findsWidgets);
    });

    testWidgets('invoice example follows the prefix as it is typed', (t) async {
      await open(t);
      final prefix = field('Invoice number prefix *');
      await t.ensureVisible(prefix);
      String shown() => (t.widget<Text>(find.byKey(const ValueKey('invoice-preview-value')))).data!;
      expect(shown(), 'INV-000123');
      await t.enterText(prefix, 'srs'); await t.pump();
      expect(shown(), 'SRS-000123');
      await t.enterText(prefix, ''); await t.pump();
      expect(shown(), '…-000123');
      await t.enterText(prefix, 'ab/9'); await t.pump();
      expect(shown(), 'AB/9-000123');
      expect(find.textContaining('not an issued invoice'), findsOneWidget);
    });

    testWidgets('invalid phone, email, GSTIN and PIN block saving and show field errors', (t) async {
      final rec = await open(t);
      Future<void> type(String label, String v) async { await t.ensureVisible(field(label)); await t.enterText(field(label), v); await t.pump(); }
      await type('Phone *', '12345'); await type('Email *', 'nope'); await type('GSTIN *', '33ABC'); await type('PIN code *', '123');
      await t.ensureVisible(find.text('Save profile'));
      await t.tap(find.text('Save profile')); await t.pumpAndSettle();
      expect(find.text(Rules.phoneMessage), findsOneWidget);
      expect(find.text(Rules.emailMessage), findsOneWidget);
      expect(find.text(Rules.gstinMessage), findsOneWidget);
      expect(find.text(Rules.pinMessage), findsOneWidget);
      expect(rec.writes, isEmpty);
      // what was typed is kept
      expect(t.widget<TextFormField>(field('Phone *')).controller!.text, '12345');
    });

    testWidgets('phone field accepts digits only, at most 10', (t) async {
      await open(t);
      await t.ensureVisible(field('Phone *'));
      await t.enterText(field('Phone *'), '98a76-54321 0999');
      expect(t.widget<TextFormField>(field('Phone *')).controller!.text, '9876543210');
    });

    testWidgets('blank agency name is refused', (t) async {
      final rec = await open(t);
      await t.enterText(field('Agency name *'), '   '); await t.pump();
      await t.ensureVisible(find.text('Save profile'));
      await t.tap(find.text('Save profile')); await t.pumpAndSettle();
      expect(find.text('Enter the agency name'), findsOneWidget);
      expect(rec.writes, isEmpty);
    });

    testWidgets('a valid form saves the entered values; blank optional fields are sent as null', (t) async {
      final rec = await open(t);
      Future<void> type(String label, String v) async { await t.ensureVisible(field(label)); await t.enterText(field(label), v); await t.pump(); }
      await type('Proprietor name *', 'M Kumar'); await type('Email *', 'a@b.in'); await type('District *', 'Salem');
      await type('Phone *', '9876543210'); await type('GSTIN *', '33abcde1234f1z5'); await type('PIN code *', '600001');
      await t.ensureVisible(find.text('Save profile'));
      await t.tap(find.text('Save profile')); await t.pumpAndSettle();
      expect(rec.writes, hasLength(1));
      final body = (rec.writes.single.data as Map).cast<String, dynamic>();
      expect(body['gstin'], '33ABCDE1234F1Z5');
      expect(body['phone'], '9876543210');
      expect(body['postalCode'], '600001');
      expect(body.containsKey('locality'), isFalse); expect(body.containsKey('city'), isFalse);
      expect(body['district'], 'Salem'); expect(body['addressLine2'], isNull); expect(body['invoiceFooter'], isNull);
      expect(body['email'], 'a@b.in');
      expect(body['invoicePrefix'], 'INV');
    });

    testWidgets('district is disabled when the server cannot store it', (t) async {
      await open(t, detail: false);
      await t.ensureVisible(field('District *'));
      expect(find.text('Village / locality'), findsNothing); expect(find.text('City'), findsNothing);
      expect(t.widget<TextFormField>(field('District *')).enabled, isFalse);
    });

    testWidgets('no horizontal overflow at phone, tablet and desktop widths', (t) async {
      for (final s in const [Size(360, 740), Size(800, 1100), Size(1366, 900)]) {
        await open(t, size: s);
        expect(t.takeException(), isNull, reason: '$s');
      }
    });
  });

  group('Shell: header and Android Back', () {
    Widget shellApp({required List<String> exits, double topInset = 0}) {
      Widget page(String t) => Center(child: Text('PAGE $t'));
      final router = GoRouter(routes: [ShellRoute(
        builder: (c, s, child) => AppShell(location: s.uri.path, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, __) => Builder(builder: (c) => Column(children: [page('home'), TextButton(onPressed: () => c.go('/products'), child: const Text('to products'))]))),
          GoRoute(path: '/products', builder: (_, __) => Builder(builder: (c) => Column(children: [page('products'), TextButton(onPressed: () => c.go('/products/new'), child: const Text('to form'))]))),
          GoRoute(path: '/products/new', builder: (_, __) => page('form')),
        ],
      )]);
      return ProviderScope(
        overrides: [
          authUserProvider.overrideWithValue(admin),
          agencyProvider.overrideWith((ref) async => {'displayName': 'SRS Agency'}),
          approvalsProvider.overrideWith((ref) async => {'total': 0}),
          exitAppProvider.overrideWithValue(() => exits.add('exit')),
        ],
        child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)),
      );
    }

    testWidgets('header content sits below the status bar inset and shows title, agency and avatar', (t) async {
      t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      t.view.padding = const FakeViewPadding(top: 44); addTearDown(t.view.resetPadding);
      t.view.viewPadding = const FakeViewPadding(top: 44); addTearDown(t.view.resetViewPadding);
      await t.pumpWidget(shellApp(exits: []));
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byTooltip('Open navigation')).dy, greaterThanOrEqualTo(44));
      expect(t.getTopLeft(find.text('Dashboard')).dy, greaterThanOrEqualTo(44));
      expect(find.text('SRS Agency'), findsOneWidget);
      expect(find.text('SA'), findsWidgets);                      // avatars
      expect(t.takeException(), isNull);
    });

    testWidgets('Back on an inner page returns to the previous page and never exits', (t) async {
      final exits = <String>[];
      t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(shellApp(exits: exits)); await t.pumpAndSettle();
      await t.tap(find.text('to products')); await t.pumpAndSettle();
      await t.tap(find.text('to form')); await t.pumpAndSettle();
      expect(find.text('PAGE form'), findsOneWidget);
      await t.binding.handlePopRoute(); await t.pumpAndSettle();
      expect(find.text('PAGE products'), findsOneWidget);
      await t.binding.handlePopRoute(); await t.pumpAndSettle();
      expect(find.text('PAGE home'), findsOneWidget);
      expect(find.byKey(const ValueKey('exit-prompt')), findsNothing);
      expect(exits, isEmpty);
    });

    testWidgets('on the dashboard the first Back asks, the second exits', (t) async {
      final exits = <String>[];
      t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(shellApp(exits: exits)); await t.pumpAndSettle();
      await t.binding.handlePopRoute(); await t.pump();
      expect(find.text('Do you want to exit INAIVO? Press back again to exit.'), findsOneWidget);
      expect(exits, isEmpty);
      await t.binding.handlePopRoute(); await t.pumpAndSettle();
      expect(exits, ['exit']);
      expect(find.byKey(const ValueKey('exit-prompt')), findsNothing);
    });

    testWidgets('after the interval the prompt goes away and the next Back asks again', (t) async {
      final exits = <String>[];
      t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(shellApp(exits: exits)); await t.pumpAndSettle();
      await t.binding.handlePopRoute(); await t.pump();
      expect(find.byKey(const ValueKey('exit-prompt')), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      expect(find.byKey(const ValueKey('exit-prompt')), findsNothing);
      await t.binding.handlePopRoute(); await t.pump();
      expect(find.byKey(const ValueKey('exit-prompt')), findsOneWidget);
      expect(exits, isEmpty);
    });

    testWidgets('choosing Stay keeps the user in the app', (t) async {
      final exits = <String>[];
      t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(shellApp(exits: exits)); await t.pumpAndSettle();
      await t.binding.handlePopRoute(); await t.pump();
      await t.tap(find.text('Stay in INAIVO')); await t.pump();
      expect(find.byKey(const ValueKey('exit-prompt')), findsNothing);
      await t.binding.handlePopRoute(); await t.pump();      // asks again rather than exiting
      expect(exits, isEmpty);
      await t.pump(const Duration(seconds: 4));
    });
  });
}
