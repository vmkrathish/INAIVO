import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where a customer's unsent Shop cart is kept between visits (the device's own storage, one cart per signed-in person). It holds product rows and typed quantities only: no prices,
/// no totals, nothing the server decides. A read or write that fails is treated as "no saved cart": ordering never depends on it. Tests replace this provider with an in-memory store.
abstract class CartStore {
  Future<List<Map<String, dynamic>>> read(String userId);
  Future<void> write(String userId, List<Map<String, dynamic>> rows);
}

class DeviceCartStore implements CartStore {
  const DeviceCartStore();
  static const _s = FlutterSecureStorage();
  static String _k(String user) => 'inaivo.shop.v2.$user';
  @override
  Future<List<Map<String, dynamic>>> read(String userId) async {
    try {
      final raw = await _s.read(key: _k(userId));
      if (raw == null || raw.isEmpty) return const [];
      return [for (final r in (jsonDecode(raw) as List)) if (r is Map && r['product'] is Map) Map<String, dynamic>.from(r)];
    } catch (_) { return const []; }
  }
  @override
  Future<void> write(String userId, List<Map<String, dynamic>> rows) async {
    try { if (rows.isEmpty) { await _s.delete(key: _k(userId)); } else { await _s.write(key: _k(userId), value: jsonEncode(rows)); } } catch (_) {/* the cart simply is not kept */}
  }
}

final cartStoreProvider = Provider<CartStore>((_) => const DeviceCartStore());
