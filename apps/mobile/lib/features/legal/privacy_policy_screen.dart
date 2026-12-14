import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../design/tokens.g.dart';
import 'privacy_policy_content.dart';

/// The Privacy Policy. Public: it opens before anyone has signed in and never touches the session.
/// The language is held here, so choosing one swaps the whole text at once without leaving the page.
class PrivacyPolicyScreen extends StatefulWidget {
  final PolicyLanguage initialLanguage;
  const PrivacyPolicyScreen({super.key, this.initialLanguage = PolicyLanguage.english});
  @override State<PrivacyPolicyScreen> createState() => _PrivacyPolicyScreenState();
}

class _PrivacyPolicyScreenState extends State<PrivacyPolicyScreen> {
  late PolicyLanguage _lang = widget.initialLanguage;

  /// Back returns to where the person came from (the sign-in page); opened directly by address, there is nothing to return to, so it goes to sign-in.
  void _back() {
    final r = GoRouter.maybeOf(context);
    if (r == null) { Navigator.maybePop(context); return; }   // shown on its own (a preview or a test): an ordinary page
    r.canPop() ? r.pop() : r.go('/sign-in');
  }

  @override
  Widget build(BuildContext context) {
    final doc = policyFor(_lang);
    return PopScope(
      canPop: GoRouter.maybeOf(context)?.canPop() ?? true,   // opened by address there is nothing beneath it: the system back button then goes to sign-in instead of closing the app
      onPopInvokedWithResult: (didPop, _) { if (!didPop) GoRouter.maybeOf(context)?.go('/sign-in'); },
      child: Scaffold(
      body: SafeArea(child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final pad = w >= 900 ? 40.0 : (w >= 600 ? 28.0 : 16.0);
        final titleSize = w >= 600 ? 32.0 : 24.0;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 48),
          child: Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SelectionArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                key: const ValueKey('policy-back'), onPressed: _back, icon: const Icon(Icons.arrow_back, size: 18), label: Text(doc.back))),
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(child: Semantics(header: true, child: Text(doc.title, key: const ValueKey('policy-title'),
                  style: TextStyle(fontSize: titleSize, fontWeight: FontWeight.w800, height: 1.2, color: InaivoColors.ink)))),
                const SizedBox(width: 12),
                _LanguagePicker(value: _lang, label: doc.languageLabel, onChanged: (l) => setState(() => _lang = l)),
              ]),
              const SizedBox(height: 16),
              const Divider(height: 1, color: InaivoColors.line),
              const SizedBox(height: 12),
              for (final s in doc.sections) _Section(s),
              const SizedBox(height: 8),
              Text(doc.lastUpdated, key: const ValueKey('policy-updated'), style: const TextStyle(fontSize: 13.5, color: InaivoColors.inkMuted)),
            ])),
          )),
        );
      })),
    ));
  }
}

/// The rounded language selector: the chosen language is always the one shown on it.
class _LanguagePicker extends StatelessWidget {
  final PolicyLanguage value; final String label; final ValueChanged<PolicyLanguage> onChanged;
  const _LanguagePicker({required this.value, required this.label, required this.onChanged});
  @override
  Widget build(BuildContext context) => Semantics(label: label, container: true, child: Container(
    padding: const EdgeInsets.only(left: 18, right: 10),
    decoration: BoxDecoration(color: InaivoColors.surface, borderRadius: BorderRadius.circular(28), border: Border.all(color: InaivoColors.lineStrong)),
    child: DropdownButtonHideUnderline(child: DropdownButton<PolicyLanguage>(
      key: const ValueKey('policy-language'), value: value, borderRadius: BorderRadius.circular(16),
      icon: const Icon(Icons.keyboard_arrow_down), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: InaivoColors.ink),
      items: [for (final l in PolicyLanguage.values) DropdownMenuItem(value: l, child: Text(policyLanguageNames[l]!))],
      onChanged: (v) { if (v != null) onChanged(v); },
    )),
  ));
}

class _Section extends StatelessWidget {
  final PolicySection s;
  const _Section(this.s);
  @override
  Widget build(BuildContext context) {
    const body = TextStyle(fontSize: 15.5, height: 1.6, color: InaivoColors.ink);
    return Padding(padding: const EdgeInsets.only(bottom: 22), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(s.heading, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.35, color: InaivoColors.ink))),
      const SizedBox(height: 8),
      if (s.intro != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(s.intro!, style: body)),
      for (final b in s.bullets) Padding(padding: const EdgeInsets.only(bottom: 6, left: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.only(top: 1, right: 10), child: Text('•', style: body)),
        Expanded(child: Text(b, style: body)),
      ])),
      if (s.outro != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.outro!, style: body)),
    ]));
  }
}
