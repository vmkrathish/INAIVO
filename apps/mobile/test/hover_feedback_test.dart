import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/design/theme.dart';
import 'package:inaivo/widgets/hover.dart';

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
  theme: inaivoTheme(),
  home: MediaQuery(data: MediaQueryData(disableAnimations: reduced), child: Scaffold(body: Center(child: child))));

Finder get _box => find.descendant(of: find.byType(HoverLift), matching: find.byType(AnimatedContainer));
// AnimatedContainer.decoration is the target; the value being painted lives in the DecoratedBox / Transform it builds.
BoxDecoration _deco(WidgetTester t) => t.widget<DecoratedBox>(find.descendant(of: _box, matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration;
double _lift(WidgetTester t) => t.widget<Transform>(find.descendant(of: _box, matching: find.byType(Transform)).first).transform.getTranslation().y;

void main() {
  const card = SizedBox(width: 200, height: 80, child: ColoredBox(color: Colors.white));

  testWidgets('a mouse over a card fades in the shadow and lifts it, over 0.15s, and leaving undoes it', (t) async {
    await t.pumpWidget(_app(const HoverLift(radius: 14, lift: 1, shadow: kHoverShadowStat, child: card)));
    expect(_deco(t).boxShadow, isEmpty);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await t.pump();
    await mouse.moveTo(t.getCenter(find.byType(HoverLift)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 75));
    final mid = _deco(t).boxShadow!;                      // part-way: the change is animated, not a jump
    expect(mid, isNotEmpty);
    expect(mid.first.blurRadius, lessThan(kHoverShadowStat.first.blurRadius));
    await t.pump(const Duration(milliseconds: 100));
    expect(_deco(t).boxShadow!.first.blurRadius, kHoverShadowStat.first.blurRadius);
    expect(_lift(t), -1);

    await mouse.moveTo(const Offset(2000, 2000));
    await t.pumpAndSettle();
    expect(_deco(t).boxShadow, isEmpty);
    expect(_lift(t), 0);
  });

  testWidgets('a touch (no hover) leaves the card unchanged, so Android keeps its ripple only', (t) async {
    await t.pumpWidget(_app(const HoverLift(radius: 12, shadow: kHoverShadowCard, child: card)));
    await t.tap(find.byType(HoverLift));
    await t.pumpAndSettle();
    expect(_deco(t).boxShadow, isEmpty);
  });

  testWidgets('reduced motion applies the hover state without animating', (t) async {
    await t.pumpWidget(_app(const HoverLift(radius: 12, shadow: kHoverShadowCard, child: card), reduced: true));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(HoverLift)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1));
    expect(_deco(t).boxShadow!.first.blurRadius, kHoverShadowCard.first.blurRadius);
  });

  testWidgets('a disabled HoverLift (a card that goes nowhere) never changes', (t) async {
    await t.pumpWidget(_app(const HoverLift(enabled: false, radius: 14, lift: 1, shadow: kHoverShadowStat, child: card)));
    expect(find.byType(AnimatedContainer), findsNothing);
  });

  testWidgets('primary button goes to the web hover green (#0a5a10) under a mouse, and back', (t) async {
    await t.pumpWidget(_app(FilledButton(onPressed: () {}, child: const Text('Save'))));
    Color bg() => t.widget<Material>(find.descendant(of: find.byType(FilledButton), matching: find.byType(Material)).first).color!;
    expect(bg(), const Color(0xFF0B6812));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(FilledButton)));
    await t.pumpAndSettle();
    expect(bg(), const Color(0xFF0A5A10));
    await mouse.moveTo(const Offset(2000, 2000));
    await t.pumpAndSettle();
    expect(bg(), const Color(0xFF0B6812));
  });

  testWidgets('a disabled primary button keeps the standard disabled look under a mouse', (t) async {
    await t.pumpWidget(_app(const FilledButton(onPressed: null, child: Text('Save'))));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(FilledButton)));
    await t.pumpAndSettle();
    final bg = t.widget<Material>(find.descendant(of: find.byType(FilledButton), matching: find.byType(Material)).first).color!;
    expect(bg, isNot(const Color(0xFF0A5A10)));
    expect(bg, isNot(const Color(0xFF0B6812)));
  });
}
