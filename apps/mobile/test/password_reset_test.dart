import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/admin/password_resets_screen.dart';
import 'package:inaivo/features/auth/password_reset_request_screen.dart';
import 'package:inaivo/features/auth/reset_with_code_screen.dart';

/// Records every request and answers from a small script: password reset requests, the one-time code, and the admin list.
class Server implements HttpClientAdapter {
  final calls = <(String, String, Object?)>[]; int submitStatus = 202, completeStatus = 204;
  final row = {'id': 'r1', 'status': 'PENDING', 'requestedAt': '2026-11-23T10:00:00Z', 'requestedPhone': '9865882977', 'requestedEmail': null, 'userId': 'u1', 'fullName': 'Sales Person', 'role': 'SALESMAN', 'phone': '9865882977', 'email': null, 'codeActive': false};
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add((o.method, o.path, o.data));
    ResponseBody json(int s, Object d) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/auth/password-reset-requests')) return submitStatus == 202 ? json(202, {'message': 'ok'}) : json(submitStatus, {'code': 'RATE_LIMITED', 'message': 'Too many requests. Please wait and try again.'});
    if (o.path.endsWith('/auth/password-reset/complete')) return completeStatus == 204 ? ResponseBody.fromString('', 204) : json(completeStatus, {'code': 'INVALID_RESET_CODE', 'message': 'That reset code is not valid or has expired. Ask your Admin for a new one.'});
    if (o.path.endsWith('/approve')) return json(200, {'requestId': 'r1', 'code': 'ABCD-2345', 'expiresAt': '2026-11-23T10:30:00Z', 'validMinutes': 30});
    if (o.path.endsWith('/reject')) return ResponseBody.fromString('', 204);
    if (o.path.endsWith('/password-reset-requests/count')) return json(200, {'pending': 1});
    if (o.path.endsWith('/password-reset-requests')) return json(200, [row]);
    return json(404, {'code': 'NOT_FOUND', 'message': 'x'});
  }
  @override void close({bool force = false}) {}
}

Widget host(Server s, Widget screen, {AuthUser? user}) {
  final dio = Dio(BaseOptions(baseUrl: 'http://api.fake/api/v1'))..httpClientAdapter = s;
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => Scaffold(body: screen)),
    GoRoute(path: '/sign-in', builder: (_, __) => const Text('sign-in page')),
    GoRoute(path: '/reset-password', builder: (_, __) => const ResetWithCodeScreen()),
  ]);
  return ProviderScope(overrides: [dioProvider.overrideWithValue(dio), if (user != null) authUserProvider.overrideWithValue(user)],
    child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)));
}

void big(WidgetTester t) { t.view.physicalSize = const Size(1200, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); }
const admin = AuthUser(id: 'a1', fullName: 'Admin User', role: 'ADMIN', phone: '9000000001', permissions: ['user:reset-password', 'product:write']);

