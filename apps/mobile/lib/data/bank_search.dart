import 'bank_directory.dart';

/// Mirror of searchBanks / findBank / ifscBankHint in packages/contracts/src/banks.ts (same rules, same list: bank_directory.dart is generated from it).
String _norm(String s) => s.toLowerCase().replaceAll('&', ' and ').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// Banks whose name contains every word typed (any order, case and punctuation ignored); names that START with the text come first.
List<BankEntry> searchBanks(String query, [List<BankEntry> list = bankDirectory]) {
  final words = _norm(query).split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return List.of(list);
  final q = _norm(query);
  final hits = list.where((b) { final n = _norm(b.name); return words.every(n.contains); }).toList();
  hits.sort((a, b) => (_norm(b.name).startsWith(q) ? 1 : 0).compareTo(_norm(a.name).startsWith(q) ? 1 : 0));
  return hits;
}

BankEntry? findBank(String? name) {
  final n = _norm(name ?? '');
  if (n.isEmpty) return null;
  for (final b in bankDirectory) { if (_norm(b.name) == n) return b; }
  return null;
}

/// A gentle hint (never a block): the chosen bank and the first four IFSC letters disagree. Null when either is unknown; a custom bank is never flagged.
String? ifscBankHint(String? bankName, String? ifsc) {
  final bank = findBank(bankName); final code = (ifsc ?? '').trim().toUpperCase();
  if (bank == null || code.length < 4) return null;
  return code.substring(0, 4) == bank.ifscPrefix ? null : '${bank.name} IFSC codes start with ${bank.ifscPrefix}. Please check the bank name and the IFSC against a cheque or passbook.';
}
