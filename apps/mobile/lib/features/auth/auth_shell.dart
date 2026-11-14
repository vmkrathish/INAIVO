import 'package:flutter/material.dart';
import '../../design/brand.dart';
import '../../design/tokens.g.dart';

/// Shared frame for sign-in and recovery: brand panel beside the form on wide screens, a compact brand header above it on phones. Matches the web AuthShell.
class AuthShell extends StatelessWidget {
  final Widget child;
  const AuthShell({super.key, required this.child});

  static const _points = [
    (Icons.inventory_2_outlined, 'Approved catalogue with exact case and piece pricing'),
    (Icons.groups_outlined, 'Office staff, salesmen and shops, each with their own access'),
    (Icons.verified_user_outlined, 'Every action checked by the server and the database'),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 880;
      final form = _FormArea(child: child);
      if (wide) {
        return Row(children: [
          const Expanded(flex: 5, child: _BrandPanel(compact: false)),
          Expanded(flex: 7, child: SafeArea(child: Center(child: SingleChildScrollView(child: form)))),
        ]);
      }
      return SingleChildScrollView(child: Column(children: [const _BrandPanel(compact: true), form]));
    }),
  );
}

class _BrandPanel extends StatelessWidget {
  final bool compact;
  const _BrandPanel({required this.compact});
  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final lockup = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      ClipRRect(borderRadius: BorderRadius.circular(compact ? 12 : 16), child: Image.asset(Brand.logoAsset, width: compact ? 48 : 64, height: compact ? 48 : 64)),
      SizedBox(height: compact ? 10 : 14),
      Text('INAIVO', style: TextStyle(fontSize: compact ? 24 : 34, fontWeight: FontWeight.w700, letterSpacing: compact ? 3.8 : 5.4, color: Colors.white, height: 1)),
      const SizedBox(height: 8),
      Text(Brand.tagline, style: TextStyle(fontSize: compact ? 14 : 15.5, color: const Color(0xFFB6D3BA))),
    ]);
    if (compact) {
      return Container(width: double.infinity, color: Brand.forest950, padding: EdgeInsets.fromLTRB(24, top + 26, 24, 24), child: lockup);
    }
    return Container(
      color: Brand.forest950, padding: const EdgeInsets.fromLTRB(52, 56, 52, 56),
      child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 60), child: lockup),
        Container(
          padding: const EdgeInsets.only(top: 22), decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x1FFFFFFF)))),
          child: Column(children: [for (final p in AuthShell._points) Padding(padding: const EdgeInsets.only(bottom: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(p.$1, size: 18, color: Brand.lime), const SizedBox(width: 12), Expanded(child: Text(p.$2, style: const TextStyle(fontSize: 14, color: Color(0xFFC3DAC6))))]))]),
        ),
      ]),
    );
  }
}

class _FormArea extends StatelessWidget {
  final Widget child;
  const _FormArea({required this.child});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 26, 16, 32),
    child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 408), child: Column(children: [
      Container(
        width: double.infinity, padding: const EdgeInsets.fromLTRB(26, 30, 26, 26),
        decoration: BoxDecoration(color: InaivoColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line),
          boxShadow: const [BoxShadow(color: Color(0x120F3D1F), blurRadius: 32, offset: Offset(0, 12))]),
        child: child,
      ),
      const SizedBox(height: 18),
      const Text("Accounts are created by your agency's administrator.", textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
    ]))),
  );
}
