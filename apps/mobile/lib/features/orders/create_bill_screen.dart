import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'order_prep.dart';
import 'order_workspace.dart';

/// Create Bill: for administrators, office staff and salesmen, who choose the customer (a salesman only among customers on his routes). A customer shops in their own Shop screen (/shop). All of them submit through POST /orders and get an order in SUBMITTED state: no invoice, no stock reservation and no stock deduction happens here, and nobody
/// enters a discount. Staff and salesmen need the order flow switched on by the agency (a server setting; the server enforces it again).
class CreateBillScreen extends ConsumerWidget {
  /// Opened from a customer's profile: who to preselect (the server's customer search must still offer them to this user).
  final String? customerId, customerQuery;
  const CreateBillScreen({super.key, this.customerId, this.customerQuery});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!canDo(ref, 'order:create') && canDo(ref, 'order:place')) return const ShopScreen(key: ValueKey('own'));   // a customer shops in their own Shop screen
    if (!canDo(ref, 'order:create')) return const PageScaffold(title: 'Create Bill', child: EmptyState(title: 'Not allowed', body: 'Your role cannot create orders.', icon: Icons.lock_outline));
    final flow = ref.watch(orderFlowProvider);
    if (flow.isLoading) return const PageScaffold(title: 'Create Bill', child: LoadingPanel());
    if (flow.valueOrNull != true) return const PageScaffold(title: 'Create Bill', child: EmptyState(title: 'Not switched on yet', body: 'Creating orders for customers is not switched on yet.', icon: Icons.toggle_off_outlined));
    return ShopScreen(key: const ValueKey('for-customer'), forCustomer: true, preselectId: customerId, preselectQuery: customerQuery);
  }
}
