import 'package:dio/dio.dart';

const kNetworkMessage = 'Unable to connect to the INAIVO server. Please check your connection and try again.';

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
      if (status == null) return const ApiFailure.network();   // timeout, refused, DNS, CORS: the server was not reached
      final data = e.response?.data;
      final msg = data is Map && data['message'] is String ? data['message'] as String : 'Request failed';
      final code = data is Map && data['code'] is String ? data['code'] as String : null;
      if (status == 401) return ApiFailure(FailureKind.unauthorized, msg, code: code);
      if (status == 429) return ApiFailure(FailureKind.rateLimited, msg, code: code);
      if (status >= 500 && code != null && code.startsWith('STORAGE_')) return ApiFailure(FailureKind.server, msg, code: code);   // file storage problems carry a message the person can act on
      if (status >= 500) return const ApiFailure(FailureKind.server, 'The INAIVO server had a problem. Please try again in a moment.');
      return ApiFailure(FailureKind.other, msg, code: code);
    }
    return const ApiFailure(FailureKind.other, 'Something went wrong. Please try again.');
  }

  /// Message for the sign-in form.
  /// Message for a failed Continue with Google: 401 means the Google proof was rejected, not a wrong password.
  String get googleMessage => switch (kind) {
    FailureKind.unauthorized => 'The Google sign-in could not be verified. Please try again.',
    _ => message,
  };

  String get signInMessage => switch (kind) {
    FailureKind.unauthorized => 'That phone number, email or password is not correct.',
    _ => message,
  };
}
