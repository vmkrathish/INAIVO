import 'dart:typed_data';
import '../share/document_share.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import '../../data/api_client.dart';
import '../../widgets/app_zoom.dart';

/// What the app does with an invoice PDF. Every route starts from the same server-rendered file (GET /invoices/{id}/pdf), so preview, download and print
/// are always the same A4 document. Nothing is stored: the bytes live in memory only. Tests replace this with a recording fake.
abstract class PdfActions {
  ShareTarget? customer;   // set by a screen showing a customer's own document, used by the next [view]
  Future<Uint8List> fetch(Api api, String invoiceId, {bool download = false}) async => Uint8List.fromList(await api.bytes('/invoices/$invoiceId/pdf', query: {'download': download ? 'true' : null}));
  Future<void> view(BuildContext context, Uint8List bytes, String fileName);
  Future<void> print(Uint8List bytes, String fileName);
  Future<String?> save(Uint8List bytes, String fileName);
}

class PrintingPdfActions extends PdfActions {
  @override
  Future<void> view(BuildContext context, Uint8List bytes, String fileName) {
    final to = customer;
    customer = null;
    return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => PdfViewerPage(bytes: bytes, fileName: fileName, customer: to)));
  }
  /// The server's A4 page is handed to the system print service untouched: no margins are added and the page is not re-laid out.
  @override
  Future<void> print(Uint8List bytes, String fileName) async { await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName, format: PdfPageFormat.a4, usePrinterSettings: false); }
  @override
  Future<String?> save(Uint8List bytes, String fileName) => FilePicker.saveFile(dialogTitle: 'Save invoice PDF', fileName: fileName, bytes: bytes, type: FileType.custom, allowedExtensions: const ['pdf']);
}

final pdfActionsProvider = Provider<PdfActions>((_) => PrintingPdfActions());

String invoiceFileName(String? number) => 'Invoice-${(number ?? 'draft').replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-')}.pdf';

/// A full-screen A4 preview of the server's PDF. Pages are rasterised sharply (about 220 dpi) so small print, totals and the QR code stay legible when enlarged:
/// pinch or double-tap to zoom, drag to move, and the toolbar has zoom in / out / fit. The page keeps its A4 proportions at every zoom; print and share use the original PDF bytes.
class PdfViewerPage extends StatefulWidget {
  final Uint8List bytes; final String fileName;
  final ShareTarget? customer;
  const PdfViewerPage({super.key, required this.bytes, required this.fileName, this.customer});
  @override
  State<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends State<PdfViewerPage> {
  static const double _min = 1, _max = 6;
  final _tc = TransformationController();
  late final Future<List<Uint8List>> _pages = _raster();
  Offset _tapAt = Offset.zero; Size _view = Size.zero;
  @override void initState() { super.initState(); appZoomSuspended.value++; }   // this viewer zooms the page itself
  @override void dispose() { appZoomSuspended.value--; _tc.dispose(); super.dispose(); }

  Future<List<Uint8List>> _raster() async {
    final out = <Uint8List>[];
    await for (final p in Printing.raster(widget.bytes, dpi: 220)) { out.add(await p.toPng()); }
    if (out.isEmpty) throw StateError('The PDF has no pages.');
    return out;
  }

  double get _scale => _tc.value.getMaxScaleOnAxis();
  /// Zoom about the middle of the screen (or a tapped point), keeping the result within limits.
  void _zoomTo(double target, [Offset? focal]) {
    final s = target.clamp(_min, _max).toDouble();
    if (s == 1) { _tc.value = Matrix4.identity(); return; }
    final f = focal ?? Offset(_view.width / 2, _view.height / 2);
    final scene = _tc.toScene(f);
    final next = Matrix4.identity();
    next.setEntry(0, 0, s); next.setEntry(1, 1, s); next.setEntry(2, 2, 1);
    next.setEntry(0, 3, f.dx - scene.dx * s); next.setEntry(1, 3, f.dy - scene.dy * s);
    _tc.value = next;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFE9ECEA),
    appBar: AppBar(title: Text(widget.fileName, overflow: TextOverflow.ellipsis), actions: [
      IconButton(key: const Key('pdf-zoom-out'), tooltip: 'Zoom out', icon: const Icon(Icons.zoom_out), onPressed: () => _zoomTo(_scale / 1.4)),
      IconButton(key: const Key('pdf-zoom-in'), tooltip: 'Zoom in', icon: const Icon(Icons.zoom_in), onPressed: () => _zoomTo(_scale * 1.4)),
      IconButton(key: const Key('pdf-fit'), tooltip: 'Fit to page', icon: const Icon(Icons.fit_screen), onPressed: () => _zoomTo(1)),
      IconButton(key: const Key('pdf-print'), tooltip: 'Print', icon: const Icon(Icons.print), onPressed: () => Printing.layoutPdf(onLayout: (_) async => widget.bytes, name: widget.fileName, format: PdfPageFormat.a4, usePrinterSettings: false)),
      IconButton(key: const Key('pdf-share'), tooltip: 'Share or save', icon: const Icon(Icons.ios_share), onPressed: () => widget.customer == null
          ? Printing.sharePdf(bytes: widget.bytes, filename: widget.fileName)
          : shareToCustomer(context, ProviderScope.containerOf(context).read(documentShareProvider), () async => widget.bytes, widget.fileName, widget.customer!)),
    ]),
    body: FutureBuilder<List<Uint8List>>(future: _pages, builder: (context, snap) {
      if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('The PDF could not be shown: ${snap.error}')));
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      return LayoutBuilder(builder: (context, box) {
        _view = Size(box.maxWidth, box.maxHeight);
        return GestureDetector(
          onDoubleTapDown: (d) => _tapAt = d.localPosition,
          onDoubleTap: () => _zoomTo(_scale > 1.05 ? 1 : 2.5, _tapAt),
          child: InteractiveViewer(key: const Key('pdf-zoom'), transformationController: _tc, minScale: _min, maxScale: _max, constrained: false,
            boundaryMargin: EdgeInsets.zero, clipBehavior: Clip.hardEdge,
            child: SizedBox(width: box.maxWidth, child: Column(children: [
              for (final png in snap.data!) Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 0), child: AspectRatio(aspectRatio: 210 / 297, // A4, never stretched
                child: DecoratedBox(decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 6)]), child: Image.memory(png, fit: BoxFit.contain, filterQuality: FilterQuality.high, gaplessPlayback: true)))),
              const SizedBox(height: 16),
            ]))),
        );
      });
    }),
  );
}
