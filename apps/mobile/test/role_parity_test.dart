import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/common/common.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';
import 'package:inaivo/features/invoices/pdf_actions.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';
import 'package:inaivo/features/orders/orders_screens.dart';
import 'package:inaivo/features/shell/app_shell.dart';

// Permissions mirror backend/app/security/permissions.py for each role.
const _office = ['user:read:customer', 'inventory:read', 'inventory:write', 'order:manage', 'order:read', 'order:create', 'order:cancel', 'return:manage', 'closing:review', 'request:review',
  'invoice:read', 'invoice:manage', 'invoice:share', 'product:write', 'catalogue:read', 'route:read', 'agency:read'];
const adminUser = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [..._office, 'user:read', 'user:create:staff', 'inventory:approve', 'invoice:cancel', 'agency:write', 'route:manage']);
const officeUser = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: _office);
const salesUser = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3',
  permissions: ['stock:mine', 'user:read:customer', 'order:read', 'sale:read', 'closing:read', 'closing:submit', 'request:customer:create', 'order:create', 'invoice:read', 'invoice:share', 'catalogue:read', 'route:read', 'agency:read']);
const customerUser = AuthUser(id: '4', fullName: 'Shop', role: 'CUSTOMER', phone: '4',
  permissions: ['order:read', 'order:place', 'order:cancel', 'return:read', 'return:request', 'invoice:read', 'invoice:share', 'catalogue:read', 'agency:read']);

/// Answers by path and records every request so a test can assert exactly what was sent.
class Server implements HttpClientAdapter {
  final Map<String, Object> routes; final calls = <RequestOptions>[];
  Server(this.routes);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add(o);
    ResponseBody j(Object d, [int c = 200]) => ResponseBody.fromString(jsonEncode(d), c, headers: {Headers.contentTypeHeader: ['application/json']});
    final hit = routes['${o.method} ${o.path}'] ?? (o.method == 'GET' ? routes[o.path] : null);
    if (hit != null) return j(hit);
    if (o.method != 'GET') return j({'ok': true});
    return j({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
  Iterable<RequestOptions> posts(String suffix) => calls.where((c) => c.method == 'POST' && c.path.endsWith(suffix));
}

class FakePdf extends PdfActions {
  final events = <String>[]; Uint8List? last;
  @override Future<Uint8List> fetch(Api api, String id, {bool download = false}) async { events.add('fetch:${download ? 'download' : 'inline'}'); return Uint8List.fromList([37, 80, 68, 70]); }
  @override Future<void> view(BuildContext c, Uint8List b, String n) async { events.add('view:$n'); last = b; }
  @override Future<void> print(Uint8List b, String n) async { events.add('print:$n'); last = b; }
  @override Future<String?> save(Uint8List b, String n) async { events.add('save:$n'); last = b; return n; }
}

class _FailingPdf extends FakePdf {
  @override Future<Uint8List> fetch(Api api, String id, {bool download = false}) async => throw Exception('boom');
}

Map<String, dynamic> invoice({String status = 'ISSUED', bool canIssue = true}) => {
  'id': 'i1', 'invoiceNumber': status == 'DRAFT' ? null : 'SRS/001', 'status': status == 'DRAFT' ? 'DRAFT' : 'ISSUED', 'displayStatus': status,
  'shopName': 'Corner Store', 'sourceType': 'MANUAL', 'orderNumber': null, 'createdAt': '2026-11-16T05:00:00Z', 'invoiceDate': '2026-11-16',
  'grandTotal': '960.00', 'amountPayable': '960.00', 'paidTotal': '0.00', 'outstanding': '960.00', 'canIssue': canIssue, 'blockers': <String>[],
  'lines': <dynamic>[], 'payments': <dynamic>[], 'seller': {}, 'buyer': {'shopName': 'Corner Store'}, 'totals': {},
};

Widget host(Widget page, AuthUser user, Server server, {FakePdf? pdf, Map<String, dynamic>? approvals, ThemeData? theme}) {
  final router = GoRouter(routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child),
    routes: [GoRoute(path: '/', builder: (_, __) => page)])]);
  return ProviderScope(
    overrides: [
      authUserProvider.overrideWithValue(user),
      dioProvider.overrideWithValue(Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server),
      agencyProvider.overrideWith((ref) async => {'displayName': 'SRS Agency'}),
      approvalsProvider.overrideWith((ref) async => approvals ?? {'total': 0}),
      requestCountsProvider.overrideWith((ref) async => <String, dynamic>{}),
      pdfActionsProvider.overrideWithValue(pdf ?? FakePdf()),
    ],
    child: MaterialApp.router(routerConfig: router, theme: theme ?? ThemeData(useMaterial3: true)),
  );
}

void size(WidgetTester t, double w, [double h = 1800]) { t.view.physicalSize = Size(w, h); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); }

