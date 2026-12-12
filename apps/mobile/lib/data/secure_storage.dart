import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final secureStorageProvider = Provider<SecureTokenStore>((_) => SecureTokenStore());

class SecureTokenStore {
  final _s = const FlutterSecureStorage();
  Future<void> write({required String access, required String refresh}) async {
    await _s.write(key: 'access', value: access);
    await _s.write(key: 'refresh', value: refresh);
  }
  /// A saved value that cannot be read (browser storage cleared in part, a lost encryption key, damaged data) is no session at all: it is removed and the
  /// person signs in again. It must never surface as a "cannot connect" failure that Retry can only repeat.
  Future<String?> _read(String key) async {
    try { return await _s.read(key: key); } catch (_) {
      try { await _s.deleteAll(); } catch (_) {/* nothing more to do: the next sign-in writes fresh values */}
      return null;
    }
  }
  Future<String?> readAccessToken() => _read('access');
  Future<String?> readRefreshToken() => _read('refresh');
  Future<void> clear() => _s.deleteAll();
}
