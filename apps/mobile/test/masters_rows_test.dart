import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/design/tag_colors.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/masters_screen.dart';

const _admin = AuthUser(id: '1', fullName: 'Test Admin', role: 'ADMIN', phone: '9100000001', permissions: ['product:write', 'master:write']);
const _viewer = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '9100000002', permissions: ['product:write']);
Map<String, dynamic> _m(String name, {bool active = true, int n = 0, String? category, String? maker, String? desc}) => {'id': name, 'name': name, 'active': active, 'productCount': n, 'category': category, 'manufacturer': maker, 'description': desc};

Widget _app(String kind, AuthUser u, List<Map<String, dynamic>> rows) => ProviderScope(
  overrides: [authUserProvider.overrideWithValue(u), mastersProvider.overrideWith((ref, k) async => rows)],
  child: MaterialApp(home: Scaffold(body: MastersScreen(kind: kind))));

void main() {
  for (final w in [360.0, 390.0, 768.0]) {
    testWidgets('brands at ${w.toInt()}px: coloured rows, counts, missing values flagged, no overflow', (t) async {
      t.view.physicalSize = Size(w, 1800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_app('brands', _admin, [_m('Coca-Cola', n: 12, category: 'Soft Drinks', maker: 'HCCB'), _m('Brand With A Rather Long Name Indeed', active: false, n: 1), _m('Sprite', n: 6, category: 'Soft Drinks', maker: 'HCCB')]));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('master-row')), findsNWidgets(3));
      expect(find.text('3 brands'), findsOneWidget);             // the summary strip: 3 brands, 2 active, 1 inactive
      expect(find.text('2 active'), findsOneWidget); expect(find.text('1 inactive'), findsOneWidget);
      expect(find.text('Not set'), findsNWidgets(2));            // the inactive brand has no category and no manufacturer
      expect(find.text('12 products'), findsOneWidget); expect(find.text('1 product'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Edit'), findsNWidgets(3));
    });
  }
  testWidgets('categories: subtitle matches React, inactive note shown, the state tabs are compact on a wide screen', (t) async {
    t.view.physicalSize = const Size(1280, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_app('categories', _admin, [_m('Soft Drinks', n: 3), _m('Old Stuff', active: false)]));
    await t.pumpAndSettle();
    expect(find.text('Group products so they are easy to find and filter.'), findsOneWidget);
    expect(find.text('Not available for new assignments. Existing products keep it.'), findsOneWidget);
    // compact like React: All / Active / Inactive sit on ONE row (not stacked full-width) and the whole track is narrow
    expect(t.getTopLeft(find.text('All').first).dy, t.getTopLeft(find.text('Inactive').first).dy);
    expect(t.getTopLeft(find.text('Inactive').first).dx - t.getTopLeft(find.text('All').first).dx, lessThan(220));
  });
  testWidgets('categories on a wide screen: count and actions sit on the row, beside the name (as React), no overflow', (t) async {
    t.view.physicalSize = const Size(1280, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_app('categories', _admin, [_m('Soft Drinks', n: 3), _m('Old Stuff', active: false)]));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final name = t.getTopLeft(find.text('Soft Drinks')).dy, edit = t.getTopLeft(find.widgetWithText(OutlinedButton, 'Edit').first).dy;
    expect((edit - name).abs(), lessThan(40));
    final rowH = t.getSize(find.byKey(const ValueKey('master-row')).first).height;
    expect(rowH, lessThan(110));
  });
  testWidgets('the Active / Inactive tabs and the search narrow the list; an empty result explains itself', (t) async {
    t.view.physicalSize = const Size(900, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_app('categories', _admin, [_m('Soft Drinks', n: 3), _m('Old Stuff', active: false)]));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('master-row')), findsNWidgets(2));
    await t.tap(find.text('Inactive').first); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('master-row')), findsOneWidget); expect(find.text('Old Stuff'), findsOneWidget);
    await t.tap(find.text('Active').first); await t.pumpAndSettle();
    expect(find.text('Soft Drinks'), findsOneWidget); expect(find.text('Old Stuff'), findsNothing);
    await t.enterText(find.byType(TextField), 'zzz'); await t.pumpAndSettle();
    expect(find.text('Nothing matches'), findsOneWidget);
  });
  testWidgets('the row icon tile uses the shared brand colour, and a role without master:write sees no Edit button', (t) async {
    t.view.physicalSize = const Size(900, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_app('brands', _viewer, [_m('Fanta', n: 2, category: 'Soft Drinks', maker: 'HCCB')]));
    await t.pumpAndSettle();
    expect(find.widgetWithText(OutlinedButton, 'Edit'), findsNothing);
    final tile = t.widgetList<Container>(find.byType(Container)).where((c) => c.decoration is BoxDecoration && (c.decoration as BoxDecoration).color == brandTint('Fanta').bg);
    expect(tile, isNotEmpty);
  });
}
