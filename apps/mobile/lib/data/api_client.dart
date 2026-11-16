import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_failure.dart';
import 'secure_storage.dart';

// API_BASE selects the backend. Defaults: a release build talks to the production API over HTTPS; a debug build on the Android
// emulator reaches the Mac's local backend as 10.0.2.2. Flutter web builds pass --dart-define=API_BASE=http://localhost:5174 (tool/run_web.sh).
const apiBase = String.fromEnvironment('API_BASE', defaultValue: kReleaseMode ? 'https://inaivo.onrender.com' : 'http://10.0.2.2:8000');

/// Paths that must never trigger a refresh-and-retry (they are how a session starts or ends).
bool _isAuthPath(String p) => p.startsWith('/auth/login') || p.startsWith('/auth/refresh') || p.startsWith('/auth/logout');

// Generous on purpose: the free Render plan sleeps when idle and needs ~10-30 s to wake. A wait still ends in a clear error with Retry.
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: '$apiBase/api/v1',
    connectTimeout: const Duration(seconds: 75),   // a sleeping free-plan server measured ~33 s to wake; a shorter limit aborted the first request
    receiveTimeout: const Duration(seconds: 75),
    responseType: ResponseType.json,
  ));
  Future<String?>? refreshing;   // one refresh at a time, shared by every request that failed with 401
  Future<String?> refresh() async {
    final store = ref.read(secureStorageProvider);
    final token = await store.readRefreshToken();
    if (token == null) return null;
    try {
      final plain = Dio(dio.options.copyWith());      // no interceptors: it must not carry the expired token or loop
      final res = await plain.post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': token});
      await store.write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
      return res.data!['accessToken'] as String;
    } on DioException catch (e) {
      final s = e.response?.statusCode;
      if (s == 401 || s == 400) await store.clear();   // the server rejected the refresh token: the session is over
      return null;                                     // anything else (network, 5xx): keep the session and let the caller report it
    }
  }
  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (opt, h) async {
      final token = await ref.read(secureStorageProvider).readAccessToken();
      if (token != null) opt.headers['Authorization'] = 'Bearer $token';
      h.next(opt);
    },
    onError: (err, h) async {
      final req = err.requestOptions;
      if (err.response?.statusCode != 401 || _isAuthPath(req.path) || req.extra['retried'] == true) return h.next(err);
      final fresh = await (refreshing ??= refresh().whenComplete(() => refreshing = null));
      if (fresh == null) return h.next(err);
      req.extra['retried'] = true;
      req.headers['Authorization'] = 'Bearer $fresh';
      try { h.resolve(await dio.fetch<dynamic>(req)); } on DioException catch (e) { h.next(e); }
    },
  ));
  return dio;
});

/// The one place screens talk to the backend. Every failure comes out as an [ApiFailure] with a message fit to show.
class Api {
  final Dio _dio;
  Api(this._dio);

  Future<T> _run<T>(Future<Response<dynamic>> Function() call) async {
    try { return (await call()).data as T; } catch (e) { throw ApiFailure.from(e); }
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _run<dynamic>(() => _dio.get<dynamic>(path, queryParameters: _clean(query)));
  Future<dynamic> post(String path, [Object? body]) => _run<dynamic>(() => _dio.post<dynamic>(path, data: body));
  Future<dynamic> put(String path, [Object? body]) => _run<dynamic>(() => _dio.put<dynamic>(path, data: body));
  Future<dynamic> patch(String path, [Object? body]) => _run<dynamic>(() => _dio.patch<dynamic>(path, data: body));
  Future<dynamic> delete(String path) => _run<dynamic>(() => _dio.delete<dynamic>(path));
  Future<dynamic> postWith(String path, Object? body, {Map<String, String>? headers}) =>
      _run<dynamic>(() => _dio.post<dynamic>(path, data: body, options: Options(headers: headers)));

  /// A binary body (the invoice PDF). Generated on demand by the server and never stored.
  Future<List<int>> bytes(String path, {Map<String, dynamic>? query}) =>
      _run<List<int>>(() => _dio.get<List<int>>(path, queryParameters: _clean(query), options: Options(responseType: ResponseType.bytes)));

  /// Lists come back as JSON arrays.
  Future<List<Map<String, dynamic>>> list(String path, {Map<String, dynamic>? query}) async =>
      ((await get(path, query: query)) as List).cast<Map<String, dynamic>>();
  Future<Map<String, dynamic>> map(String path, {Map<String, dynamic>? query}) async =>
      (await get(path, query: query)) as Map<String, dynamic>;

  static Map<String, dynamic>? _clean(Map<String, dynamic>? q) =>
      q == null ? null : (Map<String, dynamic>.of(q)..removeWhere((_, v) => v == null || v == ''));
}

final apiProvider = Provider<Api>((ref) => Api(ref.watch(dioProvider)));

/// Wakes a sleeping server in the background when the app opens, so the first real request does not pay the whole cold start. Never throws, never blocks.
void wakeServer() {
  try { Dio(BaseOptions(connectTimeout: const Duration(seconds: 90), receiveTimeout: const Duration(seconds: 90))).get('$apiBase/api/v1/capabilities').then((_) {}, onError: (_) {}); } catch (_) {}
}
