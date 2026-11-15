import 'agency_finders.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/validators.dart';
import 'package:inaivo/features/admin/agency_screen.dart';

const admin = AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977', permissions: ['agency:read', 'agency:write']);

/// The complete data path: stored record -> API response -> form -> input -> PUT body -> stored record -> reopened form. The server keeps its own record
/// and every request, so each step is observed. [knowsDistrict] = false behaves like an older server that ignores District.
class DataFlowServer implements HttpClientAdapter {
  bool knowsDistrict = true, capabilities = true, asCard = false; int? failWith;
  final requests = <RequestOptions>[];
  Map<String, dynamic> stored = {
    'legalName': '', 'displayName': 'SRS Agency', 'ownerName': 'M Kumar', 'gstin': '33BBUPK9981Q1ZC', 'addressLine1': 'Vayakkadhu, Mavelipalayam, Sankagiri', 'addressLine2': null, 'locality': null, 'district': 'Salem',
    'city': 'Sankari', 'state': 'Tamil Nadu', 'postalCode': '637301', 'countryCode': 'IN', 'phone': '9865882977', 'email': 'srsagenciesandco@gmail.com',
    'invoicePrefix': 'INV', 'invoiceFooter': null, 'upiId': 'kumarsrs2977@oksbi', 'upiPayeeName': 'Kumar', 'timezone': 'Asia/Kolkata', 'currencyCode': 'INR', 'taxEnabled': true, 'logoFileId': null,
  };
  List<RequestOptions> get puts => requests.where((r) => r.method == 'PUT' && r.path.endsWith('/agency/profile')).toList();
  Map<String, dynamic> body(RequestOptions r) => (r.data as Map).cast<String, dynamic>();

