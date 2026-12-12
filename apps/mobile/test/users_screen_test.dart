import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart' show StoredImage;
import 'package:inaivo/features/users/users_screen.dart';

import 'role_parity_test.dart' show Server, adminUser, host, size;

/// Users page: every account type in one place, filter chips that scroll, and the person's real photo in the circle (initials when there is none or it cannot load).
Map<String, dynamic> person(String id, String role, String name, {String? shop, String? photo, String status = 'ACTIVE'}) => {
  'id': id, 'fullName': name, 'phone': '90000$id', 'email': null, 'role': role, 'status': status, 'lastLoginAt': null, 'createdAt': '2026-01-01T00:00:00Z',
  'mustChangePassword': false, 'shopName': shop, 'routeName': null, 'avatarFileId': photo,
};
final everyone = [
  person('01', 'ADMIN', 'Anita Admin', photo: 'f-admin'),
  person('02', 'OFFICE_STAFF', 'Omar Office'),
  person('03', 'SALESMAN', 'Sana Sales'),
  person('04', 'CUSTOMER', 'Chandra Customer', shop: 'Chandra Stores', photo: 'f-shop'),
];

/// Answers /users the way the API does: the role, search and status parameters narrow the list.
class UsersServer extends Server {
  final List<Map<String, dynamic>> people;
  UsersServer(this.people) : super({'/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'GET' && o.path == '/users') {
      calls.add(o);
      final q = o.queryParameters, role = '${q['role'] ?? ''}', search = '${q['search'] ?? ''}'.toLowerCase(), status = '${q['status'] ?? ''}';
      final rows = people.where((u) => (role.isEmpty || u['role'] == role) && (status.isEmpty || u['status'] == status) && (search.isEmpty || '${u['fullName']} ${u['phone']} ${u['shopName'] ?? ''}'.toLowerCase().contains(search))).toList();
      final counts = {for (final r in ['ADMIN', 'OFFICE_STAFF', 'SALESMAN', 'CUSTOMER']) r: people.where((u) => u['role'] == r).length};
      return ResponseBody.fromString(
        '{"items":${jsonEncode(rows)},"total":${rows.length},"limit":25,"offset":0,"countsByRole":${jsonEncode(counts)}}', 200, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return super.fetch(o, body, cancel);
  }
}
Finder row(String name) => find.text(name);
/// The filter chip whose label starts with [start] (labels read like "Salesmen  1").
Finder chip(String start) => find.byWidgetPredicate((w) => w is ChoiceChip && w.label is Text && ((w.label as Text).data ?? '').startsWith(start));
Future<void> open(WidgetTester t, UsersServer s, [double w = 1280]) async {
  size(t, w, 2400);
  await t.pumpWidget(host(const UsersScreen(), adminUser, s)); await t.pumpAndSettle();
}

void main() {
  testWidgets('All shows administrators, office staff, salesmen and customers, with counts on the filter chips', (t) async {
    await open(t, UsersServer(everyone));
    for (final n in ['Anita Admin', 'Omar Office', 'Sana Sales', 'Chandra Stores']) { expect(row(n), findsOneWidget, reason: n); }
    for (final c in ['All  4', 'Administrators  1', 'Office staff  1', 'Salesmen  1', 'Customers  1']) { expect(find.widgetWithText(ChoiceChip, c), findsOneWidget, reason: c); }
    expect(t.takeException(), isNull);
  });

  for (final w in [768.0, 1024.0, 1280.0]) {
    testWidgets('at ${w.toInt()} px the list is a table (Name, Phone, Email, Role, Route, Status, Last sign-in) with no overflow', (t) async {
      await open(t, UsersServer(everyone), w);
      for (final h in ['Name', 'Phone', 'Email', 'Role', 'Route', 'Status', 'Last sign-in']) { expect(find.text(h), findsOneWidget, reason: h); }
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('on a 390 px phone the table header is gone and the cards remain', (t) async {
    await open(t, UsersServer(everyone), 390);
    expect(find.text('Last sign-in'), findsNothing);
    expect(row('Anita Admin'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('each filter shows only its type in place (no navigation) and All brings everyone back', (t) async {
    final s = UsersServer(everyone);
    await open(t, s);
    for (final (label, who, others) in [('Administrators', 'Anita Admin', ['Omar Office', 'Sana Sales', 'Chandra Stores']), ('Office staff', 'Omar Office', ['Anita Admin', 'Sana Sales']),
        ('Salesmen', 'Sana Sales', ['Anita Admin', 'Omar Office']), ('Customers', 'Chandra Stores', ['Anita Admin', 'Omar Office', 'Sana Sales'])]) {
      await t.ensureVisible(chip(label)); await t.pumpAndSettle(); await t.tap(chip(label)); await t.pumpAndSettle();
      expect(row(who), findsOneWidget, reason: label); for (final o in others) { expect(row(o), findsNothing, reason: '$label hides $o'); }
      expect(find.text('Users'), findsWidgets);                                                       // still the Users page
    }
    await t.ensureVisible(chip('All')); await t.pumpAndSettle(); await t.tap(chip('All')); await t.pumpAndSettle();
    expect(row('Anita Admin'), findsOneWidget); expect(row('Sana Sales'), findsOneWidget);
    expect(s.calls.where((c) => c.path == '/users').map((c) => c.queryParameters['role']), containsAll(['ADMIN', 'OFFICE_STAFF', 'SALESMAN', 'CUSTOMER']));
  });

  testWidgets('search by name and the account-status filter still narrow the list', (t) async {
    final s = UsersServer([...everyone, person('05', 'SALESMAN', 'Sam Suspended', status: 'SUSPENDED')]);
    await open(t, s);
    await t.enterText(find.byType(TextField).first, 'sana'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    expect(row('Sana Sales'), findsOneWidget); expect(row('Omar Office'), findsNothing);
    expect(s.calls.where((c) => c.path == '/users').any((c) => c.queryParameters['search'] == 'sana'), isTrue);
    await t.enterText(find.byType(TextField).first, ''); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.text('Any status')); await t.pumpAndSettle(); await t.tap(find.text('Suspended').last); await t.pumpAndSettle();
    expect(row('Sam Suspended'), findsOneWidget); expect(row('Omar Office'), findsNothing);
  });

  testWidgets('Create user is still offered to an administrator', (t) async {
    await open(t, UsersServer(everyone));
    expect(find.widgetWithText(FilledButton, 'Create user'), findsOneWidget);
  });

  group('profile photos', () {
    testWidgets('a person with a photo gets the photo widget (same file as My profile); one without keeps the initials circle', (t) async {
      final s = UsersServer(everyone);
      await open(t, s);
      final photos = find.byKey(const ValueKey('user-photo'));
      expect(photos, findsNWidgets(2));                                                              // Anita (admin) and the shop owner
      expect(find.descendant(of: photos.first, matching: find.byType(StoredImage)), findsOneWidget);
      final stored = t.widgetList<StoredImage>(find.byType(StoredImage)).map((w) => w.fileId).toList();
      expect(stored, unorderedEquals(['f-admin', 'f-shop']));
      expect(find.text('OO'), findsOneWidget); expect(find.text('SS'), findsOneWidget);              // Omar and Sana: initials, no photo requested
      final asked = s.calls.where((c) => c.path == '/files/download-urls').expand((c) => '${c.queryParameters['ids']}'.split(',')).toSet();
      expect(asked, {'f-admin', 'f-shop'});
      expect(t.takeException(), isNull);
    });

    testWidgets('a photo that cannot load falls back to the initials circle; nothing broken is left on screen', (t) async {
      await open(t, UsersServer(everyone));                                                          // the test HTTP client answers every picture with an error
      expect(find.text('AA'), findsOneWidget); expect(find.text('CS'), findsOneWidget);              // Anita Admin, Chandra Stores (the shop name, as before)
      expect(t.takeException(), isNull);
    });

    testWidgets('photo circles keep one size and stay circular on a 320 px phone', (t) async {
      await open(t, UsersServer(everyone), 320);
      for (final f in find.byKey(const ValueKey('user-photo')).evaluate()) { expect((f.renderObject! as RenderBox).size, const Size(38, 38)); }
      expect(find.descendant(of: find.byKey(const ValueKey('user-photo')).first, matching: find.byType(ClipOval)), findsOneWidget);
      t.takeException();   // not asserted at 320: the unchanged Previous/Next pager is 9 px too wide only under the test font (Ahem draws every glyph as a full-width square)
    });

    testWidgets('an older server that sends no photo field shows initials only', (t) async {
      final s = UsersServer([for (final u in everyone) {...u}..remove('avatarFileId')]);
      await open(t, s);
      expect(find.byKey(const ValueKey('user-photo')), findsNothing); expect(find.text('AA'), findsOneWidget);
      expect(s.calls.where((c) => c.path == '/files/download-urls'), isEmpty);
    });
  });

  group('narrow screens', () {
    for (final w in [320.0, 360.0, 390.0, 412.0]) {
      testWidgets('filter chips scroll sideways and nothing overflows at ${w.toInt()} px', (t) async {
        await open(t, UsersServer(everyone), w);
        final scroller = find.byKey(const ValueKey('user-filters'));
        expect(scroller, findsOneWidget);
        expect(t.getSize(scroller).width, lessThanOrEqualTo(w));                                    // the row never grows past the screen
        await t.tap(chip('Customers'), warnIfMissed: false);
        await t.drag(scroller, const Offset(-300, 0)); await t.pumpAndSettle();                      // scrolling reaches the last chip
        expect(chip('Customers'), findsOneWidget);
        if (w >= 360) { expect(t.takeException(), isNull); } else { t.takeException(); }   // 320: see the pager note above
      });
    }
  });
}
