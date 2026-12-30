import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../widgets/kit.dart';

/// Who a customer document goes to.
class ShareTarget {
  final String? phone;
  final String kind;        // 'invoice', 'delivery bill', 'bill'
  final String company;
  const ShareTarget({required this.phone, required this.kind, required this.company});
  String get message => 'Dear Customer,\nPlease find your $kind attached for your reference.\nThank you for your business!\n— $company';
}

/// The stored number as WhatsApp wants it (country code, digits only). A ten-digit number is Indian. Null when it is not a usable number.
String? whatsappNumber(String? raw) {
  final t = (raw ?? '').trim();
  if (t.isEmpty || !RegExp(r'^\+?[\d\s().-]+$').hasMatch(t)) return null;
  var d = t.replaceAll(RegExp(r'\D'), '');
  if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
  if (d.length == 10) d = '91$d';
  return d.length >= 11 && d.length <= 15 ? d : null;
}

/// Sends one PDF to one customer on WhatsApp. The person always presses Send inside WhatsApp; nothing is sent by the app.
///
/// Android: WhatsApp opens on that customer's chat with the PDF and message ready.
/// Web and desktop: that customer's chat opens with the message; the PDF is saved for the person to attach (a web link cannot carry a file).
/// iPhone: the system share sheet carries the PDF (iOS does not let an app choose the chat).
class DocumentShare {
  static const channel = MethodChannel('inaivo/share');
  Future<bool> Function(Uri) open = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
  Future<void> Function(Uint8List bytes, String name, String message) shareFile =
      (bytes, name, message) async { await Printing.sharePdf(bytes: bytes, filename: name, body: message); };

  /// Returns a line to show the person, or null when there is nothing to add.
  Future<String?> toCustomer(Uint8List bytes, String fileName, ShareTarget to) async {
    final number = whatsappNumber(to.phone), android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    try { await Clipboard.setData(ClipboardData(text: to.message)); } catch (_) {/* copying is only a convenience */}
    if (number == null) {
      await shareFile(bytes, fileName, to.message);
      return 'No mobile number is saved for this customer, so choose the chat yourself.';
    }
    if (android) {
      try {
        await channel.invokeMethod<void>('whatsapp', {'bytes': bytes, 'name': fileName, 'phone': number, 'message': to.message});
        return null;
      } catch (_) {
        await shareFile(bytes, fileName, to.message);
        return 'WhatsApp could not be opened directly. Choose it from the list.';
      }
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await shareFile(bytes, fileName, to.message);
      return 'Choose WhatsApp and the customer. The message is also copied.';
    }
    final opened = await open(Uri.parse('https://wa.me/$number?text=${Uri.encodeComponent(to.message)}'));   // first: a browser only opens a tab straight after the click
    await shareFile(bytes, fileName, to.message);
    return opened ? 'The customer\'s chat is opening. Attach the saved file $fileName, then press Send.' : 'WhatsApp could not be opened. The PDF was saved and the message copied.';
  }
}

final documentShareProvider = Provider<DocumentShare>((_) => DocumentShare());

/// Makes the PDF and hands it to [DocumentShare]; used by every "Share on WhatsApp" button.
Future<void> shareToCustomer(BuildContext context, DocumentShare share, Future<Uint8List> Function() build, String fileName, ShareTarget to) async {
  try {
    final note = await share.toCustomer(await build(), fileName, to);
    if (note != null && context.mounted) notify(context, note);
  } catch (_) {
    if (context.mounted) notify(context, 'The file could not be shared. Check your connection and try again.', error: true);
  }
}
