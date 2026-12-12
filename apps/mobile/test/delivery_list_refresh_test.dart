import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/deliveries/delivery_screens.dart';

import 'deliveries_test.dart' show dl, srv;
import 'delivery_collection_test.dart' show collector;
import 'role_parity_test.dart' show host, size;

void main() {
  testWidgets('the list reloads (list and counts) when a delivery changes, however the person navigated back', (t) async {
    size(t, 420, 3000);
    final s = srv(dl());
    await t.pumpWidget(host(const DeliveriesScreen(), collector, s)); await t.pumpAndSettle();
    int lists() => s.calls.where((c) => c.method == 'GET' && c.path == '/deliveries').length;
    int counts() => s.calls.where((c) => c.path == '/deliveries/counts').length;
    final l0 = lists(), c0 = counts();
    ProviderScope.containerOf(t.element(find.byType(DeliveriesScreen))).read(deliveriesRevProvider.notifier).state++;   // what the detail screen does after a recorded outcome
    await t.pumpAndSettle();
    expect(lists(), greaterThan(l0)); expect(counts(), greaterThan(c0));
  });
}
