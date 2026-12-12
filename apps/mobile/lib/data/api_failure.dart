import 'package:dio/dio.dart';

const kNetworkMessage = 'Unable to connect to the INAIVO server. Please check your connection and try again.';
/// A timeout is not "no connection": the free server sleeps when idle and can need up to a minute to wake. The request was sent; trying again is safe.
const kSlowServerMessage = 'The INAIVO server is taking longer than usual to respond. It may be waking up after being idle. Please try again.';

/// The server answered "no such route" (its framework-level 404, code HTTP_ERROR), which is different from "this record does not exist" (code NOT_FOUND):
/// this app is newer than the server it talks to. Say so, instead of a bare "Not Found" that looks like missing data.
const kServerMissingFeatureMessage = 'This feature is not available on the INAIVO server yet: the server is running an older version than this app, and it needs to be updated. Nothing is wrong with your data or your sign-in.';
const kServerMissingFeatureCode = 'SERVER_FEATURE_MISSING';

enum FailureKind { network, unauthorized, rateLimited, server, other }

/// What went wrong with a request, in terms the UI can act on. A network failure never means "your session is invalid".
class ApiFailure implements Exception {
  final FailureKind kind;
  final String message;
  final String? code;
  const ApiFailure(this.kind, this.message, {this.code});
  const ApiFailure.network() : this(FailureKind.network, kNetworkMessage);
  bool get isNetwork => kind == FailureKind.network;
  @override String toString() => 'ApiFailure($kind)';  // never include request bodies: they may hold passwords

  static ApiFailure from(Object e) {
    if (e is ApiFailure) return e;
    if (e is DioException) {
      final status = e.response?.statusCode;
      if (status == null) {   // the server sent no answer: timeout, refused, DNS, TLS, or (in a browser) a CORS refusal
        final slow = e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout || e.type == DioExceptionType.sendTimeout;
        return slow ? const ApiFailure(FailureKind.network, kSlowServerMessage) : const ApiFailure.network();
      }
      final data = e.response?.data;
      final msg = data is Map && data['message'] is String ? data['message'] as String : 'Request failed';
      final code = data is Map && data['code'] is String ? data['code'] as String : null;
      if (status == 404 && code == 'HTTP_ERROR') return const ApiFailure(FailureKind.other, kServerMissingFeatureMessage, code: kServerMissingFeatureCode);
      if (status == 401) return ApiFailure(FailureKind.unauthorized, msg, code: code);
      if (status == 429) return ApiFailure(FailureKind.rateLimited, msg, code: code);
      if (status >= 500 && code != null && (code.startsWith('STORAGE_') || code == 'LOCAL_STORAGE_READ_ONLY')) return ApiFailure(FailureKind.server, msg, code: code);   // storage problems (not set up, unreachable, or refused by the read-only local setup) carry a message the person can act on
      if (status >= 500) return const ApiFailure(FailureKind.server, 'The INAIVO server had a problem. Please try again in a moment.');
      return ApiFailure(FailureKind.other, msg, code: code);
    }
    return const ApiFailure(FailureKind.other, 'Something went wrong. Please try again.');
  }

  /// Message for the sign-in form.
  String get signInMessage => switch (kind) {
    FailureKind.unauthorized => 'That phone number, email or password is not correct.',
    _ => message,
  };
}
