import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/auth_repository.dart';
import '../../data/capabilities.dart';
import '../../widgets/kit.dart';
import 'common.dart';

/// Which roles belong to a module, as the INAIVO server grants it (backend/app/security/permissions.py). The server still decides what a person may do:
/// when it does not grant the module's permission (an older server, or a feature that is switched off) these roles see the menu entry marked SOON and a
/// Coming Soon page instead of the entry vanishing, and nothing on that page can change any data.
const deliveryRoles = ['ADMIN', 'OFFICE_STAFF', 'SALESMAN'];
const paymentRoles = ['ADMIN', 'OFFICE_STAFF', 'SALESMAN', 'CUSTOMER'];
const settingsRoles = ['ADMIN', 'OFFICE_STAFF'];
bool? deliveryReady(Capabilities c) => c.deliveryCollection;

/// A page with no actions at all: no buttons, no forms, no data calls.
class ComingSoonScreen extends StatelessWidget {
  final String module, body;
  const ComingSoonScreen({super.key, required this.module, required this.body});
  @override
  Widget build(BuildContext context) => PageScaffold(title: module, refreshable: false,
    child: EmptyState(key: const Key('coming-soon'), icon: Icons.hourglass_empty, title: 'Coming Soon', body: body));
}

/// Wraps a route's own [Gate]: when the server grants [perm] (and [paused] is off) [child] opens; otherwise the roles in [roles] see Coming Soon, and everyone else reaches [child]'s Gate, which refuses them.
class ModuleGate extends ConsumerWidget {
  final String module, body, perm; final List<String> roles; final bool paused; final Widget child;
  /// Optional: what the server's real database reports for this module (GET /capabilities). false = the permission is granted but the database is not ready, so the page says so instead of failing on every call.
  final bool? Function(Capabilities)? capability; final String? notReadyBody;
  const ModuleGate({super.key, required this.module, required this.body, required this.perm, required this.roles, this.paused = false, this.capability, this.notReadyBody, required this.child});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(authUserProvider);
    if (u != null && !paused && u.can(perm)) {
      final caps = capability == null ? null : ref.watch(capabilitiesProvider).valueOrNull;
      if (caps != null && capability!(caps) == false) return ComingSoonScreen(module: module, body: notReadyBody ?? body);
      return child;
    }
    if (u != null && roles.contains(u.role)) return ComingSoonScreen(module: module, body: body);
    return child;                                   // the route's own Gate then says "not available for your role"
  }
}
