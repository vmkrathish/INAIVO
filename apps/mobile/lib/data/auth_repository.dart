import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../design/brand.dart';
import 'api_client.dart';
import 'api_failure.dart';
import 'push.dart';
import 'secure_storage.dart';
import 'startup_timing.dart';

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
  Map<String, dynamic> toJson() => {'id': id, 'email': email, 'fullName': fullName, 'role': role, 'phone': phone, 'mustChangePassword': mustChangePassword, 'avatarFileId': avatarFileId, 'permissions': permissions};
  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
    id: j['id'], email: j['email'], fullName: j['fullName'], role: j['role'], phone: j['phone'], mustChangePassword: j['mustChangePassword'] == true, avatarFileId: j['avatarFileId'] as String?,
    permissions: (j['permissions'] as List? ?? const []).cast<String>());
}

/// True when a saved access token is already past its expiry (or within 30 s of it). Only a hint about which request to send first: the server still
/// decides what every token is worth. Anything that cannot be read counts as not expired, and the server is asked.
bool accessTokenExpired(String token, {DateTime? now}) {
  try {
    final exp = (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1])))) as Map)['exp'] as num;
    return exp * 1000 <= (now ?? DateTime.now()).millisecondsSinceEpoch + 30000;
  } catch (_) { return false; }
}

abstract class AuthApi {
  Future<AuthUser> signIn(String identifier, String password);
  /// Verifies a saved session. Returns null only when the server says the session is no longer valid. Throws [ApiFailure] when the server cannot be reached.
  Future<AuthUser?> restore();
  Future<void> signOut();
  /// Asked after a screen's request came back 401 even though the client already tried one shared refresh. True only when no saved session is left
  /// (the server refused the refresh and the tokens were cleared); false while a refresh token is still saved, so one rejected screen request is
  /// shown as that screen's error with Try again and never signs a working session out.
  Future<bool> sessionIsOver() async => true;
}

/// A sign-in that can be shown before the server has answered (the account saved on this device).
abstract class SavedAccount {
  Future<AuthUser?> savedUser();
  Future<void> remember(AuthUser user);
}

final authRepoProvider = Provider<AuthApi>((ref) => AuthRepository(ref));

class AuthRepository implements AuthApi, SavedAccount {
  final Ref ref;
  AuthRepository(this.ref);
  Dio get _dio => ref.read(dioProvider);
  SecureTokenStore get _store => ref.read(secureStorageProvider);

  @override
  Future<AuthUser?> savedUser() async {
    try {
      if (await _store.readRefreshToken() == null) return null;
      final s = await _store.readUser();
      return s == null ? null : AuthUser.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) { return null; }
  }

  @override
  Future<void> remember(AuthUser user) => _store.writeUser(jsonEncode(user.toJson()));