void main() {
  group('navigation per role mirrors the web nav', () {
    for (final (user, shown, hidden) in [
      (adminUser, ['Godown Stock', 'Users', 'Customers', 'Agency Profile', 'Create Bill', 'Routes', 'My Profile'], ['Office Staff', 'Salesmen', 'Bill Requests']),   // one Users entry; the types are its filters
      (officeUser, ['Godown Stock', 'Customers', 'Categories', 'Brands', 'Manufacturers', 'Create Bill', 'Routes'], ['Users', 'Agency Profile', 'Bill Requests']),   // Agency Profile editing is Admin-only
      (salesUser, ['Orders', 'My Profile', 'Routes', 'Create Bill'], ['Godown Stock', 'Users', 'Pricing', 'Agency Profile', 'Bill Requests']),
      (customerUser, ['My Orders', 'Products', 'My Profile', 'Shop'], ['Create Bill', 'Godown Stock', 'Users', 'Pricing', 'Categories', 'Brands', 'Manufacturers', 'Agency Profile', 'Routes']),
    ]) {
      testWidgets(user.role, (t) async {
        size(t, 1280, 2600);
        await t.pumpWidget(host(const Text('page'), user, Server({})));
        await t.pumpAndSettle();
        for (final s in shown) { expect(find.text(s), findsWidgets, reason: '${user.role} should see $s'); }
        for (final s in hidden) { expect(find.text(s), findsNothing, reason: '${user.role} must not see $s'); }
      });
    }
  });

  group('Gate enforces the permission boundary', () {
    testWidgets('a salesman is refused a stock page', (t) async {
      size(t, 390);
      await t.pumpWidget(host(const Gate(anyOf: ['inventory:read'], child: Text('SECRET')), salesUser, Server({})));
      await t.pumpAndSettle();
      expect(find.text('SECRET'), findsNothing);
    });
    testWidgets('hideFor hides from the listed role only', (t) async {
      size(t, 390);
      await t.pumpWidget(host(const Gate(hideFor: ['SALESMAN'], child: Text('MASTERS')), officeUser, Server({})));
      await t.pumpAndSettle();
      expect(find.text('MASTERS'), findsOneWidget);
      await t.pumpWidget(host(const Gate(hideFor: ['SALESMAN'], child: Text('MASTERS')), salesUser, Server({})));
      await t.pumpAndSettle();
      expect(find.text('MASTERS'), findsNothing);
    });
  });

  group('invoice PDF: preview, download and print use the server PDF', () {
    testWidgets('Print, Download and Open send the fetched server bytes to the matching action', (t) async {
      size(t, 390, 2000);
      final pdf = FakePdf();
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice()}), pdf: pdf));
      await t.pumpAndSettle();
      for (final label in ['Print', 'Download PDF', 'Open PDF']) {
        await t.ensureVisible(find.text(label)); await t.tap(find.text(label)); await t.pumpAndSettle();
      }
      expect(pdf.events, ['fetch:inline', 'print:Invoice-SRS-001.pdf', 'fetch:download', 'save:Invoice-SRS-001.pdf', 'fetch:inline', 'view:Invoice-SRS-001.pdf']);
      expect(pdf.last, [37, 80, 68, 70]);
      expect(t.takeException(), isNull);
    });

    testWidgets('the seller card shows the bank details the API resolved for the invoice, and no bank rows when none were saved', (t) async {
      size(t, 390, 2400);
      final withBank = {...invoice(), 'agency': {'displayName': 'SRS Agencies', 'bankName': 'Test Bank', 'bankAccountNumber': '100200300400', 'bankIfsc': 'TEST0ABC123'}};
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': withBank}), pdf: FakePdf()));
      await t.pumpAndSettle();
      for (final shown in ['Test Bank', '100200300400', 'TEST0ABC123']) { expect(find.text(shown), findsOneWidget, reason: shown); }
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': {...invoice(), 'agency': {'displayName': 'SRS Agencies'}}}), pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.text('Account Number'), findsNothing);
      expect(find.text('IFSC Code'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('a draft offers Edit and Issue to managers; Issue posts to the server', (t) async {
      size(t, 390, 2000);
      final server = Server({'/invoices/i1': invoice(status: 'DRAFT')});
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, server, pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.text('Edit draft'), findsOneWidget);
      await t.ensureVisible(find.text('Issue invoice')); await t.tap(find.text('Issue invoice')); await t.pumpAndSettle();
      expect(server.posts('/invoices/i1/issue'), hasLength(1));
    });

    testWidgets('a draft that cannot be issued has Issue disabled', (t) async {
      size(t, 390, 2000);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice(status: 'DRAFT', canIssue: false)}), pdf: FakePdf()));
      await t.pumpAndSettle();
      final btn = t.widget<ButtonStyleButton>(find.ancestor(of: find.text('Issue invoice'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first);
      expect(btn.onPressed, isNull);
    });

    for (final u in [salesUser, customerUser]) {
      testWidgets('${u.role} can view/print but has no issue, pay or cancel controls', (t) async {
        size(t, 390, 2000);
        await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), u, Server({'/invoices/i1': invoice()}), pdf: FakePdf()));
        await t.pumpAndSettle();
        expect(find.text('Print'), findsOneWidget);
        expect(find.text('Open PDF'), findsOneWidget);
        for (final x in ['Issue invoice', 'Record payment', 'Cancel invoice', 'Edit draft']) { expect(find.text(x), findsNothing); }
      });
    }

    testWidgets('only an admin (invoice:cancel) can cancel an issued invoice', (t) async {
      size(t, 390, 2000);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice()}), pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.text('Cancel invoice'), findsNothing);
      expect(find.text('Record payment'), findsOneWidget);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), adminUser, Server({'/invoices/i1': invoice()}), pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.text('Cancel invoice'), findsOneWidget);
    });

    testWidgets('a failed PDF fetch shows an error and the screen survives', (t) async {
      size(t, 390, 2000);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice()}), pdf: _FailingPdf()));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Print')); await t.tap(find.text('Print')); await t.pumpAndSettle();
      expect(find.text('Print'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('lists: loading, empty, error and retry', () {
    testWidgets('invoices list shows rows for managers, empty state without create for salesmen', (t) async {
      size(t, 390);
      final rows = Server({'/invoices': {'items': [{'id': 'i1', 'invoiceNumber': 'SRS/001', 'shopName': 'Corner Store', 'amountPayable': '960.00', 'invoiceDate': '2026-11-16', 'sourceType': 'MANUAL', 'displayStatus': 'ISSUED'}], 'total': 1, 'issuedTotal': '960.00'}});
      await t.pumpWidget(host(const InvoicesScreen(), officeUser, rows));
      await t.pumpAndSettle();
      expect(find.text('SRS/001'), findsOneWidget);
      expect(find.text('New manual invoice'), findsOneWidget);
      await t.pumpWidget(host(const InvoicesScreen(), salesUser, Server({'/invoices': {'items': <dynamic>[], 'total': 0, 'issuedTotal': '0'}})));
      await t.pumpAndSettle();
      expect(find.text('No invoices match'), findsOneWidget);
      expect(find.text('New manual invoice'), findsNothing);
    });

    testWidgets('an error shows a retry that refetches', (t) async {
      size(t, 390);
      final server = Server({});
      await t.pumpWidget(host(const InvoicesScreen(), officeUser, server));
      await t.pumpAndSettle();
      final retry = find.text('Try again');
      expect(retry, findsWidgets);
      final before = server.calls.length;
      await t.tap(retry.first); await t.pumpAndSettle();
      expect(server.calls.length, greaterThan(before));
    });
  });

  group('godown stock category filter', () {
    testWidgets('tapping a category refetches with that category', (t) async {
      size(t, 390, 2000);
      final server = Server({'/inventory/stock': {'items': [], 'total': 0, 'categories': [{'id': 'c1', 'name': 'Biscuits', 'products': 3}, {'id': 'c2', 'name': 'Oil', 'products': 2}], 'summary': {}}});
      await t.pumpWidget(host(const GodownStockScreen(), officeUser, server));
      await t.pumpAndSettle();
      await t.tap(find.text('Biscuits (3)')); await t.pumpAndSettle();
      expect(server.calls.where((c) => c.path == '/inventory/stock').last.queryParameters['categoryId'], 'c1');
    });
  });

  group('orders', () {
    testWidgets('customer does not get the manager Reservations tab', (t) async {
      size(t, 390);
      await t.pumpWidget(host(const OrdersScreen(), customerUser, Server({'/orders': {'items': [], 'total': 0}})));
      await t.pumpAndSettle();
      expect(find.text('Reservations'), findsNothing);
      expect(t.takeException(), isNull);
    });
    testWidgets('office staff see Reservations', (t) async {
      size(t, 390);
      await t.pumpWidget(host(const OrdersScreen(), officeUser, Server({'/orders': {'items': [], 'total': 0}})));
      await t.pumpAndSettle();
      expect(find.text('Reservations'), findsOneWidget);
    });
  });

  group('responsive: no overflow at 320, 360, 390, 768 and 1024', () {
    for (final w in [320.0, 360.0, 390.0, 768.0, 1024.0]) {
      testWidgets('invoice detail and list at $w', (t) async {
        size(t, w, 1800);
        await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), adminUser, Server({'/invoices/i1': invoice()}), pdf: FakePdf()));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'detail overflow at $w');
        await t.pumpWidget(host(const InvoicesScreen(), adminUser, Server({'/invoices': {'items': [{'id': 'i1', 'invoiceNumber': 'SRS/001', 'shopName': 'A very long shop name that keeps going and going', 'amountPayable': '9600000.00', 'invoiceDate': '2026-11-16', 'sourceType': 'ORDER', 'orderNumber': 'ORD-000123', 'displayStatus': 'PARTIALLY_PAID'}], 'total': 1, 'issuedTotal': '1.00'}})));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'list overflow at $w');
      });
    }
  });
}