  /// What office staff, salesmen and customers are served: business identity only (no prefix, footer, tax switch), but with the UPI id.
  Map<String, dynamic> card() => {'displayName': stored['displayName'], 'ownerName': stored['ownerName'], 'gstin': stored['gstin'], 'upiId': stored['upiId'], 'upiPayeeName': stored['upiPayeeName'], 'phone': stored['phone'], 'email': stored['email'], 'addressBlock': 'Vayakkadhu, Sankagiri'};
  Map<String, dynamic> view() => asCard ? card() : knowsDistrict ? stored : (Map<String, dynamic>.from(stored)..remove('district')..remove('locality'));

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? b, Future<void>? cancel) async {
    requests.add(o);
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/capabilities')) return capabilities ? json({'routeScope': true, 'shopLocation': true, 'agencyAddressDetail': true}) : json({'code': 'NOT_FOUND', 'message': 'Not found'}, 404);
    if (o.path.endsWith('/agency/profile')) {
      if (o.method == 'PUT') {
        if (failWith != null) return json({'code': 'BOOM', 'message': 'The server had a problem'}, failWith!);
        final sent = body(o); final rest = Map<String, dynamic>.from(sent)..remove('city')..remove('locality')..remove('district');
        stored = {...stored, ...rest, if (knowsDistrict) 'district': sent['district']};
        return json(view());
      }
      return json(view());
    }
    return json({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
}

void main() {
  Future<void> open(WidgetTester t, DataFlowServer s, {AuthUser user = admin}) async {
    t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = s;
    await t.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [authUserProvider.overrideWithValue(user), dioProvider.overrideWithValue(dio)],
      child: const MaterialApp(home: Scaffold(body: AgencyScreen()))));   // a brand-new scope each time = reopening the app
    await t.pumpAndSettle();
  }

  Finder field(String label) => agencyField(label);
  String text(WidgetTester t, String label) => t.widget<TextFormField>(field(label)).controller!.text;
  Future<void> type(WidgetTester t, String label, String v) async { await t.ensureVisible(field(label)); await t.enterText(field(label), v); await t.pump(); }
  Future<void> save(WidgetTester t) async {
    for (var i = 0; i < 4; i++) { final page = t.state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first); page.position.jumpTo(page.position.maxScrollExtent); await t.pump(); }
    await t.pumpAndSettle(); await t.tap(find.text('Save profile')); await t.pumpAndSettle();
  }

  testWidgets('hydrates every saved value, including District, from the API response', (t) async {
    await open(t, DataFlowServer());
    expect(text(t, 'District *'), 'Salem');
    expect(text(t, 'Agency name *'), 'SRS Agency'); expect(text(t, 'Proprietor name *'), 'M Kumar'); expect(text(t, 'GSTIN *'), '33BBUPK9981Q1ZC');
    expect(text(t, 'Phone *'), '9865882977'); expect(text(t, 'Email *'), 'srsagenciesandco@gmail.com');
    expect(text(t, 'Address line 1 *'), 'Vayakkadhu, Mavelipalayam, Sankagiri'); expect(text(t, 'Address line 2'), '');
    expect(text(t, 'State *'), 'Tamil Nadu'); expect(text(t, 'PIN code *'), '637301');
    expect(text(t, 'Invoice number prefix *'), 'INV'); expect(text(t, 'Invoice footer'), '');
    await t.ensureVisible(find.byKey(const ValueKey('invoice-preview-value')));
    expect(t.widget<Text>(find.byKey(const ValueKey('invoice-preview-value'))).data, 'INV-000123');
    await t.ensureVisible(find.byKey(const ValueKey('inv-currency'))); expect(find.descendant(of: find.byKey(const ValueKey('inv-currency')), matching: find.text('INR')), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('inv-tax'))); expect(t.widget<Checkbox>(find.descendant(of: find.byKey(const ValueKey('inv-tax')), matching: find.byType(Checkbox))).value, isTrue);
  });

  testWidgets('still shows the saved District when the capabilities check is unavailable', (t) async {
    await open(t, DataFlowServer()..capabilities = false);
    expect(text(t, 'District *'), 'Salem');
  });

  testWidgets('editing District saves with PUT /agency/profile, keeps city and address, and a reopened screen shows it', (t) async {
    final s = DataFlowServer();
    await open(t, s);
    await type(t, 'District *', 'Namakkal');
    expect(text(t, 'District *'), 'Namakkal');
    await save(t);
    expect(find.text('Agency profile saved.'), findsOneWidget);
    expect(s.puts, hasLength(1));
    final sent = s.body(s.puts.single);
    expect(sent['district'], 'Namakkal'); expect(sent['addressLine1'], 'Vayakkadhu, Mavelipalayam, Sankagiri'); expect(sent.containsKey('city'), isFalse); expect(sent.containsKey('locality'), isFalse);
    expect(s.stored['district'], 'Namakkal'); expect(s.stored['city'], 'Sankari');
    await open(t, s);                                              // refresh the app
    expect(text(t, 'District *'), 'Namakkal'); expect(text(t, 'Address line 1 *'), 'Vayakkadhu, Mavelipalayam, Sankagiri');
  });

  testWidgets('every other field is sent, stored and shown again after reopening (incl. invoice settings)', (t) async {
    final s = DataFlowServer();
    await open(t, s);
    await type(t, 'Agency name *', 'SRS Agencies'); await type(t, 'Proprietor name *', 'M Kumar Sr'); await type(t, 'GSTIN *', '33abcde1234f1z5'); await type(t, 'Phone *', '9000000002'); await type(t, 'Email *', 'new@example.com');
    await type(t, 'Address line 1 *', 'D.No. 101, Vayakkadhu'); await type(t, 'Address line 2', 'Aiveli Village'); await type(t, 'PIN code *', '637302');
    await type(t, 'Invoice number prefix *', 'srs'); await type(t, 'Invoice footer', 'Payment within 7 days');
    await t.ensureVisible(find.byKey(const ValueKey('invoice-preview-value')));
    expect(t.widget<Text>(find.byKey(const ValueKey('invoice-preview-value'))).data, 'SRS-000123');   // live while typing
    await t.ensureVisible(find.byKey(const ValueKey('inv-tax'))); await t.tap(find.descendant(of: find.byKey(const ValueKey('inv-tax')), matching: find.byType(Checkbox))); await t.pump();
    await save(t);
    expect(find.text('Agency profile saved.'), findsOneWidget);
    final sent = s.body(s.puts.single);
    expect(sent, containsPair('displayName', 'SRS Agencies')); expect(sent, containsPair('ownerName', 'M Kumar Sr')); expect(sent, containsPair('gstin', '33ABCDE1234F1Z5'));
    expect(sent, containsPair('phone', '9000000002')); expect(sent, containsPair('email', 'new@example.com')); expect(sent, containsPair('addressLine1', 'D.No. 101, Vayakkadhu'));
    expect(sent, containsPair('addressLine2', 'Aiveli Village')); expect(sent, containsPair('postalCode', '637302')); expect(sent, containsPair('invoicePrefix', 'SRS'));
    expect(sent, containsPair('invoiceFooter', 'Payment within 7 days')); expect(sent, containsPair('taxEnabled', false)); expect(sent, containsPair('currencyCode', 'INR')); expect(sent, containsPair('countryCode', 'IN'));
    await open(t, s);
    expect(text(t, 'Agency name *'), 'SRS Agencies'); expect(text(t, 'GSTIN *'), '33ABCDE1234F1Z5'); expect(text(t, 'Phone *'), '9000000002'); expect(text(t, 'Address line 2'), 'Aiveli Village');
    expect(text(t, 'Invoice number prefix *'), 'SRS'); expect(text(t, 'Invoice footer'), 'Payment within 7 days');
    await t.ensureVisible(find.byKey(const ValueKey('inv-tax'))); expect(t.widget<Checkbox>(find.descendant(of: find.byKey(const ValueKey('inv-tax')), matching: find.byType(Checkbox))).value, isFalse);
  });

  testWidgets('UPI ID: loaded from the saved profile, edited and saved on its own, kept when other fields change, and shown again after reopening', (t) async {
    final s = DataFlowServer();
    await open(t, s);
    expect(text(t, 'UPI ID'), 'kumarsrs2977@oksbi');
    await type(t, 'UPI ID', 'newname@okicici');
    await save(t);
    expect(find.text('Agency profile saved.'), findsOneWidget);
    expect(s.puts, hasLength(1));
    expect(s.body(s.puts.single)['upiId'], 'newname@okicici'); expect(s.body(s.puts.single)['gstin'], '33BBUPK9981Q1ZC');
    expect(s.stored['upiId'], 'newname@okicici'); expect(s.stored['gstin'], '33BBUPK9981Q1ZC'); expect(s.stored['phone'], '9865882977');
    await open(t, s);                                              // refresh / re-login: a brand-new scope reads it again from the server
    expect(text(t, 'UPI ID'), 'newname@okicici');
    await type(t, 'Invoice footer', 'Pay within 7 days');          // editing something else must not touch the UPI id
    await save(t);
    expect(s.puts, hasLength(2));
    expect(s.body(s.puts.last)['upiId'], 'newname@okicici'); expect(s.stored['upiId'], 'newname@okicici'); expect(s.stored['invoiceFooter'], 'Pay within 7 days');
  });

  testWidgets('UPI payee name: loaded, edited and saved with the UPI ID, kept when other fields change, and an invalid name is refused', (t) async {
    final s = DataFlowServer();
    await open(t, s);
    expect(text(t, 'UPI payee name'), 'Kumar');
    await type(t, 'UPI payee name', 'Kumar S.');
    await save(t);
    expect(find.text('Agency profile saved.'), findsOneWidget);
    expect(s.body(s.puts.single)['upiPayeeName'], 'Kumar S.'); expect(s.body(s.puts.single)['upiId'], 'kumarsrs2977@oksbi');
    expect(s.stored['upiPayeeName'], 'Kumar S.'); expect(s.stored['upiId'], 'kumarsrs2977@oksbi');
    await open(t, s);
    expect(text(t, 'UPI payee name'), 'Kumar S.');
    await type(t, 'Invoice footer', 'Thanks');
    await save(t);
    expect(s.stored['upiPayeeName'], 'Kumar S.');
    await type(t, 'UPI payee name', '<b>');
    await save(t);
    expect(find.text(Rules.payeeMessage), findsWidgets); expect(s.puts, hasLength(2));
  });

  testWidgets('UPI ID: an invalid value is refused with a message and nothing is sent', (t) async {
    final s = DataFlowServer();
    await open(t, s);
    await type(t, 'UPI ID', 'not a upi');
    await save(t);
    expect(find.text('Enter a valid UPI ID such as name@bank'), findsWidgets);
    expect(s.puts, isEmpty);
  });

  for (final role in ['OFFICE_STAFF', 'SALESMAN', 'CUSTOMER']) {
    testWidgets('UPI ID: $role sees it read-only, with no way to save', (t) async {
      final s = DataFlowServer()..asCard = true;
      await open(t, s, user: AuthUser(id: '2', fullName: 'Someone', role: role, phone: '9000000001', permissions: const ['agency:read']));
      expect(text(t, 'UPI ID'), 'kumarsrs2977@oksbi'); expect(text(t, 'UPI payee name'), 'Kumar');
      expect(t.widget<TextFormField>(field('UPI ID')).enabled, isFalse); expect(t.widget<TextFormField>(field('UPI payee name')).enabled, isFalse);
      expect(find.text('Save profile'), findsNothing);
      expect(find.text('Only an administrator can change the agency profile.'), findsOneWidget);
      expect(s.puts, isEmpty);
    });
  }

  testWidgets('a failed request shows the error and never the success message', (t) async {
    final s = DataFlowServer()..failWith = 500;
    await open(t, s);
    await type(t, 'District *', 'Namakkal');
    await save(t);
    expect(find.text('Agency profile saved.'), findsNothing);
    expect(find.textContaining('server had a problem'), findsWidgets);
    expect(text(t, 'District *'), 'Namakkal');                      // what was typed is kept
  });

  testWidgets('a server that silently ignores District is reported as NOT saved, not as success', (t) async {
    final s = DataFlowServer()..knowsDistrict = false;
    await open(t, s);
    expect(text(t, 'District *'), '');                               // exactly what an older server makes the form show
    await type(t, 'District *', 'Salem');
    await save(t);
    expect(find.text('Agency profile saved.'), findsNothing);
    expect(find.textContaining('District was NOT saved'), findsOneWidget);
  });
}