  @override
  Future<AuthUser> signIn(String identifier, String password) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>('/auth/login', data: {'identifier': identifier, 'password': password});
      await _store.write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
      final user = AuthUser.fromJson(res.data!['user']);
      unawaited(remember(user));   // never holds up signing in
      return user;
    } catch (e) { throw ApiFailure.from(e); }
  }

  @override
  Future<AuthUser?> restore() async {
    final access = await _store.readAccessToken();
    final refresh = await _store.readRefreshToken();
    startupMark('T3 saved session read');
    if (access == null && refresh == null) return null;
    // The access token lives 15 minutes, so most launches find it expired. Refresh straight away (one request that also returns the account)
    // instead of asking with the dead token, being refused, refreshing and asking again.
    if (refresh != null && access != null && accessTokenExpired(access)) return _renew(access);
    try {
      return await _me();
    } on ApiFailure catch (f) {
      if (f.kind != FailureKind.unauthorized) rethrow;   // network/server trouble: keep the saved session
    }
    return _renew(access);
  }

  Future<AuthUser?> _renew(String? access) async {
    // After a 401 the request interceptor made one shared refresh attempt for this 401. Ask the same shared refresh again (it joins one in flight, or uses the token
    // saved NOW, never one held from before): a new access token means try once more; none means the server rejected the session, or could not be reached.
    final fresh = await refreshSession(_dio, _store, rejected: access);
    if (fresh == null) {
      if (await _store.readRefreshToken() != null) throw const ApiFailure.network();   // no verdict from the server (network or 5xx): keep the saved session
      return null;                                                                      // rejected or nothing to refresh with: the session is over
    }
    final sent = userFromRefresh(fresh);
    if (sent != null) return AuthUser.fromJson(sent);
    try {
      return await _me();
    } on ApiFailure catch (f) {
      if (f.kind != FailureKind.unauthorized) rethrow;
      await _store.clear();   // a freshly issued token was refused as well: the session really is over
      return null;
    }
  }

  Future<AuthUser> _me() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/auth/me');
      return AuthUser.fromJson(res.data!);
    } catch (e) { throw ApiFailure.from(e); }
  }

  @override
  Future<void> signOut() async {
    try {   // this phone stops getting this person's alerts; signing out never waits long for it or fails because of it
      final token = await ref.read(pushProvider)?.currentToken();
      if (token != null) await _dio.delete<void>('/auth/devices', data: {'token': token, 'platform': 'android'}).timeout(const Duration(seconds: 5));
    } catch (_) {}
    await _store.clear();
  }

  @override
  Future<bool> sessionIsOver() async => await _store.readRefreshToken() == null;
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

  /// Extra time a signed-out cold start is held on the opening sequence. None: the sign-in screen appears as soon as the session check is done.
  static Duration openingHold = Duration.zero;
  static DateTime Function() now = DateTime.now;   // tests inject a fake clock
  /// The longest the start-up check may hold the splash. Past it the person gets Retry; the saved session is kept, and a refresh still in flight is joined, not repeated.
  static const restoreLimit = Duration(seconds: 90);
  Timer? _holdTimer;
  bool _openingShown = false;
  Completer<void>? _skip;
  /// Tap or key press on the opening screen: go straight on.
  void skipOpening() { _skipped = true; final c = _skip; if (c != null && !c.isCompleted) c.complete(); }
  bool _skipped = false;

  /// Opens at once for a person already signed in on this device, then asks the server in the background. No network never signs anyone out:
  /// only the server refusing the session (or the person signing out) does.
  Future<void> _confirm(AuthApi repo, SavedAccount saved) async {
    try {
      final u = await repo.restore();
      if (!mounted || state.status != SessionStatus.signedIn) return;
      if (u == null) { expired(); return; }
      startupMark('T4-T6 account, role and permissions confirmed');
      unawaited(saved.remember(u));
      updateUser(u);
    } catch (_) {/* no answer: stay signed in; the screens ask again when they can */}
  }

  /// Start-up session check, run once. Also used by Retry after a network failure.
  Future<void> restore() async {
    state = const SessionState(SessionStatus.checking);
    final Object repo = _repo;
    if (repo is SavedAccount) {
      final kept = await repo.savedUser();
      if (!mounted) return;
      if (kept != null) {
        state = SessionState(SessionStatus.signedIn, kept);
        unawaited(_confirm(_repo, repo));
        return;
      }
    }
    final started = now();
    SessionState next;
    try {
      final u = await _repo.restore().timeout(restoreLimit);
      if (u != null) startupMark('T4-T6 account, role and permissions confirmed');
      if (u != null && repo is SavedAccount) unawaited(repo.remember(u));
      next = u == null ? const SessionState(SessionStatus.signedOut) : SessionState(SessionStatus.signedIn, u);   // a temporary password is handled by the forced change-password step, not by sending the person to the web app
    } catch (_) {
      next = const SessionState(SessionStatus.offline);   // the saved session is kept; Retry tries again
    }
    final wait = Motion.minSplash - now().difference(started);
    if (!wait.isNegative) await Future<void>.delayed(wait);
    if (next.status == SessionStatus.signedOut && !_openingShown) {
      _openingShown = true;
      final hold = openingHold - now().difference(started);   // time left of the sequence; zero when the check itself took longer
      if (!_skipped && hold > Duration.zero) {
        final skip = _skip = Completer<void>();
        _holdTimer = Timer(hold, () { if (!skip.isCompleted) skip.complete(); });
        await skip.future;
        _holdTimer?.cancel();
      }
    }
    if (mounted) state = next;
  }

  @override
  void dispose() { _holdTimer?.cancel(); final c = _skip; if (c != null && !c.isCompleted) c.complete(); super.dispose(); }

  Future<void> signIn(String identifier, String password) async {
    startupMark('sign-in sent');
    final u = await _repo.signIn(identifier, password);
    startupMark('sign-in confirmed');
    state = SessionState(SessionStatus.signedIn, u);
  }

  /// After the user edits their own profile: keep the session, replace the user so every screen shows the saved values.
  void updateUser(AuthUser u) {
    if (!mounted || state.status != SessionStatus.signedIn) return;
    state = SessionState(SessionStatus.signedIn, u);
    final Object repo = _repo;
    if (repo is SavedAccount) unawaited(repo.remember(u));
  }

  Future<void> signOut() async { await _repo.signOut(); if (mounted) state = const SessionState(SessionStatus.signedOut); }

  /// A screen request was refused with 401 after the shared refresh. Signs out only when the session is really gone (see [AuthApi.sessionIsOver]).
  Future<void> unauthorizedSeen() async { if (await _repo.sessionIsOver()) expired(); }

  /// The server rejected the session (and a refresh could not rescue it).
  void expired() { if (state.status == SessionStatus.signedIn) state = const SessionState(SessionStatus.signedOut); }
}

final sessionProvider = StateNotifierProvider<SessionNotifier, SessionState>((ref) => SessionNotifier(ref.watch(authRepoProvider)));
final authUserProvider = Provider<AuthUser?>((ref) => ref.watch(sessionProvider).user);
