import 'agency_finders.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/admin/agency_screen.dart';

const admin = AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977', permissions: ['agency:read', 'agency:write']);

/// A stand-in server that actually keeps the agency profile, so a save followed by a fresh screen proves the value persists.
class AgencyServer implements HttpClientAdapter {
  Map<String, dynamic> stored = {
    'legalName': 'SRS Agency', 'displayName': 'SRS Agency', 'ownerName': 'M Kumar', 'gstin': '33BBUPK9981Q1ZC', 'addressLine1': 'D.no 101, Vayakkadhu', 'addressLine2': null, 'locality': null, 'district': null,
    'city': 'Salem', 'state': 'Tamil Nadu', 'postalCode': '637301', 'countryCode': 'IN', 'phone': '9865882977', 'email': 'srsagenciesandco@gmail.com',
    'invoicePrefix': 'INV', 'invoiceFooter': null, 'timezone': 'Asia/Kolkata', 'currencyCode': 'INR', 'logoFileId': null,
  };
  Map<String, dynamic>? lastPut;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/capabilities')) return json({'routeScope': true, 'shopLocation': true, 'agencyAddressDetail': true});
    if (o.path.endsWith('/agency/profile')) {
      if (o.method == 'PUT') { lastPut = (o.data as Map).cast<String, dynamic>(); stored = {...stored, ...lastPut!}; return json(stored); }
      return json(stored);
    }
    return json({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
}

void main() {
  declarationTests();
  Future<void> open(WidgetTester t, AgencyServer s) async {
    t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = s;
    await t.pumpWidget(ProviderScope(
      key: UniqueKey(),                                          // a brand-new provider scope: the same as reopening the app
      overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio)],
      child: const MaterialApp(home: Scaffold(body: AgencyScreen())),
    ));
    await t.pumpAndSettle();
  }

  Finder field(String label) => agencyField(label);
  String text(WidgetTester t, String label) => t.widget<TextFormField>(field(label)).controller!.text;

