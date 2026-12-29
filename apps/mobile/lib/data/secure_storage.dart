import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final secureStorageProvider = Provider<SecureTokenStore>((_) => SecureTokenStore());

class SecureTokenStore {
  final _s = const FlutterSecureStorage();
  Future<void> write({required String access, required String refresh}) async {
    await _s.write(key: 'refresh', value: refresh);   // first: it is the one that keeps the person signed in if the app is closed in between
    await _s.write(key: 'access', value: access);
  }
  /// A saved value that cannot be read (browser storage cleared in part, a lost encryption key, damaged data) is no session at all: it is removed and the
  /// person signs in again. It must never surface as a "cannot connect" failure that Retry can only repeat.
  /// One failed read is not enough: the key store can be busy just after the phone starts. Only a value that stays unreadable is removed.
  Future<String?> _read(String key) async {
    for (var i = 0; i < 3; i++) {
      try { return await _s.read(key: key); } catch (_) { await Future<void>.delayed(const Duration(milliseconds: 200)); }
    }
    try { await _s.deleteAll(); } catch (_) {/* nothing more to do: the next sign-in writes fresh values */}
    return null;
  }
  Future<String?> readAccessToken() => _read('access');
  Future<String?> readRefreshToken() => _read('refresh');
  Future<void> clear() => _s.deleteAll();
  /// The account as the server last described it, so the app can open without waiting for the network. Losing it only means waiting for the server.
  Future<String?> readUser() async { try { return await _s.read(key: 'user'); } catch (_) { return null; } }
  Future<void> writeUser(String json) async { try { await _s.write(key: 'user', value: json); } catch (_) {} }
}
