import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/admin/profile_photo.dart';
import 'package:inaivo/features/inventory/qty_lines.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';
import 'package:inaivo/features/orders/orders_screens.dart';
import 'package:inaivo/features/routes/routes_screen.dart';
import 'package:inaivo/widgets/image_viewer.dart';

import 'role_parity_test.dart' show Server, adminUser, customerUser, host, officeUser, salesUser, size;

Map<String, dynamic> stockRow({int per = 12, int total = 1200, int low = 12}) => {
  'productId': 'p1', 'productCode': 'COKE125', 'productName': 'Coca-Cola Original 1.25L', 'brand': null, 'location': 'Main Godown', 'locationId': 'l1', 'piecesPerCase': per,
  'cases': total ~/ per, 'loosePieces': total % per, 'totalPieces': total, 'status': 'IN_STOCK', 'lowStockAt': low, 'pendingInwardPieces': 0, 'pendingOutPieces': 0, 'reservedPieces': 0, 'damagedPieces': 0, 'availablePieces': total,
};

Map<String, dynamic> shopProduct(int per, int orderable) => {
  'productId': 'p$per', 'productCode': 'P$per', 'name': 'Pack $per', 'brand': null, 'priced': true, 'availability': 'AVAILABLE', 'casePieces': per, 'caseLabel': 'Case', 'orderablePieces': orderable,
  'units': [
    {'id': 'u-case', 'unitCode': 'CASE', 'displayName': 'Case', 'pieceQuantity': per, 'unitPrice': '${per * 10}.00'},
    {'id': 'u-piece', 'unitCode': 'PIECE', 'displayName': 'Piece', 'pieceQuantity': 1, 'unitPrice': '10.00'},
  ],
};

class _Harness extends StatefulWidget {
  final int? available;
  const _Harness(this.available);
  @override State<_Harness> createState() => _HarnessState();
}
class _HarnessState extends State<_Harness> {
  final lines = [QtyLine(productId: 'p1', name: 'Bisleri 250ml', code: 'BIS250', perCase: 24)];
  @override Widget build(BuildContext context) => Scaffold(body: SingleChildScrollView(child: Column(children: [
    QtyLinesEditor(lines: lines, onChanged: () => setState(() {}), available: widget.available == null ? <String, int?>{} : {'p1': widget.available}, availableLabel: 'Available in godown'),
    FilledButton(onPressed: linesInvalid(lines, available: widget.available == null ? <String, int?>{} : {'p1': widget.available}) ? null : () {}, child: const Text('Submit')),
  ])));
}

