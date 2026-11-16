import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import '../../data/api_client.dart';

/// What the app does with an invoice PDF. Every route starts from the same server-rendered file (GET /invoices/{id}/pdf), so preview, download and print
/// are always the same A4 document. Nothing is stored: the bytes live in memory only. Tests replace this with a recording fake.
abstract class PdfActions {
  Future<Uint8List> fetch(Api api, String invoiceId, {bool download = false}) async => Uint8List.fromList(await api.bytes('/invoices/$invoiceId/pdf', query: {'download': download ? 'true' : null}));
  Future<void> view(BuildContext context, Uint8List bytes, String fileName);
  Future<void> print(Uint8List bytes, String fileName);
  Future<String?> save(Uint8List bytes, String fileName);
}

class PrintingPdfActions extends PdfActions {
  @override
  Future<void> view(BuildContext context, Uint8List bytes, String fileName) => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => PdfViewerPage(bytes: bytes, fileName: fileName)));
  /// The server's A4 page is handed to the system print service untouched: no margins are added and the page is not re-laid out.
  @override
  Future<void> print(Uint8List bytes, String fileName) async { await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName, format: PdfPageFormat.a4, usePrinterSettings: false); }
  @override
  Future<String?> save(Uint8List bytes, String fileName) => FilePicker.saveFile(dialogTitle: 'Save invoice PDF', fileName: fileName, bytes: bytes, type: FileType.custom, allowedExtensions: const ['pdf']);
}

final pdfActionsProvider = Provider<PdfActions>((_) => PrintingPdfActions());

String invoiceFileName(String? number) => 'Invoice-${(number ?? 'draft').replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-')}.pdf';

/// A full-screen A4 preview with the printer and share/save controls from the `printing` package.
class PdfViewerPage extends StatelessWidget {
  final Uint8List bytes; final String fileName;
  const PdfViewerPage({super.key, required this.bytes, required this.fileName});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(fileName, overflow: TextOverflow.ellipsis)),
    body: PdfPreview(build: (_) async => bytes, pdfFileName: fileName, initialPageFormat: PdfPageFormat.a4, canChangePageFormat: false, canChangeOrientation: false, canDebug: false, allowPrinting: true, allowSharing: true,
      loadingWidget: const Center(child: CircularProgressIndicator()), onError: (c, e) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('The PDF could not be shown: $e')))),
  );
}
