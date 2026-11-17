import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/masters_screen.dart';
import 'package:inaivo/features/catalogue/products_screen.dart';
import 'package:inaivo/features/shell/app_shell.dart';
import 'package:inaivo/widgets/kit.dart';

const admin = AuthUser(id: '1', fullName: 'Scratch Admin', role: 'ADMIN', phone: '9100000001',
  permissions: ['product:write', 'product:approve', 'user:read', 'user:create:staff', 'user:read:customer', 'master:write', 'agency:write', 'inventory:read']);
const salesman = AuthUser(id: '2', fullName: 'Route Man', role: 'SALESMAN', phone: '9300000002', permissions: ['route:read']);

Map<String, dynamic> product(String name, {String status = 'APPROVED', Object? retailer = '420.00'}) => {
  'id': name, 'productCode': 'C-$name', 'name': name, 'status': status, 'category': 'Biscuits', 'brand': null, 'imageFileId': null,
  'piecesPerCase': 48, 'pieceMrp': '10.00', 'caseMrp': '480.00', 'retailerCasePrice': retailer, 'pendingPrice': null,
};

Widget app(Widget Function() page, {required AuthUser user, Size size = const Size(1280, 900), List<Override> extra = const []}) {
  final router = GoRouter(routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child), routes: [GoRoute(path: '/', builder: (_, __) => page())])]);
  return ProviderScope(
    overrides: [
      authUserProvider.overrideWithValue(user),
      agencyProvider.overrideWith((ref) async => {'displayName': 'SRS Agency'}),
      approvalsProvider.overrideWith((ref) async => {'total': 3}),
      ...extra,
    ],
    child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)),
  );
}

void main() {
  testWidgets('desktop: sidebar is always visible and there is no hamburger', (t) async {
    t.view.physicalSize = const Size(1280, 1800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const Text('page'), user: admin));
    await t.pumpAndSettle();
    expect(find.text('Products'), findsOneWidget);          // sidebar item
    expect(find.text('Pricing'), findsOneWidget);
    expect(find.byTooltip('Open navigation'), findsNothing);
    expect(find.text('3'), findsOneWidget);                 // pending approvals badge, from the server count
  });

  testWidgets('phone: compact top bar with a hamburger that opens the same navigation', (t) async {
    t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const Text('page'), user: admin));
    await t.pumpAndSettle();
    expect(find.text('Products'), findsNothing);            // sidebar is not on screen
    expect(find.byTooltip('Open navigation'), findsOneWidget);
    await t.tap(find.byTooltip('Open navigation'));
    await t.pumpAndSettle();
    expect(find.text('Products'), findsOneWidget);
    expect(find.text('Users'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('tablet: uses the drawer, not the persistent sidebar', (t) async {
    t.view.physicalSize = const Size(800, 1024); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const Text('page'), user: admin));
    await t.pumpAndSettle();
    expect(find.byTooltip('Open navigation'), findsOneWidget);
  });

  testWidgets('navigation follows the permissions the server sent', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const Text('page'), user: salesman));
    await t.pumpAndSettle();
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Pricing'), findsNothing);
    expect(find.text('Approvals'), findsNothing);
    expect(find.text('Users'), findsNothing);
  });

  testWidgets('modules that do not exist yet are shown as Soon, like the web app', (t) async {
    t.view.physicalSize = const Size(1280, 2600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const Text('page'), user: admin));
    await t.pumpAndSettle();
    expect(find.text('SOON'), findsWidgets);
    expect(find.text('Deliveries'), findsOneWidget);      // still unfinished on the web too
    expect(find.text('Godown Stock'), findsOneWidget);    // finished: a real, tappable item now
  });

  testWidgets('products list shows case prices only, never a per-piece retailer price', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const ProductsScreen(), user: admin, extra: [
      productsProvider.overrideWith((ref, q) async => [product('Glucose'), product('Cream', status: 'PENDING', retailer: null)]),
      mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[]),
    ]));
    await t.pumpAndSettle();
    expect(find.text('Glucose'), findsOneWidget);
    expect(find.text('₹480.00'), findsWidgets);
    expect(find.text('₹420.00'), findsOneWidget);
    expect(find.textContaining('per piece'), findsNothing);
    expect(find.textContaining('Half'), findsNothing);
    expect(find.textContaining('Quarter'), findsNothing);
    expect(find.text('2 products'), findsOneWidget);
  });

  testWidgets('imported product: Pending retailer price, distributor cost shown separately to administrators only', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final imported = {...product('Bisleri 5L', status: 'PENDING', retailer: null), 'piecesPerCase': 1, 'pieceMrp': '80.00', 'caseMrp': '80.00', 'distributorCasePrice': '65.00',
      'pendingPrice': {'id': 'p1', 'pieceMrp': '80.00', 'caseMrp': '80.00', 'retailerCasePrice': null, 'distributorCasePrice': '65.00'}};
    await t.pumpWidget(app(() => const ProductsScreen(), user: admin, extra: [
      productsProvider.overrideWith((ref, q) async => [imported]),
      mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[]),
    ]));
    await t.pumpAndSettle();
    expect(find.text('Pending retailer price'), findsOneWidget);
    expect(find.text('Distributor cost / case'), findsOneWidget);
    expect(find.text('₹65.00'), findsOneWidget);
    expect(find.text('₹80.00'), findsWidgets);               // piece MRP and case MRP of a single-piece case
  });

  testWidgets('a response without the distributor key (retailer / customer / salesman) shows no distributor price', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const ProductsScreen(), user: salesman, extra: [
      productsProvider.overrideWith((ref, q) async => [product('Glucose')]),
      mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[]),
    ]));
    await t.pumpAndSettle();
    expect(find.text('Glucose'), findsOneWidget);
    expect(find.textContaining('Distributor'), findsNothing);
    expect(find.text('₹420.00'), findsOneWidget);
  });

  testWidgets('products list on a phone has no overflow', (t) async {
    t.view.physicalSize = const Size(360, 740); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const ProductsScreen(), user: admin, size: const Size(360, 740), extra: [
      productsProvider.overrideWith((ref, q) async => [product('A very long product name that should wrap or ellipsise rather than overflow the row')]),
      mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[]),
    ]));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('catalogue lists are for staff: a salesman sees a not-available message', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app(() => const MastersScreen(kind: 'brands'), user: salesman));
    await t.pumpAndSettle();
    expect(find.text('Not available'), findsOneWidget);
  });

  test('price validation matches the web rule', () {
    expect(validateMoney('40'), isNull);
    expect(validateMoney('40.5'), isNull);
    expect(validateMoney('40.50'), isNull);
    expect(validateMoney('40.505'), isNotNull);
    expect(validateMoney('-1'), isNotNull);
    expect(validateMoney(''), isNotNull);
    expect(validateMoney('abc'), isNotNull);
  });

  test('screen classes: phone, tablet, desktop', () {
    expect(Screen.isPhone(390), isTrue);
    expect(Screen.isTablet(800), isTrue);
    expect(Screen.isDesktop(1280), isTrue);
    expect(Screen.columns(390), 1);
    expect(Screen.columns(800), 2);
    expect(Screen.columns(1280), 3);
  });

  test('money and dates', () {
    expect(money('1234.5'), '₹1,234.50');
    expect(money(null), '—');
    expect(initialsOf('Scratch Admin'), 'SA');
  });
}
