import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';

/// The standard UPI payment link: what every UPI app reads from a QR code. No amount is fixed, the payer types it.
String upiLink(String id, String name) => 'upi://pay?pa=${Uri.encodeComponent(id).replaceAll('%40', '@')}&pn=${Uri.encodeComponent(name)}&cu=INR';

/// The bank or app behind the part after "@", or null when it is not one of the common ones.
String? upiHandleOwner(String id) {
  const owners = {
    'Google Pay': ['oksbi', 'okhdfcbank', 'okicici', 'okaxis'], 'PhonePe': ['ybl', 'ibl', 'axl'], 'Paytm': ['paytm', 'ptyes', 'ptsbi', 'pthdfc', 'ptaxis'],
    'Amazon Pay': ['apl', 'yapl', 'rapl'], 'WhatsApp': ['waicici', 'wahdfcbank', 'waaxis', 'wasbi'], 'BHIM': ['upi'],
    'a bank': ['sbi', 'hdfcbank', 'icici', 'axisbank', 'kotak', 'barodampay', 'pnb', 'cnrb', 'unionbank', 'indianbank', 'iob', 'kvb', 'kvbank', 'cub', 'tmb', 'idbi', 'federal', 'idfcbank', 'indus', 'yesbank', 'rbl'],
  };
  final at = id.lastIndexOf('@');
  if (at < 0) return null;
  final handle = id.substring(at + 1).toLowerCase();
  for (final e in owners.entries) { if (e.value.contains(handle)) return e.key; }
  return null;
}

class _QrPainter extends CustomPainter {
  final String data;
  const _QrPainter(this.data);
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = Colors.black..isAntiAlias = false;
    for (final e in Barcode.qrCode(errorCorrectLevel: BarcodeQRCorrectionLevel.medium).make(data, width: size.width, height: size.height)) {
      if (e is BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width + .3, e.height + .3), ink);
    }
  }
  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}

/// The QR to scan, with the name and UPI ID under it. With [check] the person is told how to confirm the ID belongs to the agency.
Future<void> showUpiQr(BuildContext context, {required String upiId, required String name, bool check = false}) {
  final owner = upiHandleOwner(upiId), link = upiLink(upiId, name);
  return showDialog<void>(context: context, builder: (c) => AlertDialog(
    title: Text(check ? 'Check UPI ID' : 'Scan to pay', textAlign: TextAlign.center), scrollable: true,
    content: SizedBox(width: 300, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(name, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      const SizedBox(height: 12),
      Container(key: const Key('upi-qr'), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: InaivoColors.line)),
        child: CustomPaint(size: const Size(230, 230), painter: _QrPainter(link))),
      const SizedBox(height: 12),
      SelectableText(upiId, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text('Works with Google Pay, PhonePe, Paytm, BHIM and bank apps.', textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      if (check) ...[
        const SizedBox(height: 12),
        Container(key: const Key('upi-check'), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFFF7E0), borderRadius: BorderRadius.circular(10)),
          child: Text('${owner == null ? 'The format is right, but the part after @ is not a common one. Check the spelling.' : 'The format is right ($owner).'}\n\nThe app cannot look up whether the ID exists. Scan this QR with your UPI app: it shows the registered name. If the name is yours, close it without paying, then save.',
              style: const TextStyle(fontSize: 12.5))),
      ],
    ])),
    actions: [
      TextButton(onPressed: () async { await Clipboard.setData(ClipboardData(text: upiId)); if (c.mounted) notify(c, 'UPI ID copied.'); }, child: const Text('Copy ID')),
      TextButton(onPressed: () async {
        var ok = false;
        try { ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication); } catch (_) {/* no UPI app here */}
        if (!ok && c.mounted) notify(c, 'No UPI app on this device. Scan the QR with a phone.');
      }, child: const Text('Open UPI app')),
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
    ],
  ));
}
