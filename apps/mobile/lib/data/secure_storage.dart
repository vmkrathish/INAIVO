import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final secureStorageProvider = Provider<SecureTokenStore>((_) => SecureTokenStore());

class SecureTokenStore {
  final _s = const FlutterSecureStorage();
  Future<void> write({required String access, required String refresh}) async {
    await _s.write(key: 'access', value: access);
    await _s.write(key: 'refresh', value: refresh);
  }
  Future<String?> readAccessToken() => _s.read(key: 'access');
  Future<String?> readRefreshToken() => _s.read(key: 'refresh');
  Future<void> clear() => _s.deleteAll();
}
