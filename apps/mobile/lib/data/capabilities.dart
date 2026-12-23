import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'api_failure.dart';

/// Which optional database features the connected server can use (GET /capabilities, which looks at the real database).
/// A server that predates migration 0008 has no such endpoint (404), and reports "not available" the same way.
/// The forms hide what is not available and never send fields for it, so an older server is never asked to store something it cannot.
class Capabilities {
  final bool routeScope;      // a salesman can be given All Routes
  final bool shopLocation;    // a customer can have a map location
  final bool agencyAddressDetail;   // the agency profile can store village/locality and district
  final bool customerRequestDetails;   // customer requests can carry alternate phone / district / state, be corrected and returned (proposed migration 0059)
  final bool? deliveryCollection;   // null = this server does not say (it predates the field); false = its database lacks the delivery migrations
  const Capabilities({this.routeScope = false, this.shopLocation = false, this.agencyAddressDetail = false, this.customerRequestDetails = false, this.deliveryCollection});
  static const none = Capabilities();
}

final capabilitiesProvider = FutureProvider.autoDispose<Capabilities>((ref) async {
  try {
    final m = await ref.watch(apiProvider).map('/capabilities');
    return Capabilities(routeScope: m['routeScope'] == true, shopLocation: m['shopLocation'] == true, agencyAddressDetail: m['agencyAddressDetail'] == true, customerRequestDetails: m['customerRequestDetails'] == true, deliveryCollection: m['deliveryCollection'] is bool ? m['deliveryCollection'] as bool : null);
  } on ApiFailure catch (e) {
    if (e.kind == FailureKind.other) return Capabilities.none;   // 404 / 405: an older server without the endpoint
    rethrow;                                                     // network, 5xx, expired session: not an answer about features
  }
});
