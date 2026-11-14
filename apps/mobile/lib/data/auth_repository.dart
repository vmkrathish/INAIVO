import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'secure_storage.dart';

class AuthUser {
  final String id;
  final String? email;
  final String fullName;
  final String role;
  final String phone;
  const AuthUser({required this.id, this.email, required this.fullName, required this.role, required this.phone});
  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
    id: j['id'], email: j['email'], fullName: j['fullName'], role: j['role'], phone: j['phone']);
}

final authRepoProvider = Provider<AuthRepository>((ref) => AuthRepository(ref));

class AuthRepository {
  final Ref ref;
  AuthRepository(this.ref);
  Future<AuthUser> signIn(String identifier, String password) async {
    final res = await ref.read(dioProvider).post<Map<String, dynamic>>('/auth/login', data: { 'identifier': identifier, 'password': password });
    await ref.read(secureStorageProvider).write(access: res.data!['accessToken'], refresh: res.data!['refreshToken']);
    return AuthUser.fromJson(res.data!['user']);
  }
  Future<void> signOut() async { await ref.read(secureStorageProvider).clear(); }
}

final authUserProvider = StateProvider<AuthUser?>((_) => null);
