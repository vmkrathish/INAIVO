import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';

Uint8List _b(List<int> head, [int pad = 32]) => Uint8List.fromList([...head, ...List.filled(pad, 0)]);
final _png = _b([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
final _jpg = _b([0xFF, 0xD8, 0xFF, 0xE0]);
final _webp = Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 0, 0]);

DioException _err(int status, Map<String, dynamic> body) {
  final req = RequestOptions(path: '/files/upload-url');
  return DioException(requestOptions: req, response: Response(requestOptions: req, statusCode: status, data: body), type: DioExceptionType.badResponse);
}

void main() {
  test('the picture type is read from the bytes, not the name', () {
    expect(sniffMime(_png), 'image/png');
    expect(sniffMime(_jpg), 'image/jpeg');
    expect(sniffMime(_webp), 'image/webp');
    expect(sniffMime(Uint8List.fromList('GIF89a'.codeUnits)), isNull);
    expect(sniffMime(Uint8List.fromList('%PDF-1.4'.codeUnits)), isNull);
    expect(sniffMime(Uint8List(0)), isNull);
  });

  test('unsupported, empty and oversized pictures are refused with a reason', () {
    expect(imageProblem(PickedFile('a.png', 'image/png', _png)), isNull);
    expect(imageProblem(PickedFile('a.png', 'image/png', Uint8List(0))), contains('empty'));
    expect(imageProblem(PickedFile('a.gif', 'image/gif', Uint8List.fromList('GIF89a....'.codeUnits))), contains('PNG, JPEG or WebP'));
    final big = Uint8List(kLogoMaxBytes + 1)..setRange(0, 3, [0xFF, 0xD8, 0xFF]);
    expect(imageProblem(PickedFile('big.jpg', 'image/jpeg', big)), contains('up to 2 MB'));
    final edge = Uint8List(kLogoMaxBytes)..setRange(0, 3, [0xFF, 0xD8, 0xFF]);
    expect(imageProblem(PickedFile('edge.jpg', 'image/jpeg', edge)), isNull);
  });

  test('a storage problem shows its own message instead of the generic server one', () {
    final f = ApiFailure.from(_err(503, {'code': 'STORAGE_NOT_CONFIGURED', 'message': 'File storage is not set up on the INAIVO server yet. Ask the administrator to add the Supabase storage settings.'}));
    expect(f.message, contains('File storage is not set up'));
    expect(f.code, 'STORAGE_NOT_CONFIGURED');
    final g = ApiFailure.from(_err(502, {'code': 'STORAGE_UNREACHABLE', 'message': 'File storage is temporarily unavailable'}));
    expect(g.message, 'File storage is temporarily unavailable');
    expect(ApiFailure.from(_err(500, {'code': 'INTERNAL', 'message': 'boom'})).message, contains('INAIVO server had a problem'));
    expect(ApiFailure.from(_err(422, {'code': 'INVALID_IMAGE', 'message': 'That file is not a valid PNG, JPEG or WebP image. Choose a different picture.'})).message, contains('not a valid PNG'));
  });
}
