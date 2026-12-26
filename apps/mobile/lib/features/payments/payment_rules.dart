import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';

/// The administrator's payment switches. If they cannot be read, the usual rules apply (and the server has the last word).
typedef PaymentRules = ({bool upiReference, bool officeVerifies});
const PaymentRules defaultPaymentRules = (upiReference: false, officeVerifies: true);

final paymentRulesProvider = FutureProvider.autoDispose<PaymentRules>((ref) async {
  try {
    final d = await ref.watch(apiProvider).map('/payments/rules');
    return (upiReference: d['upiReferenceRequired'] == true, officeVerifies: d['officeVerificationRequired'] != false);
  } catch (_) {
    return defaultPaymentRules;
  }
});
