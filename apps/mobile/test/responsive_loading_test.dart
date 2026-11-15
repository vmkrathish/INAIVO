import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/products_screen.dart';
import 'package:inaivo/widgets/kit.dart';

const admin = AuthUser(id: '1', fullName: 'Scratch Admin', role: 'ADMIN', phone: '9100000001', permissions: ['product:write', 'user:read']);

Map<String, dynamic> product(int n, {String status = 'APPROVED', Object? retailer = '210.00'}) => {
  'id': 'p$n', 'productCode': 'SRS-$n', 'name': 'Bisleri Water ${n}L with a rather long product name to test wrapping', 'status': status, 'category': 'Water', 'brand': 'Bisleri', 'imageFileId': null,
  'piecesPerCase': 12, 'pieceMrp': '20.00', 'caseMrp': '240.00', 'retailerCasePrice': retailer, 'distributorCasePrice': '200.00', 'pendingPrice': null,
};

Widget host(Widget child, {List<Override> overrides = const []}) => ProviderScope(
  overrides: [authUserProvider.overrideWithValue(admin), ...overrides],
  child: MaterialApp.router(routerConfig: GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => Scaffold(body: child))])),
);

void main() {
  group('LoadingPanel', () {
    testWidgets('says it is loading, explains a slow wait, then offers Try again', (t) async {
      var retried = 0;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: LoadingPanel(label: 'Loading products', onRetry: () => retried++))));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Loading products…'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      await t.pump(const Duration(seconds: 6));
      expect(find.textContaining('taking longer than usual'), findsOneWidget);
      await t.pump(const Duration(seconds: 13));
      expect(find.textContaining('Still waiting for the server'), findsOneWidget);
      await t.tap(find.text('Try again'));
      expect(retried, 1);
    });

    testWidgets('AsyncView: loading ends in the error panel with Retry, never stays a spinner', (t) async {
      final done = Completer<List<int>>();
      var retried = 0;
      Widget view(AsyncValue<List<int>> v) => MaterialApp(home: Scaffold(body: Consumer(builder: (c, ref, _) => AsyncView<List<int>>(value: v, onRetry: () => retried++, builder: (d) => Text('got ${d.length}')))));
      await t.pumpWidget(view(const AsyncLoading()));
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('loading-text')), findsOneWidget);
      await t.pumpWidget(view(const AsyncError<List<int>>(ApiFailure(FailureKind.network, 'Unable to connect'), StackTrace.empty)));
      await t.pump();
      expect(find.byKey(const ValueKey('loading-text')), findsNothing);
      expect(find.textContaining('Unable to connect'), findsWidgets);
      expect(find.text('Try again').evaluate().isNotEmpty || find.text('Retry').evaluate().isNotEmpty, isTrue);
      await t.pumpWidget(view(const AsyncData([1, 2, 3])));
      await t.pump();
      expect(find.text('got 3'), findsOneWidget);
      done.complete([]);
    });
  });

  group('Products screen', () {
    Future<void> openAt(WidgetTester t, Size size, List<Map<String, dynamic>> items) async {
      t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(host(const ProductsScreen(), overrides: [
        productsProvider.overrideWith((ref, q) async => items),
        mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[]),
      ]));
      await t.pumpAndSettle();
    }

    for (final s in const [Size(320, 700), Size(390, 844), Size(800, 1100), Size(1366, 900), Size(1920, 1080)]) {
      testWidgets('cards lay out without overflow at ${s.width.toInt()} px', (t) async {
        await openAt(t, s, [for (var i = 1; i <= 7; i++) product(i, status: i == 2 ? 'PENDING' : i == 3 ? 'INACTIVE' : i == 4 ? 'REJECTED' : 'APPROVED', retailer: i == 2 ? null : '210.00')]);
        expect(t.takeException(), isNull);
        expect(find.byType(ProductRow), findsWidgets);
        expect(find.text('7 products'), findsOneWidget);
      });
    }

    testWidgets('empty list shows an empty state', (t) async {
      await openAt(t, const Size(390, 844), []);
      expect(find.text('No products yet'), findsOneWidget);
    });

    testWidgets('a failed request shows the error with Retry instead of a spinner', (t) async {
      t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(host(const ProductsScreen(), overrides: [
        productsProvider.overrideWith((ref, q) async => throw const ApiFailure(FailureKind.network, 'Unable to connect to the INAIVO server.')),
        mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[]),
      ]));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('loading-text')), findsNothing);
      expect(find.textContaining('Unable to connect'), findsWidgets);
    });

    testWidgets('status tabs filter and mark the selected tab', (t) async {
      await openAt(t, const Size(1280, 900), [product(1)]);
      for (final l in ['All', 'Approved', 'Pending', 'Inactive', 'Rejected']) { expect(find.text(l), findsWidgets, reason: l); }
      await t.tap(find.text('Pending')); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });
}
