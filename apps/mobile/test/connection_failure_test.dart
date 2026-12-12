import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_failure.dart';

// A server that cannot be reached is never reported as a wrong password, and a slow (sleeping) server is not reported as "no connection".
DioException _e(DioExceptionType t, {int? status, Object? data}) => DioException(requestOptions: RequestOptions(path: '/auth/login'), type: t,
    response: status == null ? null : Response(requestOptions: RequestOptions(path: '/auth/login'), statusCode: status, data: data));

void main() {
  test('wrong credentials (401) are an unauthorized failure with the sign-in message, not a network failure', () {
    final f = ApiFailure.from(_e(DioExceptionType.badResponse, status: 401, data: {'code': 'UNAUTHORIZED', 'message': 'Invalid phone/email or password'}));
    expect(f.kind, FailureKind.unauthorized); expect(f.isNetwork, isFalse);
    expect(f.signInMessage, 'That phone number, email or password is not correct.');
  });
  test('no answer at all (refused, DNS, TLS, browser CORS) is a network failure with the connection message and Retry', () {
    for (final t in [DioExceptionType.connectionError, DioExceptionType.badCertificate, DioExceptionType.unknown]) {
      final f = ApiFailure.from(_e(t)); expect(f.isNetwork, isTrue); expect(f.signInMessage, kNetworkMessage);
    }
  });
  test('a timeout is a network failure that says the server may be waking up, so Retry is offered and nothing says the password is wrong', () {
    for (final t in [DioExceptionType.connectionTimeout, DioExceptionType.receiveTimeout, DioExceptionType.sendTimeout]) {
      final f = ApiFailure.from(_e(t)); expect(f.isNetwork, isTrue); expect(f.signInMessage, kSlowServerMessage); expect(f.signInMessage, isNot(contains('password')));
    }
  });
  test('a server error (500) is a server failure, not a network or credentials failure', () {
    final f = ApiFailure.from(_e(DioExceptionType.badResponse, status: 502)); expect(f.kind, FailureKind.server); expect(f.isNetwork, isFalse);
  });
  test('a failure never carries a request body (passwords) in its text', () {
    expect(ApiFailure.from(_e(DioExceptionType.connectionError)).toString(), isNot(contains('password')));
  });
  test('a route the server does not have (framework 404) is reported as a server that is too old, while a missing record (NOT_FOUND) keeps its own message', () {
    final missing = ApiFailure.from(_e(DioExceptionType.badResponse, status: 404, data: {'code': 'HTTP_ERROR', 'message': 'Not Found'}));
    expect(missing.code, kServerMissingFeatureCode); expect(missing.message, kServerMissingFeatureMessage); expect(missing.isNetwork, isFalse);
    final record = ApiFailure.from(_e(DioExceptionType.badResponse, status: 404, data: {'code': 'NOT_FOUND', 'message': 'Customer not found'}));
    expect(record.message, 'Customer not found'); expect(record.code, 'NOT_FOUND');
  });
}