void main() {
  test('validation: one field is needed and each must be well formed', () {
    expect(validateResetRequest('', '').form, isNotNull);
    expect(validateResetRequest('12345', '').phone, contains('10-digit'));
    expect(validateResetRequest('', 'nope').email, contains('valid email'));
    expect(validateResetRequest('9865882977', ''), (phone: null, email: null, form: null));
    expect(validateResetRequest('', 'a@b.co'), (phone: null, email: null, form: null));
    expect(validateResetRequest('9865882977', 'a@b.co'), (phone: null, email: null, form: null));
  });

  testWidgets('request screen: title, description, both fields, submit button', (t) async {
    big(t);
    await t.pumpWidget(host(Server(), const PasswordResetRequestScreen())); await t.pumpAndSettle();
    expect(find.text('Request Password Reset'), findsOneWidget);
    expect(find.text('Enter your registered phone number or email address. Your request will be sent to the Admin for verification.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Registered Phone Number'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Registered Email Address'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Submit Reset Request'), findsOneWidget);
  });

  testWidgets('request screen: sends nothing when empty or malformed', (t) async {
    big(t);
    final s = Server();
    await t.pumpWidget(host(s, const PasswordResetRequestScreen())); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Submit Reset Request')); await t.pump();
    expect(find.text('Enter your registered phone number or email address.'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Registered Email Address'), 'bad');
    await t.tap(find.widgetWithText(FilledButton, 'Submit Reset Request')); await t.pump();
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(s.calls, isEmpty);
  });

  testWidgets('request screen: a phone number is submitted and only the generic confirmation is shown', (t) async {
    big(t);
    final s = Server();
    await t.pumpWidget(host(s, const PasswordResetRequestScreen())); await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Registered Phone Number'), '9865882977');
    await t.tap(find.widgetWithText(FilledButton, 'Submit Reset Request')); await t.pumpAndSettle();
    expect(find.text(resetSubmittedMessage), findsOneWidget);
    expect(s.calls.length, 1);
    expect(s.calls.first.$1, 'POST'); expect(s.calls.first.$2, endsWith('/auth/password-reset-requests'));
    expect(s.calls.first.$3, {'phone': '9865882977'});
  });

  testWidgets('request screen: both fields are sent together; a rate limit asks the person to wait', (t) async {
    big(t);
    final s = Server()..submitStatus = 429;
    await t.pumpWidget(host(s, const PasswordResetRequestScreen())); await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Registered Phone Number'), '9865882977');
    await t.enterText(find.widgetWithText(TextField, 'Registered Email Address'), 'a@b.co');
    await t.tap(find.widgetWithText(FilledButton, 'Submit Reset Request')); await t.pumpAndSettle();
    expect(s.calls.first.$3, {'phone': '9865882977', 'email': 'a@b.co'});
    expect(find.textContaining('Too many requests'), findsOneWidget);
    expect(find.text(resetSubmittedMessage), findsNothing);
  });

  testWidgets('reset with code: mismatched passwords never reach the server; success tells the person to sign in', (t) async {
    big(t);
    final s = Server();
    await t.pumpWidget(host(s, const ResetWithCodeScreen())); await t.pumpAndSettle();
    Future<void> fill(String confirm) async {
      await t.enterText(find.widgetWithText(TextField, 'Phone number or email'), '9865882977');
      await t.enterText(find.widgetWithText(TextField, 'Reset code'), 'ABCD-EFGH');
      await t.enterText(find.widgetWithText(TextField, 'New password'), 'My-Own-Secret-77');
      await t.enterText(find.widgetWithText(TextField, 'Confirm new password'), confirm);
      await t.tap(find.widgetWithText(FilledButton, 'Change password')); await t.pumpAndSettle();
    }
    await fill('different');
    expect(find.text('The two passwords do not match'), findsOneWidget);
    expect(s.calls, isEmpty);
    await fill('My-Own-Secret-77');
    expect(find.textContaining('Your password has been changed'), findsOneWidget);
    expect(s.calls.single.$3, {'identifier': '9865882977', 'code': 'ABCD-EFGH', 'newPassword': 'My-Own-Secret-77'});
  });

  testWidgets('reset with code: a bad or expired code shows the server message and stays on the form', (t) async {
    big(t);
    final s = Server()..completeStatus = 400;
    await t.pumpWidget(host(s, const ResetWithCodeScreen())); await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Phone number or email'), '9865882977');
    await t.enterText(find.widgetWithText(TextField, 'Reset code'), 'ABCD-EFGH');
    await t.enterText(find.widgetWithText(TextField, 'New password'), 'My-Own-Secret-77');
    await t.enterText(find.widgetWithText(TextField, 'Confirm new password'), 'My-Own-Secret-77');
    await t.tap(find.widgetWithText(FilledButton, 'Change password')); await t.pumpAndSettle();
    expect(find.textContaining('not valid or has expired'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Change password'), findsOneWidget);
  });

  testWidgets('admin screen: lists pending requests; approve asks first, then shows the one-time code', (t) async {
    big(t);
    final s = Server();
    await t.pumpWidget(host(s, const PasswordResetsScreen(), user: admin)); await t.pumpAndSettle();
    expect(find.text('Sales Person'), findsOneWidget);
    expect(find.textContaining('9865882977'), findsWidgets);
    await t.tap(find.widgetWithText(FilledButton, 'Approve')); await t.pumpAndSettle();
    expect(s.calls.any((c) => c.$2.endsWith('/approve')), isFalse);   // nothing is sent until confirmed
    expect(find.textContaining('Their password is not changed until they use the code'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Approve and issue code')); await t.pumpAndSettle();
    expect(find.byKey(const Key('reset-code')), findsOneWidget);
    expect(find.text('ABCD-2345'), findsOneWidget);
    expect(find.textContaining('shown only once'), findsOneWidget);
  });

  testWidgets('admin screen: reject asks for confirmation before anything is sent', (t) async {
    big(t);
    final s = Server();
    await t.pumpWidget(host(s, const PasswordResetsScreen(), user: admin)); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(OutlinedButton, 'Reject')); await t.pumpAndSettle();
    expect(s.calls.any((c) => c.$2.endsWith('/reject')), isFalse);
    await t.tap(find.widgetWithText(FilledButton, 'Reject request')); await t.pumpAndSettle();
    expect(s.calls.any((c) => c.$2.endsWith('/r1/reject') && c.$1 == 'POST'), isTrue);
  });

  testWidgets('admin screen: anyone without the permission sees nothing and the server is not asked', (t) async {
    big(t);
    final s = Server();
    const office = AuthUser(id: 'o1', fullName: 'Office User', role: 'OFFICE_STAFF', phone: '9000000002', permissions: ['product:write']);
    await t.pumpWidget(host(s, const PasswordResetsScreen(), user: office)); await t.pumpAndSettle();
    expect(find.text('Not available'), findsOneWidget);
    expect(find.text('Sales Person'), findsNothing);
    expect(s.calls, isEmpty);
  });
}