void main() {
  group('vehicle loading quantities', () {
    Future<void> enter(WidgetTester t, String cases, String loose) async {
      await t.enterText(find.byType(TextField).at(0), cases);
      await t.enterText(find.byType(TextField).at(1), loose);
      await t.pump();
    }
    bool submitEnabled(WidgetTester t) => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Submit')).onPressed != null;

    int shown(WidgetTester t, int i) => int.tryParse((t.widget<TextField>(find.byType(TextField).at(i)).controller!.text)) ?? 0;
    testWidgets('caps at what the godown holds (7 cases = 168 pieces), turns red, and keeps Submit usable only for the capped value', (t) async {
      await t.pumpWidget(const MaterialApp(home: _Harness(168)));
      expect(find.byKey(const Key('qty-available')), findsOneWidget);
      expect(find.textContaining('Available in godown: 7 cases (168 pieces)'), findsOneWidget);
      expect(submitEnabled(t), isFalse);
      await enter(t, '7', '');
      expect(submitEnabled(t), isTrue);
      expect(find.byKey(const Key('qty-warning')), findsNothing);
      await enter(t, '8', '');
      expect(find.byKey(const Key('qty-warning')), findsOneWidget);
      expect(find.textContaining('Only 7 cases (168 pieces) are available in the godown. Requested quantity exceeds available stock.'), findsOneWidget);
      expect((shown(t, 0), shown(t, 1)), (7, 0));
      expect(submitEnabled(t), isTrue);
      await enter(t, '7', '1');
      expect((shown(t, 0), shown(t, 1)), (7, 0));
      await enter(t, '3', '');
      expect(find.byKey(const Key('qty-warning')), findsNothing);
    });
    testWidgets('partial stock keeps the exact pieces (30 of 24 per case = 1 case + 6, never rounded up)', (t) async {
      await t.pumpWidget(const MaterialApp(home: _Harness(30)));
      await t.enterText(find.byType(TextField).at(0), '2'); await t.pump();
      expect((shown(t, 0), shown(t, 1)), (1, 6));
      expect(find.byKey(const Key('qty-warning')), findsOneWidget);
    });
    testWidgets('1 case + 456 loose pieces rewrites the fields to 20 cases + 0 (480 pieces)', (t) async {
      await t.pumpWidget(const MaterialApp(home: _Harness(1000)));
      await enter(t, '1', '456');
      expect((shown(t, 0), shown(t, 1)), (20, 0));
      expect(submitEnabled(t), isTrue);
      final line = (t.state<_HarnessState>(find.byType(_Harness))).lines.single;
      expect(line.toJson(), {'productId': 'p1', 'cases': 20, 'loose': 0});
    });
    testWidgets('456 loose pieces alone at 24 per case become 19 cases + 0', (t) async {
      await t.pumpWidget(const MaterialApp(home: _Harness(1000)));
      await enter(t, '', '456');
      expect((shown(t, 0), shown(t, 1)), (19, 0));
    });
    testWidgets('submit stays off while the stock is still being fetched', (t) async {
      await t.pumpWidget(const MaterialApp(home: _Harness(null)));
      await enter(t, '1', '');
      expect(find.text('Checking stock…'), findsWidgets);
      expect(submitEnabled(t), isFalse);
    });
  });

  group('godown stock figures and threshold', () {
    testWidgets('units are spelled out, and 2 cases + 4 pieces is saved as cases/loose for the server (effective 28 pieces)', (t) async {
      size(t, 420, 2400);
      final server = Server({'/inventory/stock': {'items': [stockRow()], 'total': 1, 'categories': [], 'summary': {'products': 1, 'low': 0, 'outOfStock': 0, 'totalPieces': 1200}}, '/inventory/stock/p1': {'godown': [stockRow()], 'vehicles': []}});
      await t.pumpWidget(host(const GodownStockScreen(), adminUser, server));
      await t.pumpAndSettle();
      Finder inTile(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.text(text));
      expect(inTile('tile-physical', '100 cases'), findsOneWidget); expect(inTile('tile-physical', '1,200 pieces'), findsOneWidget);
      expect(inTile('tile-reserved', '0 pieces'), findsOneWidget); expect(find.textContaining('Damaged ('), findsNothing);       // damaged shows only when there is some
      expect(inTile('tile-available', '100 cases'), findsOneWidget); expect(inTile('tile-available', '1,200 pieces'), findsOneWidget);
      expect(find.text('Alert threshold: 1 case (12 pieces)'), findsOneWidget);
      await t.tap(find.text('Coca-Cola Original 1.25L')); await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Low-stock threshold (Cases)'), '2');
      await t.enterText(find.widgetWithText(TextField, 'Low-stock threshold (Loose pieces)'), '4');
      await t.pump();
      expect(find.textContaining('2 cases + 4 pieces (28 pieces)'), findsOneWidget);
      await t.ensureVisible(find.text('Save alert level')); await t.tap(find.text('Save alert level')); await t.pumpAndSettle();
      final put = server.calls.where((c) => c.method == 'PUT').single;
      expect(put.path, '/inventory/products/p1/low-stock');
      expect(put.data, {'cases': 2, 'loose': 4});
    });
    testWidgets('an existing threshold shows as cases and pieces; read-only roles get no threshold inputs', (t) async {
      size(t, 420, 2400);
      final server = Server({'/inventory/stock': {'items': [stockRow(low: 28)], 'total': 1, 'categories': [], 'summary': {}}, '/inventory/stock/p1': {'godown': [stockRow(low: 28)], 'vehicles': []}});
      await t.pumpWidget(host(const GodownStockScreen(), salesUser.copyWithPerms(['inventory:read']), server));
      await t.pumpAndSettle();
      expect(find.text('Alert threshold: 2 cases + 4 pieces (28 pieces)'), findsOneWidget);
      await t.tap(find.text('Coca-Cola Original 1.25L')); await t.pumpAndSettle();
      expect(find.text('Save alert level'), findsNothing);
    });
  });

  group('customer shop quantities (pack sizes 1, 12, 24, 40)', () {
    for (final (per, orderable) in [(1, 7), (12, 30), (24, 50), (40, 86)]) {
      testWidgets('pack of $per: 2 cases + 5 loose is converted and checked against $orderable orderable pieces', (t) async {
        size(t, 420, 1800);
        final added = <List<(Map<String, dynamic>, int)>>[];
        await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: ProductTile(p: shopProduct(per, orderable), onAdd: (p, parts) => added.add(parts)))), customerUser, Server({})));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).first, '2');
        await t.enterText(find.byType(TextField).last, '5');
        await t.pump();
        final total = 2 * per + 5, over = total > orderable, used = over ? orderable : total;
        int box(int i) => int.tryParse(t.widget<TextField>(find.byType(TextField).at(i)).controller!.text) ?? 0;
        expect((box(0), box(1)), (used ~/ per, used % per));
        expect(find.byKey(const Key('qty-warning')), over ? findsOneWidget : findsNothing);
        await t.tap(find.text('Add')); await t.pump();
        final c = used ~/ per, l = used % per;
        expect(added.single.map((e) => (e.$1['unitCode'], e.$2)).toList(), [if (c > 0) ('CASE', c), if (l > 0) ('PIECE', l)]);
      });
    }
    testWidgets('excess loose pieces become whole cases when added (1 case + 456 pieces at 24 per case = 20 cases)', (t) async {
      size(t, 420, 1800);
      final added = <List<(Map<String, dynamic>, int)>>[];
      await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: ProductTile(p: shopProduct(24, 480), onAdd: (p, parts) => added.add(parts)))), customerUser, Server({})));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '1');
      await t.enterText(find.byType(TextField).last, '456');
      await t.pump();
      expect((int.tryParse(t.widget<TextField>(find.byType(TextField).first).controller!.text), int.tryParse(t.widget<TextField>(find.byType(TextField).last).controller!.text) ?? 0), (20, 0));
      await t.tap(find.text('Add')); await t.pump();
      expect(added.single.map((e) => (e.$1['unitCode'], e.$2)).toList(), [('CASE', 20)]);
    });
  });

  group('routes', () {
    final route = {'id': 'r1', 'name': 'Salem North', 'code': 'R001', 'description': null, 'active': true, 'vehicleName': 'TN 01 AA 1', 'stopCount': 2, 'customerCount': 3, 'salesmanNames': ['Ravi']};
    testWidgets('admin can create; office staff and salesmen cannot', (t) async {
      size(t, 420, 1800);
      for (final (user, canCreate, title) in [(adminUser, true, 'Routes'), (officeUser, false, 'Routes'), (salesUser, false, 'My Route')]) {
        await t.pumpWidget(host(const RoutesScreen(), user, Server({'/routes': [route]})));
        await t.pumpAndSettle();
        expect(find.text('R001 · Salem North'), findsOneWidget);
        expect(find.text('New route'), canCreate ? findsOneWidget : findsNothing, reason: user.role);
        expect(find.text(title), findsWidgets);
      }
    });
    testWidgets('creating a route posts the upper-cased code', (t) async {
      size(t, 420, 2400);
      final server = Server({'/routes': [route], '/inventory/vehicles': [], '/users': {'items': []}});
      await t.pumpWidget(host(const RoutesScreen(), adminUser, server));
      await t.pumpAndSettle();
      await t.tap(find.text('New route')); await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Route name'), 'Attur');
      await t.enterText(find.widgetWithText(TextField, 'Route code'), 'att-1');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Save')); await t.pumpAndSettle();
      final post = server.calls.where((c) => c.method == 'POST' && c.path == '/routes').single;
      expect((post.data as Map)['name'], 'Attur');
      expect((post.data as Map)['code'], 'ATT-1');
    });
  });

  testWidgets('tapping the profile photo opens the viewer; the X closes it; Back closes it', (t) async {
    size(t, 420, 1800);
    const user = AuthUser(id: '9', fullName: 'Shop Owner', role: 'CUSTOMER', phone: '9', avatarFileId: 'f1', permissions: ['catalogue:read']);
    final server = Server({'/files/download-urls': {'items': [{'fileId': 'f1', 'url': 'http://f.fake/f1.png', 'expiresInSeconds': 3600}], 'missing': []}});
    await t.pumpWidget(host(const SingleChildScrollView(child: ProfilePhotoCard()), user, server));
    await t.pumpAndSettle();
    final pic = find.byKey(const ValueKey('profile-photo'));
    await t.tap(pic); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('viewer-close'))); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    await t.tap(pic); await t.pumpAndSettle();
    await t.binding.handlePopRoute(); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
  });
}

extension on AuthUser {
  AuthUser copyWithPerms(List<String> perms) => AuthUser(id: id, fullName: fullName, role: role, phone: phone, permissions: perms);
}
