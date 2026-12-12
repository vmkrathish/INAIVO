import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/image_viewer.dart';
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

/// Development builds only, once per run: when picture links cannot be made, say why in the console. The screens keep showing their fallbacks.
bool _warnedNoPictures = false;
void _explainOnce(Object e) {
  if (!kDebugMode || _warnedNoPictures) return;
  _warnedNoPictures = true;
  final code = ApiFailure.from(e).code;
  debugPrint(code == 'STORAGE_NOT_CONFIGURED'
    ? 'Pictures: the backend has no file-storage key (SUPABASE_SERVICE_ROLE_KEY in backend/.env), so it cannot make picture links. Run ./scripts/set_storage_key.sh, restart the backend, then reload this page.'
    : 'Pictures: the backend could not make picture links ($code). The initials / placeholder are shown instead.');
}

/// Picture links: every picture asked for in the same moment is fetched with ONE request (GET /files/download-urls), and a link is kept
/// until shortly before it expires, so the same picture is never downloaded again while moving between screens.
class PictureLinks {
  PictureLinks(this._api, {Duration window = const Duration(milliseconds: 15)}) : _window = window;
  final Api _api; final Duration _window;
  final Map<String, (String, DateTime)> _links = {};
  final Map<String, List<Completer<String?>>> _queue = {};
  Timer? _timer;

  String? peek(String id) { final l = _links[id]; return l != null && l.$2.isAfter(DateTime.now().add(const Duration(minutes: 5))) ? l.$1 : null; }
  void forget([Iterable<String>? ids]) { if (ids == null) { _links.clear(); } else { ids.forEach(_links.remove); } }

  Future<String?> get(String id) {
    final hit = peek(id); if (hit != null) return Future.value(hit);
    final c = Completer<String?>(); (_queue[id] ??= []).add(c);
    _timer ??= Timer(_window, _flush);
    return c.future;
  }

  Future<void> _flush() async {
    final batch = Map.of(_queue); _queue.clear(); _timer = null;
    final ids = batch.keys.toList();
    for (var i = 0; i < ids.length; i += 100) {
      final part = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
      try {
        final r = await _api.map('/files/download-urls', query: {'ids': part.join(',')});
        final seen = <String>{};
        for (final it in (r['items'] as List? ?? const [])) {
          final id = '${it['fileId']}', url = it['url'] as String;
          seen.add(id); _links[id] = (url, DateTime.now().add(Duration(seconds: (it['expiresInSeconds'] as num?)?.toInt() ?? 300)));
          for (final c in batch[id] ?? const <Completer<String?>>[]) { c.complete(url); }
        }
        for (final id in part.where((x) => !seen.contains(x))) { for (final c in batch[id] ?? const <Completer<String?>>[]) { c.complete(null); } }
      } on Object catch (e) {
        _explainOnce(e);
        for (final id in part) { for (final c in batch[id] ?? const <Completer<String?>>[]) { if (!c.isCompleted) c.complete(null); } }
      }
    }
  }
}
final pictureLinksProvider = Provider<PictureLinks>((ref) => PictureLinks(ref.watch(apiProvider)));

/// A signed URL for a stored file (product image, agency logo). Kept alive, so going back to a screen shows its pictures at once.
/// A link that was made is kept alive; a lookup that failed or found nothing is NOT remembered, so the next screen that shows the picture asks again
/// (a backend that was missing its storage key, or storage that was briefly down, no longer leaves every picture blank until the app is reloaded).
final fileUrlProvider = FutureProvider.autoDispose.family<String?, String>((ref, fileId) async {
  final keep = ref.keepAlive();
  final url = await ref.watch(pictureLinksProvider).get(fileId);
  if (url == null) keep.close();
  return url;
});

void refreshCatalogue(WidgetRef ref, {String? productId}) {
  ref.invalidate(productsProvider); ref.invalidate(mastersProvider); ref.invalidate(approvalsProvider);
  if (productId != null) { ref.invalidate(productProvider(productId)); ref.invalidate(pricesProvider(productId)); }
}

/// A link that stopped working (expired while the app was open) is replaced by a fresh one, once, then the initials show.
final _renewed = <String>{};
void _renewOnce(WidgetRef ref, String fileId, String badUrl) {
  if (!_renewed.add(badUrl)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) { ref.read(pictureLinksProvider).forget([fileId]); ref.invalidate(fileUrlProvider(fileId)); });
  WidgetsBinding.instance.scheduleFrame();
}

