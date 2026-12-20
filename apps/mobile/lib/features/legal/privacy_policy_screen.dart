import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../design/emerald.dart';
import 'legal_kit.dart';
import 'privacy_policy_content.dart';

/// A public legal page, shown for the Privacy Policy by default; the Terms & Conditions screen passes its own text as [documentFor],
/// so both share one layout. Public: it opens before anyone has signed in and never touches the session.
/// The language is held here, so choosing one swaps the whole text at once without leaving the page.
class PrivacyPolicyScreen extends StatefulWidget {
  final PolicyLanguage initialLanguage;
  /// Which text to show. Defaults to the Privacy Policy.
  final PolicyDocument Function(PolicyLanguage) documentFor;
  const PrivacyPolicyScreen({super.key, this.initialLanguage = PolicyLanguage.english, this.documentFor = policyFor});
  @override State<PrivacyPolicyScreen> createState() => _PrivacyPolicyScreenState();
}

class _PrivacyPolicyScreenState extends State<PrivacyPolicyScreen> {
  late PolicyLanguage _lang = widget.initialLanguage;
  final _scroll = ScrollController();
  List<GlobalKey> _keys = const [];
  int _active = 0;

  @override void initState() { super.initState(); _scroll.addListener(_track); }
  @override void dispose() { _scroll.dispose(); super.dispose(); }

  /// Marks the section being read: the last one whose top has reached the upper part of the screen.
  void _track() {
    var current = 0;
    for (var i = 0; i < _keys.length; i++) {
      final box = _keys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset.zero).dy <= 160) { current = i; } else { break; }
    }
    if (current != _active) setState(() => _active = current);
  }

  void _goTo(int i) {
    final ctx = _keys[i].currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic, alignment: 0.02);
    setState(() => _active = i);
  }

  /// Back returns to where the person came from (the sign-in page); opened directly by address, there is nothing to return to, so it goes to sign-in.
  void _back() {
    final r = GoRouter.maybeOf(context);
    if (r == null) { Navigator.maybePop(context); return; }   // shown on its own (a preview or a test): an ordinary page
    r.canPop() ? r.pop() : r.go('/sign-in');
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.documentFor(_lang);
    if (_keys.length != doc.sections.length) _keys = [for (var i = 0; i < doc.sections.length; i++) GlobalKey()];
    return PopScope(
      canPop: GoRouter.maybeOf(context)?.canPop() ?? true,   // opened by address there is nothing beneath it: the system back button then goes to sign-in instead of closing the app
      onPopInvokedWithResult: (didPop, _) { if (!didPop) GoRouter.maybeOf(context)?.go('/sign-in'); },
      child: Scaffold(
        backgroundColor: Emerald.paper,
        body: SafeArea(child: Column(children: [
          LegalBar(back: doc.back, languageLabel: doc.languageLabel, onBack: _back, language: _lang, onLanguage: (l) => setState(() => _lang = l)),
          Expanded(child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth;
            final wide = w >= 1100;
            final pad = w >= 600 ? 28.0 : 16.0;
            final article = _Article(doc: doc, keys: _keys);
            final scroll = SingleChildScrollView(
              controller: _scroll, padding: EdgeInsets.fromLTRB(wide ? 0 : pad, w >= 600 ? 32 : 22, wide ? 0 : pad, 72),
              child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: SelectionArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                LegalTitle(doc: doc), const SizedBox(height: 22), article,
              ])))),
            );
            if (!wide) return scroll;
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1120), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 256, child: Padding(padding: const EdgeInsets.only(top: 24, bottom: 24), child: SectionNav(sections: doc.sections, active: _active, onTap: _goTo))),
              const SizedBox(width: 32),
              Expanded(child: scroll),
            ])));
          })),
        ])),
      ),
    );
  }
}

/// The document card: every numbered section, separated by hairlines, in one white container.
class _Article extends StatelessWidget {
  final PolicyDocument doc; final List<GlobalKey> keys;
  const _Article({required this.doc, required this.keys});
  @override
  Widget build(BuildContext context) {
    final big = MediaQuery.sizeOf(context).width >= 600;
    return Container(
      width: double.infinity, padding: EdgeInsets.symmetric(horizontal: big ? 36 : 20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Emerald.cardLine), boxShadow: Emerald.cardShadow),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < doc.sections.length; i++) KeyedSubtree(key: keys[i], child: DocSection(doc.sections[i], first: i == 0, last: i == doc.sections.length - 1)),
      ]),
    );
  }
}
