import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Agency Profile fields are found by the name of the field they edit (the label is drawn above the box, as on the web form).
const _keys = {
  'Agency name': 'displayName', 'Proprietor name': 'ownerName', 'Legal name': 'legalName', 'GSTIN': 'gstin', 'GSTIN / GST number': 'gstin', 'Phone': 'phone', 'Phone number': 'phone',
  'Email': 'email', 'Email address': 'email', 'Address line 1': 'addressLine1', 'Address line 2': 'addressLine2', 'District': 'district', 'State': 'state', 'PIN code': 'postalCode',
  'Invoice number prefix': 'invoicePrefix', 'Invoice footer': 'invoiceFooter', 'Invoice declaration': 'invoiceDeclaration', 'UPI ID': 'upiId', 'UPI payee name': 'upiPayeeName', 'FSSAI License / Registration Number': 'fssaiNumber',
};
Finder agencyField(String label) {
  final name = label.replaceAll(' *', '');
  return find.byKey(ValueKey('af:${_keys[name] ?? (throw ArgumentError('unknown agency field $label'))}'));
}
