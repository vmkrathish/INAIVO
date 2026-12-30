import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/admin/agency_card_screen.dart';
import 'package:inaivo/features/admin/upi_qr.dart';
import 'package:inaivo/features/shell/app_shell.dart' show agencyProvider;
import 'role_parity_test.dart' show size;

const card = {'displayName': 'SRS Agencies', 'ownerName': 'Kumar', 'gstin': '33ABCDE1234F1Z5', 'fssaiNumber': '12345678901234', 'addressBlock': 'Main Road, Salem, Tamil Nadu - 637103, India',
  'phone': '9000000000', 'email': 'a@b.in', 'upiId': 'srs@oksbi', 'bankName': 'Karur Vysya Bank', 'bankAccountNumber': '000011112222', 'bankIfsc': 'KVBL0001684'};

void main() {
  testWidgets('the agency card shows the details and opens the QR', (t) async {
    size(t, 420, 1800);
    await t.pumpWidget(ProviderScope(overrides: [agencyProvider.overrideWith((ref) async => Map<String, dynamic>.from(card))], child: const MaterialApp(home: Scaffold(body: AgencyCardScreen())))); await t.pumpAndSettle();
    for (final text in ['SRS Agencies', 'Proprietor: Kumar', '33ABCDE1234F1Z5', '12345678901234', 'Karur Vysya Bank', 'srs@oksbi']) { expect(find.text(text), findsWidgets, reason: text); }
    await t.tap(find.byKey(const Key('view-qr'))); await t.pumpAndSettle();
    expect(find.byKey(const Key('upi-qr')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('the UPI link and the bank behind an ID', () {
    expect(upiLink('srs@oksbi', 'SRS Agencies'), 'upi://pay?pa=srs@oksbi&pn=SRS%20Agencies&cu=INR');
    expect(upiHandleOwner('srs@oksbi'), 'Google Pay');
    expect(upiHandleOwner('srs@nowhere'), isNull);
  });
}
