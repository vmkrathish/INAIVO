import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/coming_soon.dart';

import 'delivery_collection_test.dart' show collector;
import 'role_parity_test.dart' show Server, host, size;

const _gate = ModuleGate(module: 'Deliveries', perm: 'delivery:read', roles: deliveryRoles, capability: deliveryReady,
  notReadyBody: 'Deliveries needs a database update on this INAIVO server before it can be used.', body: 'Deliveries is coming soon.', child: Text('REAL DELIVERIES'));

Future<void> open(WidgetTester t, Server s) async { size(t, 420, 800); await t.pumpWidget(host(_gate, collector, s)); await t.pumpAndSettle(); }

void main() {
  testWidgets('permission granted and the database ready: the real screen opens, not Coming Soon', (t) async {
    await open(t, Server({'GET /capabilities': {'routeScope': true, 'shopLocation': true, 'agencyAddressDetail': true, 'deliveryCollection': true}}));
    expect(find.text('REAL DELIVERIES'), findsOneWidget); expect(find.byKey(const Key('coming-soon')), findsNothing);
  });

  testWidgets('permission granted but the database lacks the delivery migrations: a clear actionable message, no actions', (t) async {
    await open(t, Server({'GET /capabilities': {'routeScope': true, 'shopLocation': true, 'agencyAddressDetail': true, 'deliveryCollection': false}}));
    expect(find.text('REAL DELIVERIES'), findsNothing); expect(find.textContaining('needs a database update'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('a server that does not report the field (or the endpoint) is judged by the permission alone', (t) async {
    await open(t, Server({'GET /capabilities': {'routeScope': true}}));
    expect(find.text('REAL DELIVERIES'), findsOneWidget);
    await open(t, Server({}));                                                                // 404: capabilities unavailable
    expect(find.text('REAL DELIVERIES'), findsOneWidget);
  });
}
