// ignore_for_file: avoid_print
// Renders real Flutter screens to PNG (MOCKED API, fictional data). Run: flutter test tool/shots_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/design/theme.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';
import '../test/role_parity_test.dart' show Server, host, officeUser, adminUser, salesUser, customerUser, size;
import '../test/stock_card_test.dart' show row;
import '../test/role_parity_test.dart' show invoice;
import 'package:inaivo/features/orders/orders_screens.dart';
import 'package:inaivo/features/orders/returns_closing_screens.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';
import 'package:inaivo/features/routes/routes_screen.dart';
import 'package:inaivo/features/dispatch/dispatch_screens.dart';
import 'package:inaivo/features/requests/requests_screens.dart';
import 'package:inaivo/features/admin/approvals_screen.dart';
import 'package:inaivo/features/admin/password_resets_screen.dart';
import 'package:inaivo/features/admin/agency_screen.dart';
import 'package:inaivo/features/admin/my_profile_screen.dart';
import 'package:inaivo/features/admin/change_password_screen.dart';
import 'package:inaivo/features/users/user_form_screen.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'package:inaivo/features/catalogue/product_form_screen.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';
import 'package:inaivo/features/catalogue/masters_screen.dart';

bool _anek = false;
Future<void> _font() async {
  final l = FontLoader('Roboto');
  for (final f in ['Regular', 'Medium', 'Bold']) {
    l.addFont(File('/Users/rathish/flutter/bin/cache/artifacts/material_fonts/Roboto-$f.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
  }
  await l.load();
  // Anek Latin (the app's face) from /tmp/fontchk when present; both weights registered as one family, bold is the real 700 file.
  final a = File('/tmp/fontchk/aneklatin400.ttf'), b = File('/tmp/fontchk/aneklatin700.ttf');
  if (a.existsSync() && b.existsSync()) { final f = FontLoader('AnekLatin')..addFont(a.readAsBytes().then((x) => ByteData.view(x.buffer))); await f.load(); final g = FontLoader('AnekLatinBold')..addFont(b.readAsBytes().then((x) => ByteData.view(x.buffer))); await g.load(); _anek = true; }
  final i = FontLoader('MaterialIcons')..addFont(File('/Users/rathish/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytes().then((b) => ByteData.view(b.buffer)));
  await i.load();
}

ThemeData _theme() { final th = inaivoTheme(); return th.copyWith(textTheme: th.textTheme.apply(fontFamily: _anek ? 'AnekLatin' : 'Roboto'), primaryTextTheme: th.primaryTextTheme.apply(fontFamily: _anek ? 'AnekLatin' : 'Roboto'),
  filledButtonTheme: FilledButtonThemeData(style: th.filledButtonTheme.style!.copyWith(textStyle: WidgetStatePropertyAll(TextStyle(fontFamily: _anek ? 'AnekLatin' : 'Roboto', fontSize: 15, fontWeight: FontWeight.w500)))),
  outlinedButtonTheme: OutlinedButtonThemeData(style: th.outlinedButtonTheme.style!.copyWith(textStyle: WidgetStatePropertyAll(TextStyle(fontFamily: _anek ? 'AnekLatin' : 'Roboto', fontSize: 15, fontWeight: FontWeight.w500))))); }

Future<void> _shot(WidgetTester t, String name) async {
  await t.runAsync(() async {
    final ro = t.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    final img = await ro.toImage(pixelRatio: 2);
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory('/tmp/flutter-shots').createSync(recursive: true);
    File('/tmp/flutter-shots/$name.png').writeAsBytesSync(bd!.buffer.asUint8List());
  });
}


Future<void> snap(WidgetTester t, Widget page, user, Map<String, Object> routes, String name, {List<double> widths = const [390, 768], double h = 1400, Map<String, dynamic>? approvals, Future<void> Function(WidgetTester)? after}) async {
  for (final w in widths) {
    await t.runAsync(_font);
    size(t, w, h);
    await t.pumpWidget(host(page, user, Server({'/files/download-urls': {'items': [], 'missing': []}, ...routes}), approvals: approvals, theme: _theme()));
    try { await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 4)); } catch (_) {/* animation or pending request: capture as is */}
    if (after != null) await after(t);
    final ex = t.takeException();
    await _shot(t, '$name-${w.toInt()}'); if (ex != null && !'$ex'.contains('Failed to load font')) fail('$name@$w exception: $ex');
  }
}

/// Runs a screenshot test; google_fonts cannot download Anek Latin inside `flutter test`, so those errors are ignored and Roboto (loaded above) is the fallback face.
void shotTest(String name, Future<void> Function(WidgetTester) body) => testWidgets(name, (t) async {
  final errors = <Object>[];
  await runZonedGuarded(() => body(t), (e, st) { if (!'$e'.contains('Failed to load font')) errors.add(e); });
  expect(errors, isEmpty);
});

final _approver = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [...adminUser.permissions, 'product:approve', 'user:reset-password']);

void main() {
  shotTest('inventory', (t) async {
    await snap(t, const MovementsScreen(), officeUser, {'/inventory/movements': {'total': 3, 'items': [
      {'productName': 'Coca-Cola 600ml', 'movementType': 'INWARD_APPROVED', 'quantityDeltaPieces': 480, 'location': '[DEMO] Main godown', 'createdAt': '2026-11-20T05:00:00Z', 'createdByName': 'Olivia Office', 'notes': 'Supplier invoice 4471'},
      {'productName': 'Sparkle Orange 1L', 'movementType': 'VEHICLE_LOAD_OUT', 'quantityDeltaPieces': -120, 'location': '[DEMO] Main godown', 'createdAt': '2026-11-21T06:30:00Z', 'createdByName': 'Olivia Office', 'notes': null},
      {'productName': 'Very Long Product Name Mango Fruit Drink Family Pack 2.25L', 'movementType': 'DAMAGE_WRITE_OFF', 'quantityDeltaPieces': -6, 'location': 'Tempo 1', 'createdAt': '2026-11-22T09:00:00Z', 'createdByName': 'Admin', 'notes': 'Dropped while unloading at the shop'}]}}, 'inv-movements');
    await snap(t, const AdjustmentsScreen(), adminUser, {'/inventory/adjustments': {'total': 2, 'items': [
      {'id': 'a1', 'adjustmentNumber': 'ADJ-0007', 'kind': 'DAMAGE', 'status': 'PENDING', 'productName': 'Coca-Cola 600ml', 'location': '[DEMO] Main godown', 'quantityPieces': 30, 'cases': 1, 'loosePieces': 6, 'reason': 'Water damage in the rain', 'requestedAt': '2026-11-22T05:00:00Z', 'requestedByName': 'Olivia Office', 'reviewNote': null},
      {'id': 'a2', 'adjustmentNumber': 'ADJ-0006', 'kind': 'CORRECTION_ADD', 'status': 'APPROVED', 'productName': 'Sparkle Orange 1L', 'location': 'Tempo 1', 'quantityPieces': 12, 'cases': 1, 'loosePieces': 0, 'reason': 'Count correction', 'requestedAt': '2026-11-20T05:00:00Z', 'requestedByName': 'Olivia Office', 'reviewNote': 'Verified'}]}}, 'inv-adjustments');
    await snap(t, const ReportsScreen(), adminUser, {'/inventory/reconciliation': {'ok': true, 'checked': 42, 'mismatches': []}, '/inventory/reports/products': [
      {'productName': 'Coca-Cola 600ml', 'godownPieces': 3610, 'vehiclePieces': 240, 'totalPieces': 3850, 'inwardPieces': 480, 'damagedPieces': 6, 'shortagePieces': 0},
      {'productName': 'Sparkle Orange 1L', 'godownPieces': 120, 'vehiclePieces': 0, 'totalPieces': 120, 'inwardPieces': 0, 'damagedPieces': 0, 'shortagePieces': 2}]}, 'inv-reports');
    await snap(t, const InwardsScreen(), officeUser, {'/inventory/inwards': {'total': 2, 'items': [
      {'id': 'w1', 'inwardNumber': 'INW-0012', 'inwardDate': '2026-11-20', 'supplier': 'Sparkle Beverages Pvt Ltd', 'status': 'PENDING', 'itemCount': 4, 'totalPieces': 960, 'submittedByName': 'Olivia Office'},
      {'id': 'w2', 'inwardNumber': 'INW-0011', 'inwardDate': '2026-11-12', 'supplier': null, 'status': 'APPROVED', 'itemCount': 1, 'totalPieces': 240, 'submittedByName': 'Olivia Office'}]}}, 'inv-inwards');
    await snap(t, const GodownStockScreen(), officeUser, {'/inventory/stock': {'total': 3, 'categories': [{'id': 'c1', 'name': 'Drinks', 'products': 2}], 'summary': {'products': 3, 'totalPieces': 4000, 'low': 1, 'outOfStock': 1}, 'items': [
      row('p1', 'Coca-Cola 600ml'), row('p2', 'Sparkle Orange 1L', total: 8, low: 12, status: 'LOW_STOCK'), row('p3', 'Mango Drink', total: 0, status: 'OUT_OF_STOCK', reserved: 0)]}, '/products': <dynamic>[]}, 'inv-godown');
  });

  shotTest('business', (t) async {
    Map<String, Object> pg(List<Map<String, dynamic>> l, [Map<String, dynamic> extra = const {}]) => {'items': l, 'total': l.length, ...extra};
    await snap(t, const OrdersScreen(), officeUser, {'/orders': pg([
      {'id': 'o1', 'orderNumber': 'ORD-0041', 'shopName': 'Corner Store', 'status': 'CONFIRMED', 'orderDate': '2026-11-28', 'createdAt': '2026-11-28T05:00:00Z', 'grandTotal': '12480.00', 'lineCount': 6, 'totalPieces': 480, 'orderType': 'CUSTOMER', 'sourceType': 'APP'},
      {'id': 'o2', 'orderNumber': 'ORD-0040', 'shopName': 'Sri Murugan Provision Stores and General Merchants', 'status': 'DELIVERED', 'orderDate': '2026-11-26', 'createdAt': '2026-11-26T05:00:00Z', 'grandTotal': '960.00', 'lineCount': 1, 'totalPieces': 24, 'orderType': 'CUSTOMER', 'sourceType': 'APP'}])}, 'biz-orders');
    await snap(t, const InvoicesScreen(), officeUser, {'/invoices': pg([invoice(), {...invoice(status: 'DRAFT'), 'id': 'i2', 'shopName': 'Annai Traders'}, {...invoice(), 'id': 'i3', 'invoiceNumber': 'SRS/002', 'displayStatus': 'PAID', 'paidTotal': '960.00', 'outstanding': '0.00', 'shopName': 'Kumar Stores'}], {'issuedTotal': '1920.00'})}, 'biz-invoices');
    await snap(t, const RoutesScreen(), officeUser, {'/routes': [
      {'id': 'r1', 'name': 'Kallakurichi North', 'code': 'KN', 'active': true, 'vehicleName': 'Tempo 1', 'registrationNumber': 'TN 30 AB 1234', 'salesmanNames': ['Sana Salesman'], 'stopCount': 12, 'customerCount': 12, 'description': 'Market street to bus stand'},
      {'id': 'r2', 'name': 'Chinnasalem', 'code': 'CS', 'active': false, 'vehicleName': null, 'salesmanNames': [], 'stopCount': 0, 'customerCount': 0, 'description': null}], '/inventory/vehicles': <dynamic>[], '/users': pg([])}, 'biz-routes');
    await snap(t, const DispatchesScreen(), officeUser, {'/dispatches': pg([
      {'id': 'd1', 'dispatchNumber': 'DSP-0003', 'status': 'CONFIRMED', 'dispatchDate': '2026-11-29', 'vehicleName': 'Tempo 1', 'registrationNumber': 'TN 30 AB 1234', 'salesmanName': 'Sana Salesman', 'invoiceCount': 8, 'shopCount': 6, 'totalPieces': 960, 'routeNames': 'Kallakurichi North', 'invoiceTotal': '24800.00', 'createdAt': '2026-11-29T05:00:00Z'}])}, 'biz-dispatches');
    await snap(t, const ReturnsScreen(), officeUser, {'/returns': pg([
      {'id': 'rt1', 'returnNumber': 'RET-0005', 'status': 'REQUESTED', 'shopName': 'Corner Store', 'orderNumber': 'ORD-0040', 'requestedAt': '2026-11-30T05:00:00Z', 'lineCount': 2, 'quantityPieces': 12, 'stage': 'REQUESTED', 'reason': 'Damaged in transit'}]), '/returns/eligible': <dynamic>[]}, 'biz-returns');
    await snap(t, const ClosingScreen(), salesUser, {'/closings': pg([
      {'id': 'c1', 'closingNumber': 'CLS-0009', 'status': 'SUBMITTED', 'stage': 'AWAITING_REVIEW', 'registrationNumber': 'TN 15 AB 1234', 'closingDate': '2026-11-30', 'salesmanName': 'Sana Salesman', 'vehicleName': 'Tempo 1', 'varianceLines': 0, 'variancePieces': 0, 'submittedAt': '2026-11-30T14:00:00Z'}]), '/closings/preview': {'items': <dynamic>[], 'today': '2026-12-01'}}, 'biz-closing');
    await snap(t, const BillRequestsScreen(), officeUser, {'/bill-requests': pg([
      {'id': 'b1', 'requestNumber': 'BR-0012', 'status': 'PENDING', 'shopName': 'Annai Traders', 'salesmanName': 'Sana Salesman', 'lineCount': 3, 'requestedAt': '2026-11-30T05:00:00Z', 'awaitingReview': true, 'editable': false}])}, 'biz-billreq');
    await snap(t, const CustomerRequestsScreen(), officeUser, {'/customer-requests': pg([
      {'id': 'cr1', 'requestNumber': 'CR-0004', 'requestType': 'NEW_CUSTOMER', 'status': 'PENDING', 'shopName': 'New Vinayaga Stores', 'salesmanName': 'Sana Salesman', 'requestedAt': '2026-11-30T05:00:00Z', 'city': 'Kallakurichi'}])}, 'biz-custreq');
  });

  shotTest('admin', (t) async {
    await snap(t, const ApprovalsScreen(), _approver, {}, 'adm-approvals', approvals: {'total': 5, 'stockInwards': 2,
      'products': [{'id': 'p9', 'name': 'Mango Fruit Drink 250ml', 'productCode': 'MFD250', 'createdByName': 'Olivia Office', 'createdAt': '2026-11-29T05:00:00Z'}],
      'prices': [{'id': 'pp1', 'productId': 'p1', 'productName': 'Coca-Cola 600ml', 'productCode': 'COCA', 'createdByName': 'Olivia Office', 'createdAt': '2026-11-29T05:00:00Z', 'pieceMrp': '40.00', 'caseMrp': '480.00', 'retailerCasePrice': '420.00', 'currentRetailerCasePrice': '410.00'}],
      'changeRequests': [{'id': 'cr1', 'productId': 'p1', 'productName': 'Coca-Cola 600ml', 'productCode': 'COCA', 'requestType': 'Product Modification', 'requestedByName': 'Olivia Office', 'createdAt': '2026-11-29T05:00:00Z', 'status': 'PENDING', 'conflict': false,
        'changes': [{'label': 'Pieces per case', 'current': 24, 'requested': 12}]}]});
    await snap(t, const PasswordResetsScreen(), _approver, {'/password-reset-requests': [
      {'id': 'pr1', 'fullName': 'Sana Salesman', 'role': 'SALESMAN', 'phone': '9876543210', 'status': 'PENDING', 'requestedAt': '2026-11-30T05:00:00Z', 'requestedPhone': '9876543210', 'codeActive': false}], '/password-reset-requests/count': {'pending': 1}}, 'adm-resets');
    await snap(t, const AgencyScreen(), adminUser, {'/agency': {'displayName': 'SRS Agency', 'legalName': 'SRS Agencies'}}, 'adm-agency');
    await snap(t, const MyProfileScreen(), adminUser, {'/auth/me': {'id': '1', 'fullName': 'Admin', 'role': 'ADMIN', 'phone': '1', 'email': 'admin@example.com'}}, 'adm-profile');
    await snap(t, const ChangePasswordScreen(), adminUser, {}, 'adm-password');
  });

  shotTest('details-and-states', (t) async {
    Map<String, Object> pg(List<Map<String, dynamic>> l) => {'items': l, 'total': l.length};
    final inv = {...invoice(), 'lines': [
      {'lineNo': 1, 'lineType': 'PRODUCT', 'productName': 'Coca-Cola 600ml 24qty', 'quantityPieces': 48, 'piecesPerCase': 24, 'pieceRate': '20.00', 'ratePerCase': '480.00', 'lineTotal': '960.00', 'pieceMrp': '20.00'}],
      'totals': {'subtotal': '960.00', 'total': '960.00', 'roundOff': '0.00', 'grandTotal': '960.00'}, 'payments': [], 'seller': {'displayName': 'SRS Agency', 'legalName': 'SRS Agencies', 'phone': '9000000000'}};
    await snap(t, const InvoiceDetailScreen(id: 'i1'), officeUser, {'/invoices/i1': inv}, 'det-invoice');
    await snap(t, const OrderDetailScreen(id: 'o1'), officeUser, {'/orders/o1': {'id': 'o1', 'orderNumber': 'ORD-0041', 'shopName': 'Corner Store', 'orderType': 'CUSTOMER', 'status': 'CONFIRMED', 'orderDate': '2026-11-28T05:00:00Z', 'grandTotal': '960.00', 'items': [
      {'productId': 'p1', 'productName': 'Coca-Cola 600ml', 'productCode': 'COCA', 'unitName': 'Case', 'orderedQuantity': 2, 'pieceQuantity': 48, 'unitPrice': '480.00', 'lineTotal': '960.00', 'fulfilledPieces': 0}], 'fulfilments': [], 'reservationEvents': [], 'notes': null}}, 'det-order');
    await snap(t, const DispatchDetailScreen(id: 'd1'), officeUser, {'/dispatches/d1': {'id': 'd1', 'dispatchNumber': 'DSP-0003', 'status': 'CONFIRMED', 'dispatchDate': '2026-11-29', 'vehicleName': 'Tempo 1', 'registrationNumber': 'TN 30 AB 1234', 'salesmanName': 'Sana Salesman', 'totals': {'invoiceCount': 2, 'shopCount': 2, 'totalPieces': 96}, 'shops': [], 'products': [], 'items': [], 'events': [], 'warnings': [], 'notifications': []}}, 'det-dispatch');
    await snap(t, const OrdersScreen(), officeUser, {'/orders': pg([])}, 'state-orders-empty');
    await snap(t, const InvoicesScreen(), officeUser, {}, 'state-invoices-error');
    await snap(t, const InwardsScreen(), officeUser, {'/inventory/inwards': pg([])}, 'state-inwards-empty');
  });

  shotTest('masters', (t) async {
    Map<String, dynamic> m(String id, String n, {bool on = true, String? ci, String? c, String? mi, String? mk, String? d}) => {'id': id, 'name': n, 'active': on, 'productCount': on ? 6 : 2, 'description': d, 'categoryId': ci, 'category': c, 'manufacturerId': mi, 'manufacturer': mk};
    final routes = <String, Object>{
      '/masters/categories': [m('c1', 'Soft Drinks', d: 'Colas, lemon and orange sodas'), m('c2', 'Energy Drinks', on: false, d: 'Retired range')],
      '/masters/manufacturers': [m('m1', 'Kali Beverages'), m('m2', 'Old Bottling Co', on: false)],
      '/masters/brands': [m('b1', 'Sprite', ci: 'c1', c: 'Soft Drinks', mi: 'm1', mk: 'Kali Beverages'), m('b2', 'Blaze', ci: 'c2', c: 'Energy Drinks', mi: 'm1', mk: 'Kali Beverages'), m('b3', 'Retired Cola', on: false, ci: 'c1', c: 'Soft Drinks', mi: 'm1', mk: 'Kali Beverages')]};
    final masterAdmin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [...adminUser.permissions, 'master:write', 'master:deactivate']);
    final masterOffice = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: [...officeUser.permissions, 'master:write']);
    await snap(t, const MastersScreen(kind: 'categories'), masterAdmin, routes, 'mst-categories-admin');
    await snap(t, const MastersScreen(kind: 'brands'), masterAdmin, routes, 'mst-brands-admin');
    await snap(t, const MastersScreen(kind: 'manufacturers'), masterOffice, routes, 'mst-manufacturers-office');
    await snap(t, const MastersScreen(kind: 'brands'), masterAdmin, routes, 'mst-deactivate-confirm', widths: const [390], after: (t) async { await t.tap(find.widgetWithText(OutlinedButton, 'Deactivate').first); await t.pumpAndSettle(); });
    await snap(t, const MastersScreen(kind: 'categories'), salesUser, routes, 'mst-categories-salesman', widths: const [390]);
    await snap(t, const MastersScreen(kind: 'categories'), customerUser, routes, 'mst-categories-customer', widths: const [390]);
  });

  shotTest('forms', (t) async {
    final loc = {'/inventory/locations': [{'id': 'l1', 'name': 'Main godown', 'active': true}], '/products': <dynamic>[], '/inventory/vehicles': <dynamic>[]};
    await snap(t, const InwardFormScreen(), officeUser, loc, 'form-inward');
    await snap(t, const LoadFormScreen(), officeUser, loc, 'form-load');
    await snap(t, const UserFormScreen(), adminUser, {}, 'form-user');
    await snap(t, const ProductFormScreen(), adminUser, {'/categories': <dynamic>[], '/brands': <dynamic>[], '/manufacturers': <dynamic>[]}, 'form-product');
    await snap(t, const InvoiceEditorScreen(), officeUser, {'/sales/customers': <dynamic>[], '/orders/catalogue': <dynamic>[]}, 'form-invoice');
    await snap(t, const DispatchScreen(), officeUser, {'/dispatches/vehicles': <dynamic>[], '/routes': <dynamic>[], '/dispatches/eligible-invoices': {'items': <dynamic>[]}}, 'form-dispatch');
    await snap(t, const BillRequestEditScreen(), salesUser, {'/orders/catalogue': <dynamic>[], '/sales/customers': <dynamic>[]}, 'form-billreq');
    await snap(t, const ShopScreen(), customerUser, {'/orders/catalogue': <dynamic>[]}, 'cust-shop');
    await snap(t, const MyStockScreen(), salesUser, {'/inventory/my-stock': {'items': <dynamic>[], 'total': 0, 'vehicle': null}}, 'sales-mystock');
  });
}
