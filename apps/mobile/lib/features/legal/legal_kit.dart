import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../design/brand.dart';
import '../../design/emerald.dart';
import '../../design/tokens.g.dart';
import 'privacy_policy_content.dart';

/// The pieces the sign-in screen and the two legal screens (Privacy Policy, Terms & Conditions) share, so they read as one design.
/// The web app has the same set in apps/web/src/features/legal/LegalKit.tsx; keep the two in step.

/// "Privacy Policy | Terms & Conditions", together below the Sign in button.
class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});
  static final _link = TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), foregroundColor: Emerald.e700, textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500));
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 14), padding: const EdgeInsets.only(top: 6),
    decoration: const BoxDecoration(border: Border(top: BorderSide(color: Emerald.cardLine))),
    child: Center(child: Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
      TextButton(key: const ValueKey('privacy-policy-link'), style: _link, onPressed: () => context.go('/privacy-policy'), child: const Text('Privacy Policy')),
      const ExcludeSemantics(child: Text('|', style: TextStyle(color: InaivoColors.inkMuted))),
      TextButton(key: const ValueKey('terms-link'), style: _link, onPressed: () => context.go('/terms-and-conditions'), child: const Text('Terms & Conditions')),
    ])),
  );
}

/// The rounded language selector. The chosen language is always the one shown on it.
class LanguagePill extends StatelessWidget {
  final PolicyLanguage value; final String label; final ValueChanged<PolicyLanguage> onChanged;
  const LanguagePill({super.key, required this.value, required this.label, required this.onChanged});
  @override
  Widget build(BuildContext context) => Semantics(label: label, container: true, child: Container(
    height: 40, padding: const EdgeInsets.only(left: 14, right: 8),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28), border: Border.all(color: Emerald.fieldLine, width: 1.5)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.language, size: 18, color: Emerald.e800),
      const SizedBox(width: 6),
      DropdownButtonHideUnderline(child: DropdownButton<PolicyLanguage>(
        key: const ValueKey('policy-language'), value: value, borderRadius: BorderRadius.circular(16), isDense: true,
        icon: const Icon(Icons.keyboard_arrow_down, color: Emerald.e800), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: InaivoColors.ink),
        items: [for (final l in PolicyLanguage.values) DropdownMenuItem(value: l, child: Text(policyLanguageNames[l]!))],
        onChanged: (v) { if (v != null) onChanged(v); },
      )),
    ]),
  ));
}

/// The top bar that stays in place while reading: Back to Sign in on the left, the language selector on the right.
class LegalBar extends StatelessWidget {
  final String back, languageLabel; final VoidCallback onBack; final PolicyLanguage language; final ValueChanged<PolicyLanguage> onLanguage;
  const LegalBar({super.key, required this.back, required this.languageLabel, required this.onBack, required this.language, required this.onLanguage});
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return Container(
      decoration: const BoxDecoration(color: Color(0xE0F7F5EF), border: Border(bottom: BorderSide(color: Emerald.cardLine))),
      padding: EdgeInsets.symmetric(horizontal: w >= 600 ? 28 : 12, vertical: 8),
      child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1120), child: Row(children: [
        Expanded(child: Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          key: const ValueKey('policy-back'), onPressed: onBack, icon: const Icon(Icons.chevron_left, size: 20), label: Text(back, overflow: TextOverflow.ellipsis),
          style: TextButton.styleFrom(foregroundColor: Emerald.e800, textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600), minimumSize: const Size(0, 40), shape: const StadiumBorder())))),
        const SizedBox(width: 8),
        LanguagePill(value: language, label: languageLabel, onChanged: onLanguage),
      ]))),
    );
  }
}

/// Brand mark, bold title and, immediately beneath it, the last-updated date.
class LegalTitle extends StatelessWidget {
  final PolicyDocument doc;
  const LegalTitle({super.key, required this.doc});
  @override
  Widget build(BuildContext context) {
    final big = MediaQuery.sizeOf(context).width >= 600;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset(Brand.logoAsset, width: 28, height: 28)),
        const SizedBox(width: 8),
        const Text('INAIVO', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 2, color: Emerald.e800)),
      ]),
      const SizedBox(height: 12),
      Semantics(header: true, child: Text(doc.title, key: const ValueKey('policy-title'),
        style: TextStyle(fontSize: big ? 36 : 28, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -.4, color: Emerald.e900))),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
        decoration: BoxDecoration(color: Emerald.mint100, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 7, height: 7, decoration: const BoxDecoration(color: Emerald.e600, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Flexible(child: Text(doc.lastUpdated, key: const ValueKey('policy-updated'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Emerald.e800))),
        ]),
      ),
    ]);
  }
}

/// One numbered section: heading (the number is part of the approved text), paragraphs and bullets. Text is shown exactly as supplied.
class DocSection extends StatelessWidget {
  final PolicySection s; final bool first; final bool last;
  const DocSection(this.s, {super.key, this.first = false, this.last = false});
  @override
  Widget build(BuildContext context) {
    final big = MediaQuery.sizeOf(context).width >= 600;
    final body = TextStyle(fontSize: big ? 16 : 15.5, height: 1.7, color: Emerald.ink2);
    final lead = TextStyle(fontSize: 17, height: 1.65, color: InaivoColors.ink);
    final paras = s.intro == null ? const <String>[] : s.intro!.split('\n\n');
    return Container(
      padding: EdgeInsets.fromLTRB(0, first ? 12 : 26, 0, last ? 12 : 26),
      decoration: BoxDecoration(border: first ? null : const Border(top: BorderSide(color: Emerald.cardLine))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Container(
          padding: const EdgeInsets.only(left: 12), decoration: const BoxDecoration(border: Border(left: BorderSide(color: Emerald.e600, width: 4))),
          child: Text(s.heading, style: TextStyle(fontSize: big ? 19 : 18, fontWeight: FontWeight.w700, height: 1.35, color: Emerald.e900)))),
        const SizedBox(height: 12),
        for (var i = 0; i < paras.length; i++) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(paras[i], style: first && i == 0 ? lead : body)),
        for (final b in s.bullets) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(left: 4, right: 13, top: 11), child: Container(width: 7, height: 7,
            decoration: const BoxDecoration(color: Emerald.e600, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Emerald.mint100, spreadRadius: 3)]))),
          Expanded(child: Text(b, style: body)),
        ])),
        if (s.outro != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(s.outro!, style: body)),
      ]),
    );
  }
}

/// Section navigation for wide screens: tapping a title scrolls to its section, and the section being read is marked.
class SectionNav extends StatelessWidget {
  final List<PolicySection> sections; final int active; final ValueChanged<int> onTap;
  const SectionNav({super.key, required this.sections, required this.active, required this.onTap});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(child: Container(
    decoration: const BoxDecoration(border: Border(left: BorderSide(color: Emerald.cardLine, width: 2))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < sections.length; i++) InkWell(
        onTap: () => onTap(i),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8), margin: const EdgeInsets.only(left: 0),
          decoration: BoxDecoration(color: i == active ? Emerald.mint100 : null, border: Border(left: BorderSide(color: i == active ? Emerald.e600 : Colors.transparent, width: 2)), borderRadius: const BorderRadius.horizontal(right: Radius.circular(8))),
          child: Text(sections[i].heading, style: TextStyle(fontSize: 13.5, height: 1.35, fontWeight: i == active ? FontWeight.w600 : FontWeight.w400, color: i == active ? Emerald.e900 : Emerald.ink2)),
        ),
      ),
    ]),
  ));
}
