import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart' show fileUrlProvider;
import 'package:inaivo/features/invoices/pdf_actions.dart';
import 'package:inaivo/features/shell/app_shell.dart';
import 'package:inaivo/widgets/image_viewer.dart';

import 'role_parity_test.dart' show FakePdf, Server, adminUser, customerUser, officeUser, salesUser, size;

/// The header logo opens a centred preview for every role; with no logo a plain card names the agency. MOCKED API.
Widget shellHost(AuthUser user, Map<String, dynamic> agency) {
  final router = GoRouter(routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child), routes: [
    GoRoute(path: '/', builder: (_, __) => const Text('HOME PAGE')), GoRoute(path: '/agency', builder: (_, __) => const Text('AGENCY PAGE'))])]);
  return ProviderScope(
    overrides: [
      authUserProvider.overrideWithValue(user),
      dioProvider.overrideWithValue(Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = Server({})),
      agencyProvider.overrideWith((ref) async => agency),
      approvalsProvider.overrideWith((ref) async => {'total': 0}),
      requestCountsProvider.overrideWith((ref) async => <String, dynamic>{}),
      pdfActionsProvider.overrideWithValue(FakePdf()),
      fileUrlProvider('logo-1').overrideWith((ref) async => 'http://fake/logo.png'),
    ],
    child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)),
  );
}

const withLogo = {'displayName': 'SRS Agency', 'logoFileId': 'logo-1', 'ownerName': 'M Kumar'};
const noLogo = {'displayName': 'SRS Agency', 'logoFileId': null, 'ownerName': 'M Kumar'};

void main() {
  final roles = {'ADMIN': adminUser, 'OFFICE_STAFF': officeUser, 'SALESMAN': salesUser, 'CUSTOMER': customerUser};
  for (final e in roles.entries) {
    testWidgets('${e.key}: tapping the logo opens the preview without navigating, and Back, a tap outside and the close action close it', (t) async {
      size(t, 420, 900);
      await t.pumpWidget(shellHost(e.value, withLogo)); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('header-logo-btn')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('header-logo-btn'))); await t.pumpAndSettle();
      expect(find.byType(ImageViewerPage), findsOneWidget); expect(find.text('AGENCY PAGE'), findsNothing); expect(find.text('HOME PAGE'), findsOneWidget);
      await t.binding.handlePopRoute(); await t.pumpAndSettle();                           // Android Back
      expect(find.byType(ImageViewerPage), findsNothing);
      await t.tap(find.byKey(const ValueKey('header-logo-btn'))); await t.pumpAndSettle();
      await t.tapAt(const Offset(4, 880)); await t.pumpAndSettle();                         // outside the card
      expect(find.byType(ImageViewerPage), findsNothing);
      await t.tap(find.byKey(const ValueKey('header-logo-btn'))); await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.escape); await t.pumpAndSettle();            // Escape on the web
      expect(find.byType(ImageViewerPage), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('staff can still open the Agency Profile from the name; salesman and customer cannot', (t) async {
    size(t, 900, 900);
    await t.pumpWidget(shellHost(adminUser, withLogo)); await t.pumpAndSettle();
    await t.tap(find.text('SRS Agency').first); await t.pumpAndSettle(); expect(find.text('AGENCY PAGE'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); await t.pumpWidget(shellHost(salesUser, withLogo)); await t.pumpAndSettle();
    await t.tap(find.text('SRS Agency').first); await t.pumpAndSettle(); expect(find.text('AGENCY PAGE'), findsNothing);
  });

  for (final e in roles.entries) {
    testWidgets('${e.key}: with no logo a plain card shows the agency name and no picture', (t) async {
      size(t, 420, 900);
      await t.pumpWidget(shellHost(e.value, noLogo)); await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('header-logo-btn'))); await t.pumpAndSettle();
      final card = find.byKey(const Key('agency-logo-empty'));
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('SRS Agency')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('No logo')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.byType(Image)), findsNothing);
      await t.tap(find.text('Close')); await t.pumpAndSettle(); expect(card, findsNothing);
    });
  }

  testWidgets('a logo whose link cannot be had says so plainly instead of showing a broken picture', (t) async {
    size(t, 420, 900);
    await t.pumpWidget(shellHost(salesUser, {'displayName': 'SRS Agency', 'logoFileId': 'logo-missing'})); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('header-logo-btn'))); await t.pumpAndSettle();
    expect(find.byKey(const Key('agency-logo-empty')), findsOneWidget); expect(find.textContaining('could not be loaded'), findsOneWidget);
  });

  for (final w in [320.0, 360.0, 390.0, 430.0, 600.0, 768.0, 1024.0, 1440.0]) {
    testWidgets('no overflow at ${w.toInt()} px with the preview open', (t) async {
      size(t, w, 800);
      await t.pumpWidget(shellHost(adminUser, withLogo)); await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('header-logo-btn'))); await t.pumpAndSettle();
      expect(t.takeException(), isNull); expect(find.byType(ImageViewerPage), findsOneWidget);
    });
  }
}