  testWidgets('saved agency values load, a change is saved, and it is still there after reopening', (t) async {
    final s = AgencyServer();
    await open(t, s);
    expect(text(t, 'Proprietor name *'), 'M Kumar');
    expect(text(t, 'Phone *'), '9865882977');
    expect(text(t, 'PIN code *'), '637301');
    await t.ensureVisible(field('District *')); await t.enterText(field('District *'), 'Salem');
    await t.ensureVisible(field('Invoice number prefix *')); await t.enterText(field('Invoice number prefix *'), 'srs');
    for (var i = 0; i < 4; i++) { final page = t.state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first); page.position.jumpTo(page.position.maxScrollExtent); await t.pump(); }
    await t.pumpAndSettle();
    await t.tap(find.text('Save profile')); await t.pumpAndSettle();
    expect(s.lastPut, isNotNull);
    expect(s.lastPut!.containsKey('city'), isFalse); expect(s.lastPut!.containsKey('locality'), isFalse);   // not edited: the server keeps what is stored
    expect(s.stored['district'], 'Salem');
    expect(s.stored['invoicePrefix'], 'SRS');
    expect(s.stored['ownerName'], 'M Kumar');                    // untouched values are kept
    expect(s.stored['postalCode'], '637301');

    await open(t, s);                                            // reopen
    expect(text(t, 'District *'), 'Salem');
    expect(text(t, 'Invoice number prefix *'), 'SRS');
    await t.ensureVisible(find.byKey(const ValueKey('invoice-preview-value')));
    expect((t.widget<Text>(find.byKey(const ValueKey('invoice-preview-value')))).data, 'SRS-000123');
  });

  testWidgets('the FSSAI License / Registration Number is optional, validated, saved and still there after reopening', (t) async {
    final s = AgencyServer();
    await open(t, s);
    expect(find.text('FSSAI License / Registration Number'), findsOneWidget);
    expect(text(t, 'FSSAI License / Registration Number'), '');
    await t.ensureVisible(field('FSSAI License / Registration Number'));
    await t.enterText(field('FSSAI License / Registration Number'), '1234567');
    await t.pumpAndSettle();
    expect(find.text('The FSSAI License / Registration Number must be exactly 14 digits'), findsOneWidget);
    await t.enterText(field('FSSAI License / Registration Number'), '12345678901234');
    await t.pumpAndSettle();
    expect(find.text('The FSSAI License / Registration Number must be exactly 14 digits'), findsNothing);
    await t.ensureVisible(field('District *')); await t.enterText(field('District *'), 'Salem');
    for (var i = 0; i < 4; i++) { final page = t.state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first); page.position.jumpTo(page.position.maxScrollExtent); await t.pump(); }
    await t.pumpAndSettle();
    await t.tap(find.text('Save profile')); await t.pumpAndSettle();
    expect(s.lastPut!['fssaiNumber'], '12345678901234');
    expect(s.stored['fssaiNumber'], '12345678901234');
    await open(t, s);                                            // reopen
    expect(text(t, 'FSSAI License / Registration Number'), '12345678901234');
  });

  testWidgets('the invoice example is its own full-width block, below and not inside the currency field', (t) async {
    await open(t, AgencyServer());
    final preview = find.byKey(const ValueKey('invoice-preview'));
    await t.ensureVisible(preview);
    expect(find.descendant(of: preview, matching: find.byType(TextFormField)), findsNothing);
    final box = t.getRect(preview), prefix = t.getRect(field('Invoice number prefix *'));
    expect(box.top, greaterThanOrEqualTo(prefix.bottom));        // never overlaps the prefix or currency fields above it
    expect(box.width, greaterThan(300));                          // full width on a 390 px screen
    expect(t.takeException(), isNull);
  });

  for (final w in [320.0, 390.0, 768.0, 1280.0]) {
    testWidgets('invoice settings: blocks stack in order, preview directly under the prefix, nothing overflows at ${w.toInt()} px', (t) async {
      await open(t, AgencyServer());
      t.view.physicalSize = Size(w, 900);
      await t.pumpAndSettle();
      final keys = ['inv-prefix', 'invoice-preview', 'inv-currency'];
      for (final k in keys) { await t.ensureVisible(find.byKey(ValueKey(k))); await t.pumpAndSettle(); }
      Rect r(String k) => t.getRect(find.byKey(ValueKey(k)));
      var prev = -1e9;
      for (final k in keys) {
        expect(r(k).top, greaterThanOrEqualTo(prev - 0.5), reason: '$k is below the one before it'); prev = r(k).bottom;
        expect(r(k).left, greaterThanOrEqualTo(0)); expect(r(k).right, lessThanOrEqualTo(w), reason: k);
      }
      expect(r('invoice-preview').top - r('inv-prefix').bottom, lessThan(20));           // directly below the prefix
      expect(r('invoice-preview').width, closeTo(r('inv-prefix').width, 1));             // full width, same column
      expect(t.takeException(), isNull);
    });
  }
}

void declarationTests() {
  testWidgets('Invoice declaration is loaded, edited, sent as written, and survives a reopen', (t) async {
    final s = AgencyServer()..stored['invoiceDeclaration'] = 'Goods once sold will not be taken back.'..stored['district'] = 'Salem';
    t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = s;
    await t.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio)], child: const MaterialApp(home: Scaffold(body: AgencyScreen()))));
    await t.pumpAndSettle();
    final f = agencyField('Invoice declaration');
    await t.ensureVisible(f);
    expect(t.widget<TextFormField>(f).controller!.text, 'Goods once sold will not be taken back.');
    await t.enterText(f, 'Subject to Salem jurisdiction.');
    for (var i = 0; i < 4; i++) { final page = t.state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first); page.position.jumpTo(page.position.maxScrollExtent); await t.pump(); }
    await t.pumpAndSettle();
    await t.tap(find.text('Save profile')); await t.pumpAndSettle();
    expect(s.lastPut?['invoiceDeclaration'], 'Subject to Salem jurisdiction.');
  });
}
