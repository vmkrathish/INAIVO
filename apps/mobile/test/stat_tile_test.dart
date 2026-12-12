import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/widgets/kit.dart';

/// StatTile builds without Material assertion errors in both layouts (regression: shape and borderRadius were both passed).
const _tones = {'green': StatTone.green, 'teal': StatTone.teal, 'info': StatTone.info, 'violet': StatTone.violet, 'rose': StatTone.rose, 'amber': StatTone.amber};
void main() {
  for (final w in [320.0, 1000.0]) {
    testWidgets('StatTile renders at $w px', (t) async {
      t.view.physicalSize = Size(w, 600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Column(children: [for (final e in _tones.entries) StatTile('Label ${e.key}', 12, Icons.inventory_2_outlined, tone: e.value)])))));
      expect(t.takeException(), isNull);
      expect(find.textContaining('Label'), findsNWidgets(_tones.length));
    });
  }
}
