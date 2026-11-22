/// Field rules shared by every form. They mirror the backend (backend/app/schemas/validators.py) and the web app
/// (packages/contracts/src/common.ts), which re-validate everything on the server.
/// Every function takes the raw field text and returns an error message, or null when the value is acceptable.
/// The `optional*` variants accept an empty (or whitespace-only) value; the others treat it as missing.
class Rules {
  static final _phone = RegExp(r'^[0-9]{10}$');
  static final _pin = RegExp(r'^[0-9]{6}$');
  static final _gstin = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$');
  static final _email = RegExp(r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$");
  static final _upi = RegExp(r'^[A-Za-z0-9._-]{2,64}@[A-Za-z][A-Za-z0-9.-]{1,31}$');
  static final _payee = RegExp(r"^[\p{L}\p{N}_ .,'&()/-]{2,100}$", unicode: true);
  static final _prefix = RegExp(r'^[A-Za-z0-9][A-Za-z0-9/-]{0,9}$');

  static const phoneMessage = 'Enter a 10-digit mobile number (digits only)';
  static const pinMessage = 'Enter a 6-digit PIN code';
  static const gstinMessage = 'Enter a valid 15-character GSTIN';
  static const fssaiMessage = 'The FSSAI License / Registration Number must be exactly 14 digits';
  static const emailMessage = 'Enter a valid email address, for example name@example.com';
  static const upiMessage = 'Enter a valid UPI ID such as name@bank';
  static const payeeMessage = "Enter the payee name using letters, digits and . , ' & ( ) / - only";
  static const prefixMessage = 'Use 1 to 10 letters, digits, / or - (start with a letter or digit)';

  static bool _blank(String? v) => v == null || v.trim().isEmpty;

  static String? required(String? v, String message) => _blank(v) ? message : null;
  static String? phone(String? v) => _blank(v) ? 'Enter the phone number' : (_phone.hasMatch(v!.trim()) ? null : phoneMessage);
  static String? optionalPhone(String? v) => _blank(v) ? null : (_phone.hasMatch(v!.trim()) ? null : phoneMessage);
  static String? pin(String? v) => _blank(v) ? 'Enter the PIN code' : (_pin.hasMatch(v!.trim()) ? null : pinMessage);
  static String? optionalPin(String? v) => _blank(v) ? null : (_pin.hasMatch(v!.trim()) ? null : pinMessage);
  static String? gstin(String? v) => _blank(v) ? 'Enter the GSTIN' : (_gstin.hasMatch(v!.trim().toUpperCase()) ? null : gstinMessage);
  static String? email(String? v) => _blank(v) ? 'Enter the email address' : (_email.hasMatch(v!.trim()) ? null : emailMessage);
  static String? optionalFssai(String? v) => _blank(v) ? null : (RegExp(r'^[0-9]{14}$').hasMatch(v!.trim()) ? null : fssaiMessage);
  static String? optionalGstin(String? v) => _blank(v) ? null : (_gstin.hasMatch(v!.trim().toUpperCase()) ? null : gstinMessage);
  static String? optionalEmail(String? v) => _blank(v) ? null : (_email.hasMatch(v!.trim()) ? null : emailMessage);
  static String? optionalUpi(String? v) => _blank(v) ? null : (_upi.hasMatch(v!.trim()) ? null : upiMessage);
  static String? optionalPayee(String? v) => _blank(v) ? null : (_payee.hasMatch(v!.trim()) ? null : payeeMessage);
  static String? invoicePrefix(String? v) => _blank(v) ? 'Enter an invoice number prefix' : (_prefix.hasMatch(v!.trim()) ? null : prefixMessage);

  /// An invoice number as it will look, for the settings preview only. It is an example, never an issued number.
  static String invoiceExample(String prefix, {int serial = 123}) {
    final p = prefix.trim().toUpperCase();
    return '${p.isEmpty ? '…' : p}-${serial.toString().padLeft(6, '0')}';
  }

  /// A required number between [min] and [max] (inclusive). [whole] rejects decimals.
  static String? number(String? v, {required String label, double min = 0, double? max, bool whole = false}) {
    if (_blank(v)) return 'Enter $label';
    final n = whole ? int.tryParse(v!.trim())?.toDouble() : double.tryParse(v!.trim());
    if (n == null || n.isNaN || n.isInfinite) return whole ? 'Enter a whole number' : 'Enter a valid number';
    if (n < min) return 'Must be at least ${_fmt(min)}';
    if (max != null && n > max) return 'Must be at most ${_fmt(max)}';
    return null;
  }

  static String? optionalNumber(String? v, {required String label, double min = 0, double? max, bool whole = false}) =>
      _blank(v) ? null : number(v, label: label, min: min, max: max, whole: whole);

  static String _fmt(double n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();
}
