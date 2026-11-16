import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../design/brand.dart';
import 'api_client.dart';
import 'api_failure.dart';
import 'secure_storage.dart';

class AuthUser {
  final String id;
  final String? email;
  final String fullName;
  final String role;
  final String phone;
  final bool mustChangePassword;
  /// The person's own profile photo (a stored file id), or null: initials are shown instead.
  final String? avatarFileId;
  /// What the server says this account may do; the screens and the menu follow it (the server still enforces every call).
  final List<String> permissions;
  const AuthUser({required this.id, this.email, required this.fullName, required this.role, required this.phone, this.mustChangePassword = false, this.avatarFileId, this.permissions = const []});
  bool can(String p) => permissions.contains(p);
  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
    id: j['id'], email: j['email'], fullName: j['fullName'], role: j['role'], phone: j['phone'], mustChangePassword: j['mustChangePassword'] == true, avatarFileId: j['avatarFileId'] as String?,
    permissions: (j['permissions'] as List? ?? const []).cast<String>());
}

abstract class AuthApi {
  Future<AuthUser> signIn(String identifier, String password);
  /// Continue with Google: the backend verifies the Firebase ID token and signs in an EXISTING INAIVO account only.
  Future<AuthUser> signInWithGoogle(String idToken);
  /// Verifies a saved session. Returns null only when the server says the session is no longer valid. Throws [ApiFailure] when the server cannot be reached.
  Future<AuthUser?> restore();
  Future<void> signOut();
}

final authRepoProvider = Provider<AuthApi>((ref) => AuthRepository(ref));

class AuthRepository implements AuthApi {
  final Ref ref;
  AuthRepository(this.ref);
  Dio get _dio => ref.read(dioProvider);
  SecureTokenStore get _store => ref.read(secureStorageProvider);

  @override
  Future<AuthUser> signIn(String identifier, String password) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>('/auth/login', data: {'identifier': identifier, 'password': password});
      await _store.write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
      return AuthUser.fromJson(res.data!['user']);
    } catch (e) { throw ApiFailure.from(e); }
  }

  @override
  Future<AuthUser> signInWithGoogle(String idToken) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>('/auth/google', data: {'idToken': idToken});
      await _store.write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
      return AuthUser.fromJson(res.data!['user']);
    } catch (e) { throw ApiFailure.from(e); }
  }

  @override
  Future<AuthUser?> restore() async {
    final access = await _store.readAccessToken();
    final refresh = await _store.readRefreshToken();
    if (access == null && refresh == null) return null;
    try {
      return await _me();
    } on ApiFailure catch (f) {
      if (f.kind != FailureKind.unauthorized) rethrow;   // network/server trouble: keep the saved session
    }
    if (refresh == null) { await _store.clear(); return null; }
    try {
      // A separate client: the refresh call must not carry the expired access token, and must not loop through the interceptor.
      final plain = Dio(_dio.options.copyWith());
      final res = await plain.post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': refresh});
      await _store.write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
    } catch (e) {
      final f = ApiFailure.from(e);
      if (f.kind == FailureKind.network || f.kind == FailureKind.server || f.kind == FailureKind.rateLimited) throw f;
      await _store.clear();   // the server rejected the refresh token: the session really is over
      return null;
    }
    return _me();
  }

  Future<AuthUser> _me() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/auth/me');
      return AuthUser.fromJson(res.data!);
    } catch (e) { throw ApiFailure.from(e); }
  }

  @override
  Future<void> signOut() async { await _store.clear(); }
}

enum SessionStatus { checking, signedIn, signedOut, offline }

class SessionState {
  final SessionStatus status;
  final AuthUser? user;
  const SessionState(this.status, [this.user]);
}

class SessionNotifier extends StateNotifier<SessionState> {
  final AuthApi _repo;
  SessionNotifier(this._repo) : super(const SessionState(SessionStatus.checking)) { restore(); }

  /// Start-up session check, run once. Also used by Retry after a network failure.
  Future<void> restore() async {
    state = const SessionState(SessionStatus.checking);
    final started = DateTime.now();
    SessionState next;
    try {
      final u = await _repo.restore();
      next = u == null ? const SessionState(SessionStatus.signedOut) : SessionState(SessionStatus.signedIn, u);   // a temporary password is handled by the forced change-password step, not by sending the person to the web app
    } catch (_) {
      next = const SessionState(SessionStatus.offline);   // the saved session is kept; Retry tries again
    }
    final wait = Motion.minSplash - DateTime.now().difference(started);
    if (!wait.isNegative) await Future<void>.delayed(wait);
    if (mounted) state = next;
  }

  Future<void> signIn(String identifier, String password) async {
    final u = await _repo.signIn(identifier, password);
    state = SessionState(SessionStatus.signedIn, u);
  }

  Future<void> signInWithGoogle(String idToken) async {
    final u = await _repo.signInWithGoogle(idToken);
    state = SessionState(SessionStatus.signedIn, u);
  }

  /// After the user edits their own profile: keep the session, replace the user so every screen shows the saved values.
  void updateUser(AuthUser u) { if (mounted && state.status == SessionStatus.signedIn) state = SessionState(SessionStatus.signedIn, u); }

  Future<void> signOut() async { await _repo.signOut(); if (mounted) state = const SessionState(SessionStatus.signedOut); }

  /// The server rejected the session (and a refresh could not rescue it).
  void expired() { if (state.status == SessionStatus.signedIn) state = const SessionState(SessionStatus.signedOut); }
}

final sessionProvider = StateNotifierProvider<SessionNotifier, SessionState>((ref) => SessionNotifier(ref.watch(authRepoProvider)));
final authUserProvider = Provider<AuthUser?>((ref) => ref.watch(sessionProvider).user);
