/// After a save, the server's reply is compared with what was sent. A server that silently ignores a field (an older build that does not know District, say)
/// must never produce a "saved" message. null and '' count as the same "empty".
const savedFields = {
  'displayName': 'Agency name', 'ownerName': 'Proprietor name', 'gstin': 'GSTIN', 'addressLine1': 'Address line 1', 'addressLine2': 'Address line 2', 'district': 'District',
  'state': 'State', 'postalCode': 'PIN code', 'phone': 'Phone', 'email': 'Email', 'invoicePrefix': 'Invoice prefix', 'invoiceFooter': 'Invoice footer', 'invoiceDeclaration': 'Invoice declaration', 'upiId': 'UPI ID', 'upiPayeeName': 'UPI payee name', 'bankName': 'Bank name', 'bankAccountNumber': 'Account number', 'bankIfsc': 'IFSC code', 'currencyCode': 'Currency', 
};

String _norm(Object? v) => v == null ? '' : '$v'.trim();

List<String> notStored(Map<String, dynamic> sent, Map<String, dynamic> saved) =>
    [for (final e in savedFields.entries) if (sent.containsKey(e.key) && _norm(sent[e.key]) != _norm(saved[e.key])) e.value];

String notStoredMessage(List<String> f) =>
    '${f.join(', ')} ${f.length > 1 ? 'were' : 'was'} NOT saved: the server did not store ${f.length > 1 ? 'them' : 'it'}. Nothing was lost on screen. Please try again, and tell your administrator if it keeps happening.';
