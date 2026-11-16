import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/widgets/app_zoom.dart';

void main() {
  Widget app() => MaterialApp(builder: (c, child) => AppZoom(child: child!), home: Scaffold(appBar: AppBar(title: const Text('Title')),
      body: ListView(children: [for (var i = 0; i < 30; i++) ListTile(title: Text('Row $i'), trailing: const Icon(Icons.chevron_right))])));

  double pitch(WidgetTester t) => t.getTopLeft(find.text('Row 1')).dy - t.getTopLeft(find.text('Row 0')).dy;   // on-screen distance between rows

  Future<void> pinch(WidgetTester t, double from, double to) async {
    final a = await t.startGesture(Offset(300 - from, 300)); final b = await t.startGesture(Offset(300 + from, 300));
    for (var i = 1; i <= 6; i++) { final d = from + (to - from) * i / 6; await a.moveTo(Offset(300 - d, 300)); await b.moveTo(Offset(300 + d, 300)); await t.pump(); }
    await a.up(); await b.up(); await t.pumpAndSettle();
  }

  testWidgets('two-finger pinch enlarges the whole app within limits, without layout errors, and Reset restores it', (t) async {
    t.view.physicalSize = const Size(600, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app()); await t.pumpAndSettle();
    final h0 = pitch(t);
    await pinch(t, 40, 160);
    expect(pitch(t), greaterThan(h0 * 1.3));   // text is larger
    expect(t.takeException(), isNull);
    await pinch(t, 40, 400);                                               // far beyond the limit
    expect(pitch(t), lessThanOrEqualTo(h0 * 2.51)); expect(pitch(t), greaterThan(h0 * 2.4));
    await t.drag(find.byType(ListView), const Offset(0, -300)); await t.pumpAndSettle();   // scrolling still works
    expect(find.text('Row 0'), findsNothing);
    await t.tap(find.textContaining('Reset zoom')); await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, 2000)); await t.pumpAndSettle();
    expect(pitch(t), closeTo(h0, 0.5));
    expect(find.textContaining('Reset zoom'), findsNothing);
  });

  testWidgets('a pinch out then back in returns to 100% and shows no reset pill', (t) async {
    t.view.physicalSize = const Size(600, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app()); await t.pumpAndSettle();
    await pinch(t, 40, 160); await pinch(t, 160, 20);
    expect(find.textContaining('Reset zoom'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
