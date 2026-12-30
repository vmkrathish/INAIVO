import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/share/document_share.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const to = ShareTarget(phone: '98765 43210', kind: 'invoice', company: 'SRS Agencies');

  test('the message and the number', () {
    expect(to.message, 'Dear Customer,\nPlease find your invoice attached for your reference.\nThank you for your business!\n— SRS Agencies');
    expect(whatsappNumber('98765 43210'), '919876543210');
    expect(whatsappNumber('+91 98765-43210'), '919876543210');
    expect(whatsappNumber('09876543210'), '919876543210');
    for (final bad in [null, '', '12345', 'call me']) { expect(whatsappNumber(bad), isNull); }
  });

  test('Android hands the PDF straight to the customer chat', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = <MethodCall>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(DocumentShare.channel, (c) async { calls.add(c); return null; });
    final share = DocumentShare()..shareFile = (a, b, c) async => fail('the share sheet is not needed');
    expect(await share.toCustomer(Uint8List(3), 'a.pdf', to), isNull);
    expect((calls.single.arguments as Map)['phone'], '919876543210');
    debugDefaultTargetPlatformOverride = null;
  });

  test('a computer opens the customer chat and saves the file to attach', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final opened = <Uri>[], files = <String>[];
    final share = DocumentShare()..open = (u) async { opened.add(u); return true; }..shareFile = (a, name, c) async => files.add(name);
    expect(await share.toCustomer(Uint8List(3), 'a.pdf', to), contains('Attach the saved file a.pdf'));
    expect(opened.single.toString(), startsWith('https://wa.me/919876543210?text=Dear%20Customer'));
    expect(files, ['a.pdf']);
    debugDefaultTargetPlatformOverride = null;
  });
}