/// A product image or logo from storage; falls back to the initials of [name] when there is none or it cannot load.
class StoredImage extends ConsumerWidget {
  final String? fileId; final String name; final double size; final bool round;
  /// [BoxFit.contain] shows the whole picture (stock cards); the default [BoxFit.cover] fills the square (catalogue).
  final BoxFit fit;
  /// A neutral picture icon instead of the initials when there is no picture or it cannot load (stock cards).
  final bool neutralPlaceholder;
  /// Tapping the picture opens it full screen. Off where the tap means something else (the header's agency chip).
  final bool viewable;
  /// Shown instead of the built-in placeholder while there is no picture, it is loading, or it fails to load (the Users list keeps its initials avatar).
  final Widget? fallbackChild;
  const StoredImage({super.key, required this.fileId, required this.name, this.size = 44, this.round = false, this.viewable = true, this.fit = BoxFit.cover, this.neutralPlaceholder = false, this.fallbackChild});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final radius = BorderRadius.circular(round ? size : 8);
    Widget fallback() => fallbackChild != null ? SizedBox(width: size, height: size, child: fallbackChild) : neutralPlaceholder
      ? Container(width: size, height: size, alignment: Alignment.center, decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: radius),
          child: Icon(Icons.image_outlined, size: size * .42, color: InaivoColors.inkMuted, semanticLabel: 'No picture'))
      : Container(width: size, height: size, alignment: Alignment.center, decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: radius),
      child: Text(initialsOf(name), style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700, fontSize: size * .34)));
    if (fileId == null) return fallback();
    final linked = ref.watch(fileUrlProvider(fileId!)).valueOrNull;
    final url = ref.read(pictureLinksProvider).peek(fileId!) ?? linked;   // a remembered link paints on the first frame
    if (url == null) return fallback();
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();                                         // decoded at the size it is shown, not at full resolution
    final pic = ClipRRect(borderRadius: radius, child: Image.network(url, width: size, height: size, fit: fit, cacheWidth: px, gaplessPlayback: true,
      frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : fallback(),
      errorBuilder: (_, __, ___) { _renewOnce(ref, fileId!, url); return fallback(); }));
    if (!viewable) return pic;
    return Semantics(button: true, label: 'View picture of $name', child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => showImageViewer(context, url: url, label: name), child: pic));
  }
}

class PickedFile { final String name; final String mime; final Uint8List bytes; const PickedFile(this.name, this.mime, this.bytes); }

/// The picture type from the file's own first bytes (never from its name). Null when it is not PNG, JPEG or WebP.
String? sniffMime(Uint8List b) {
  bool at(int i, List<int> m) => b.length >= i + m.length && [for (var k = 0; k < m.length; k++) b[i + k] == m[k]].every((x) => x);
  if (at(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'image/png';
  if (at(0, [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) return 'image/webp';
  return null;
}

const kLogoMaxBytes = 2 * 1024 * 1024;
const kProductImageMaxBytes = 3 * 1024 * 1024;

/// Why this picture cannot be used, in words for the person, or null when it is fine.
String? imageProblem(PickedFile f, {int maxBytes = kLogoMaxBytes}) {
  if (f.bytes.isEmpty) return 'That file is empty. Choose a different picture.';
  if (f.bytes.length > maxBytes) return 'That picture is ${(f.bytes.length / 1048576).toStringAsFixed(1)} MB. Choose one up to ${maxBytes ~/ 1048576} MB.';
  if (sniffMime(f.bytes) == null) return 'Only PNG, JPEG or WebP pictures can be used. Choose a different file.';
  return null;
}

String _extFor(String mime) => switch (mime) { 'image/png' => 'png', 'image/webp' => 'webp', _ => 'jpg' };

/// The picker and the storage client are providers only so tests can replace them; the app uses the real ones.
final imagePickerProvider = Provider<Future<PickedFile?> Function()>((ref) => pickImage);
final storageDioProvider = Provider<Dio>((ref) => Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), sendTimeout: const Duration(seconds: 60), receiveTimeout: const Duration(seconds: 30))));

/// Lets the person choose an image. Null when they cancel. The type is read from the picture itself, and the name is made to match it.
Future<PickedFile?> pickImage() async {
  final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'], withData: true);
  final f = r?.files.single;
  if (f == null || f.bytes == null) return null;
  final mime = sniffMime(f.bytes!) ?? 'application/octet-stream';
  final base = f.name.contains('.') ? f.name.substring(0, f.name.lastIndexOf('.')) : f.name;
  return PickedFile(mime == 'application/octet-stream' ? f.name : '$base.${_extFor(mime)}', mime, f.bytes!);
}

/// The same three steps as the web app: ask for an upload slot, PUT the bytes to storage, confirm. Returns the file id.
Future<String> uploadFile(Api api, String purpose, PickedFile f, {Dio? storage}) async {
  final slot = await api.post('/files/upload-url', {'purpose': purpose, 'filename': f.name, 'mimeType': f.mime, 'sizeBytes': f.bytes.length}) as Map<String, dynamic>;
  try {
    final headers = <String, dynamic>{for (final e in (slot['headers'] as Map).entries) '${e.key}': '${e.value}'};
    await (storage ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), sendTimeout: const Duration(seconds: 60), receiveTimeout: const Duration(seconds: 30))))
        .put<dynamic>(slot['uploadUrl'] as String, data: f.bytes, options: Options(headers: headers, contentType: headers['content-type'] ?? headers['Content-Type'] ?? f.mime));
  } on DioException catch (e) {
    final t = e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.sendTimeout || e.type == DioExceptionType.receiveTimeout;
    if (t || e.response == null) throw const ApiFailure(FailureKind.network, 'The upload timed out or the connection dropped. Check your connection and try again.');
    throw const ApiFailure(FailureKind.other, 'File storage refused the picture. Please try again, or choose a different image.');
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
const pendingRetailerPrice = 'Price not yet approved';

/// Status chip tone for a product.
Widget productStatus(String s) => StatusChip.status(s);
