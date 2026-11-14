import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'secure_storage.dart';

// Point API_BASE at your Mac's LAN IP when running on a device, for example:
//   --dart-define=API_BASE=http://192.168.1.21:3000
const apiBase = String.fromEnvironment('API_BASE', defaultValue: 'http://10.0.2.2:8000');

final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: '$apiBase/api/v1',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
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
