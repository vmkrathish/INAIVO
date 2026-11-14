import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;
  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(user == null ? 'INAIVO' : 'Good morning, ${user.fullName}'),
        actions: [IconButton(onPressed: () async { await ref.read(authRepoProvider).signOut(); ref.read(authUserProvider.notifier).state = null; if (context.mounted) context.go('/sign-in'); }, icon: const Icon(Icons.logout))],
      ),
      body: [const _Route(), const _Orders(), const _Vehicle(), const _Collect()][_tab],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tab,
        onTap: (i) => setState(() => _tab = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.map_outlined), label: 'Route'),
          BottomNavigationBarItem(icon: Icon(Icons.inbox_outlined), label: 'Orders'),
          BottomNavigationBarItem(icon: Icon(Icons.local_shipping_outlined), label: 'Vehicle'),
          BottomNavigationBarItem(icon: Icon(Icons.payments_outlined), label: 'Collect'),
        ],
      ),
    );
  }
}

class _SampleTag extends StatelessWidget {
  const _SampleTag();
  @override Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(InaivoRadius.radiusSm)),
    child: const Text('Sample data', style: TextStyle(color: InaivoColors.amber, fontSize: 12, fontWeight: FontWeight.w500)),
  );
}

class _EmptyBoard extends StatelessWidget {
  final String title; final String body;
  const _EmptyBoard({required this.title, required this.body});
  @override Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(InaivoSpacing.space4),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _SampleTag(), const SizedBox(height: 16),
      Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Text(body, style: const TextStyle(color: InaivoColors.inkMuted)),
      const SizedBox(height: 16),
      Container(padding: const EdgeInsets.all(InaivoSpacing.space6), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(InaivoRadius.radiusMd), border: Border.all(color: InaivoColors.lineStrong, style: BorderStyle.solid)),
        child: const Text('No data yet. The salesman workflows will appear here once the agency, products and routes are set up in the web app.', style: TextStyle(color: InaivoColors.inkMuted))),
    ]),
  );
}

class _Route extends StatelessWidget { const _Route(); @override Widget build(BuildContext c) => const _EmptyBoard(title: "Today's route", body: 'Shops to visit in order, with their outstanding and recent orders.'); }
class _Orders extends StatelessWidget { const _Orders(); @override Widget build(BuildContext c) => const _EmptyBoard(title: 'My orders', body: 'Bills you have submitted today and this week, with their status.'); }
class _Vehicle extends StatelessWidget { const _Vehicle(); @override Widget build(BuildContext c) => const _EmptyBoard(title: 'Vehicle stock', body: 'What you loaded today, with cases and loose pieces.'); }
class _Collect extends StatelessWidget { const _Collect(); @override Widget build(BuildContext c) => const _EmptyBoard(title: 'Collect payment', body: 'Cash and UPI receipts against bills, with the agency outstanding.'); }
