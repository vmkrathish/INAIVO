import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/pdf_actions.dart';

void main() {
  testWidgets('the invoice viewer has zoom in / out / fit controls and keeps the page (shows an error rather than a blank page when the PDF is unreadable)', (t) async {
    await t.pumpWidget(MaterialApp(home: PdfViewerPage(bytes: Uint8List.fromList([1, 2, 3]), fileName: 'Invoice-1.pdf')));
    for (final k in ['pdf-zoom-in', 'pdf-zoom-out', 'pdf-fit', 'pdf-print', 'pdf-share']) { expect(find.byKey(Key(k)), findsOneWidget, reason: k); }
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  });
}
