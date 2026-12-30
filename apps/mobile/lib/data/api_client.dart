import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_failure.dart';
import 'refresh_lock.dart';
import 'secure_storage.dart';

// Which backend a build talks to, decided in ONE place (chooseApiBase) so there is no second default anywhere:
//   1. the INAIVO production API on Render (https://inaivo.onrender.com) is the default for every build: APK, web and `flutter run`;
//   2. --dart-define=API_BASE=<url> aims a DEVELOPMENT build somewhere else on purpose (for example a staging API);
//   3. a release build (the APK) only ever accepts an https API_BASE: anything else (http, localhost, the emulator alias) is ignored and the production API is used,
//      so no installed app can depend on a computer being switched on.
const _productionApi = 'https://inaivo.onrender.com';
String chooseApiBase({required String define, required bool release, required bool web}) {
  final d = define.trim().replaceAll(RegExp(r'/+$'), '');
  if (release) return d.startsWith('https://') ? d : _productionApi;
  return d.isNotEmpty ? d : _productionApi;
}
/// The one browser origin Flutter Web may use in development against the production API (Render allows exactly this origin; see README, "API address of each client").
/// `flutter run -d chrome` without `--web-port 5180` picks a random port, which the API's CORS rule refuses; the browser reports that as "cannot connect".
const kFlutterWebDevOrigin = 'http://localhost:5180';
/// Only for development builds: when the server cannot be reached, say why that may be. Null in a release build, so people never see developer instructions.
///  - aimed at another address: which address was tried;
///  - Flutter Web in development against production from an origin the API does not allow: how to start it so the browser is allowed to call the API.
String? developerNetworkHint({required String base, required bool release, String? webOrigin}) {
  if (release) return null;
  if (base != _productionApi) return 'Developer: the app is calling $base (set with --dart-define=API_BASE) and nothing answered. Check that address, then open $base/api/v1/health/ready.';
  if (webOrigin != null && webOrigin != kFlutterWebDevOrigin && !webOrigin.startsWith('https://')) {
    return 'Developer: this Flutter Web page runs on $webOrigin, which the production API does not allow (the browser blocks the call). Start it with --web-port 5180 (the VS Code launch configuration does).';
  }
  return null;
}

final apiBase = chooseApiBase(define: const String.fromEnvironment('API_BASE'), release: kReleaseMode, web: kIsWeb);

/// Paths that must never trigger a refresh-and-retry (they are how a session starts or ends).
bool _isAuthPath(String p) => p.startsWith('/auth/login') || p.startsWith('/auth/refresh') || p.startsWith('/auth/logout');

/// A fresh correlation id for ONE request (never a secret, never derived from a token). The server accepts it as X-Request-ID, writes it into its own log line and echoes it
/// back, and the local web server logs it too, so one request can be followed from the app to the server and back.
final _rng = Random.secure();
String newRequestId() => 'fl-${List.generate(12, (_) => _rng.nextInt(16).toRadixString(16)).join()}';

Future<String?>? _refreshing;

/// The account the server sent with the newest refresh, kept so start-up does not have to ask for it again. Only given out for the token it came with.
({String access, Map<String, dynamic> user})? _refreshed;
Map<String, dynamic>? userFromRefresh(String access) => _refreshed?.access == access ? _refreshed!.user : null;

/// The ONE place a session is refreshed. The server rotates the refresh token on every use and treats a used token presented again as theft: it ends the whole
/// session. So two refreshes must never run side by side with the same token (the start-up restore and a request that got a 401, or two clients in one page).
/// Everyone who needs a new access token joins the refresh already in flight; the token is read when the call is made, never held from earlier.
/// Returns the new access token; null when there is none. The saved session is cleared only when the server itself rejects the refresh token.
/// [rejected] is the access token the server just refused. Another tab of the site may already have refreshed (the saved tokens are shared by all tabs and the server
/// ends the session if one refresh token is used twice): then the saved access token differs, it is the new one, and no second refresh is made.
Future<String?> refreshSession(Dio template, SecureTokenStore store, {String? rejected}) => _refreshing ??= withRefreshLock(() => _refreshOnce(template, store, rejected)).whenComplete(() => _refreshing = null);

Future<String?> _refreshOnce(Dio template, SecureTokenStore store, String? rejected) async {
  final current = await store.readAccessToken();
  if (rejected != null && current != null && current != rejected) return current;   // refreshed meanwhile by another tab
  final token = await store.readRefreshToken();
  if (token == null) return null;
  try {
    final plain = Dio(template.options.copyWith())..httpClientAdapter = template.httpClientAdapter;   // no interceptors: it must not carry the expired token or loop
    final res = await plain.post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': token}, options: Options(headers: {'X-Request-ID': newRequestId()}));
    await store.write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
    final access = res.data!['accessToken'] as String, user = res.data!['user'];
    _refreshed = user is Map<String, dynamic> ? (access: access, user: user) : null;
    return access;
  } on DioException catch (e) {
    final s = e.response?.statusCode;
    if (s == 401 || s == 400) await store.clear();   // the server rejected the refresh token: the session is over
    return null;                                     // anything else (network, 5xx): keep the session and let the caller report it
  }
}

// Generous on purpose: the free Render plan sleeps when idle and needs ~10-30 s to wake. A wait still ends in a clear error with Retry.
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: '$apiBase/api/v1',
    connectTimeout: const Duration(seconds: 75),   // a sleeping free-plan server measured ~33 s to wake; a shorter limit aborted the first request
    receiveTimeout: const Duration(seconds: 75),
    responseType: ResponseType.json,
  ));
  Future<String?> refresh(String? rejected) => refreshSession(dio, ref.read(secureStorageProvider), rejected: rejected);
  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (opt, h) async {
      final token = await ref.read(secureStorageProvider).readAccessToken();
      if (token != null) opt.headers['Authorization'] = 'Bearer $token';
      opt.headers['X-Request-ID'] = newRequestId();   // every attempt, a retry included, has its own id
      h.next(opt);
    },
    onError: (err, h) async {
      final req = err.requestOptions;
      if (err.response?.statusCode != 401 || _isAuthPath(req.path) || req.extra['retried'] == true) return h.next(err);
      final sent = req.headers['Authorization'];
      final fresh = await refresh(sent is String && sent.startsWith('Bearer ') ? sent.substring(7) : null);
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
  try { Dio(BaseOptions(connectTimeout: const Duration(seconds: 90), receiveTimeout: const Duration(seconds: 90))).get('$apiBase/api/v1/capabilities', options: Options(headers: {'X-Request-ID': newRequestId()})).then((_) {}, onError: (_) {}); } catch (_) {}
}
