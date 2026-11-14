import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'secure_storage.dart';

// Point API_BASE at your Mac's LAN IP when running on a device, for example:
//   --dart-define=API_BASE=http://192.168.1.21:3000
const apiBase = String.fromEnvironment('API_BASE', defaultValue: 'http://10.0.2.2:8000');

// Generous on purpose: the free Render plan sleeps when idle and needs ~10-30 s to wake. A wait still ends in a clear error with Retry.
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: '$apiBase/api/v1',
    connectTimeout: const Duration(seconds: 30),
    receiveTimeout: const Duration(seconds: 45),
    responseType: ResponseType.json,
  ));
  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (opt, h) async {
      final token = await ref.read(secureStorageProvider).readAccessToken();
      if (token != null) opt.headers['Authorization'] = 'Bearer $token';
      h.next(opt);
    },
  ));
  return dio;
});
