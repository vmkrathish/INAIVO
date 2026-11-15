import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../shell/app_shell.dart' show approvalsProvider;

/// GET /masters/{categories|brands|manufacturers}: the same lists the web app uses.
final mastersProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, kind) => ref.watch(apiProvider).list('/masters/$kind'));

typedef ProductQuery = (String status, String search, String categoryId);
/// GET /products. Staff pass a status filter (ALL, APPROVED, ...); everyone else gets the approved catalogue.
final productsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, ProductQuery>((ref, q) =>
    ref.watch(apiProvider).list('/products', query: {'status': q.$1, 'search': q.$2, 'categoryId': q.$3}));
final productProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, id) => ref.watch(apiProvider).map('/products/$id'));
final pricesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, id) => ref.watch(apiProvider).list('/products/$id/prices'));

/// A short-lived signed URL for a stored file (product image, agency logo).
final fileUrlProvider = FutureProvider.autoDispose.family<String?, String>((ref, fileId) async {
  try { return (await ref.watch(apiProvider).map('/files/$fileId/download-url'))['url'] as String?; } on ApiFailure { return null; }
});

void refreshCatalogue(WidgetRef ref, {String? productId}) {
  ref.invalidate(productsProvider); ref.invalidate(mastersProvider); ref.invalidate(approvalsProvider);
  if (productId != null) { ref.invalidate(productProvider(productId)); ref.invalidate(pricesProvider(productId)); }
}

/// A product image or logo from storage; falls back to the initials of [name] when there is none or it cannot load.
class StoredImage extends ConsumerWidget {
  final String? fileId; final String name; final double size; final bool round;
  const StoredImage({super.key, required this.fileId, required this.name, this.size = 44, this.round = false});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final radius = BorderRadius.circular(round ? size : 8);
    Widget fallback() => Container(width: size, height: size, alignment: Alignment.center, decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: radius),
      child: Text(initialsOf(name), style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700, fontSize: size * .34)));
    if (fileId == null) return fallback();
    final url = ref.watch(fileUrlProvider(fileId!)).valueOrNull;
    if (url == null) return fallback();
    return ClipRRect(borderRadius: radius, child: Image.network(url, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback()));
  }
}

class PickedFile { final String name; final String mime; final Uint8List bytes; const PickedFile(this.name, this.mime, this.bytes); }

String _mimeOf(String name) {
  final e = name.split('.').last.toLowerCase();
  return switch (e) { 'png' => 'image/png', 'webp' => 'image/webp', 'gif' => 'image/gif', _ => 'image/jpeg' };
}

/// Lets the person choose an image. Null when they cancel.
Future<PickedFile?> pickImage() async {
  final r = await FilePicker.pickFiles(type: FileType.image, withData: true);
  final f = r?.files.single;
  if (f == null || f.bytes == null) return null;
  return PickedFile(f.name, _mimeOf(f.name), f.bytes!);
}

/// The same three steps as the web app: ask for an upload slot, PUT the bytes to storage, confirm. Returns the file id.
Future<String> uploadFile(Api api, String purpose, PickedFile f) async {
  final slot = await api.post('/files/upload-url', {'purpose': purpose, 'filename': f.name, 'mimeType': f.mime, 'sizeBytes': f.bytes.length}) as Map<String, dynamic>;
  try {
    final headers = <String, dynamic>{for (final e in (slot['headers'] as Map).entries) '${e.key}': '${e.value}'};
    await Dio().put<dynamic>(slot['uploadUrl'] as String, data: f.bytes, options: Options(headers: headers, contentType: headers['content-type'] ?? headers['Content-Type'] ?? f.mime));
  } catch (_) {
    throw const ApiFailure(FailureKind.other, 'The file could not be uploaded to storage. Please try again.');
  }
  await api.post('/files/${slot['fileId']}/confirm');
  return slot['fileId'] as String;
}

final _moneyRe = RegExp(r'^\d+(\.\d{1,2})?$');
String? validateMoney(String? v) => (v == null || !_moneyRe.hasMatch(v.trim())) ? 'Enter an amount such as 40 or 40.50' : null;

String? validateMoneyOptional(String? v) => (v == null || v.trim().isEmpty) ? null : validateMoney(v);

/// What is shown while an administrator has not entered the retailer selling price.
const pendingRetailerPrice = 'Pending retailer price';

/// Status chip tone for a product.
Widget productStatus(String s) => StatusChip.status(s);
